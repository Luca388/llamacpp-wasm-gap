// End-to-end timing for one llama.cpp generation run (native and wasm share this file).
//
// Stages (monotonic clock, ms):
//   backend_init -> model_load -> ctx_init (incl. threadpool) -> tokenize -> prefill
//   -> first sample (= TTFT inside main) -> decode loop (decode + sample + detok per token) -> free
// main_epoch_ms is wall-clock time at main() entry. The driver compares it with the launch time
// to get process startup cost (for wasm: node bootstrap + wasm compile/instantiate + pthread pool).
//
// Output: one JSON line on stdout, incl. generated token ids and the top-5 logits after prefill
// (to check that native and wasm compute the same thing, use --greedy). Text goes to stderr only with -v.

#include "llama.h"
#include "ggml-cpu.h"
#include "ggml-backend.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

using clk = std::chrono::steady_clock;

static double ms_since(clk::time_point t0) {
    return std::chrono::duration<double, std::milli>(clk::now() - t0).count();
}

static void usage(const char * argv0) {
    fprintf(stderr,
            "usage: %s -m model.gguf -f prompt.txt [-n 128] [-t 8] [-lm none|mmap] [--greedy] [--seed 42] [--prefill-reps 1] [--force ids.txt] [-v]\n",
            argv0);
}

static void null_log(ggml_log_level, const char *, void *) {}

int main(int argc, char ** argv) {
    const double main_epoch_ms =
        std::chrono::duration<double, std::milli>(std::chrono::system_clock::now().time_since_epoch()).count();
    const auto t_main = clk::now();

    std::string model_path, prompt_path, force_path, load_mode = "none";
    int  n_gen = 128, n_threads = 8, prefill_reps = 1;
    bool greedy = false, verbose = false;
    uint32_t seed = 42;

    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() -> const char * {
            if (i + 1 >= argc) { usage(argv[0]); exit(1); }
            return argv[++i];
        };
        if      (a == "-m")       model_path  = next();
        else if (a == "-f")       prompt_path = next();
        else if (a == "-n")       n_gen       = atoi(next());
        else if (a == "-t")       n_threads   = atoi(next());
        else if (a == "-lm")      load_mode   = next();
        else if (a == "--seed")   seed        = (uint32_t) atoi(next());
        else if (a == "--greedy") greedy      = true;
        else if (a == "--prefill-reps") prefill_reps = atoi(next());
        else if (a == "--force")  force_path  = next();
        else if (a == "-v")       verbose     = true;
        else { usage(argv[0]); return 1; }
    }
    if (model_path.empty() || prompt_path.empty() || (load_mode != "none" && load_mode != "mmap")) {
        usage(argv[0]);
        return 1;
    }

    std::string prompt;
    {
        std::ifstream f(prompt_path);
        if (!f) { fprintf(stderr, "cannot read %s\n", prompt_path.c_str()); return 1; }
        std::stringstream ss; ss << f.rdbuf(); prompt = ss.str();
    }

    if (!verbose) {
        llama_log_set(null_log, nullptr);
    }

    // 1) backend init
    auto t0 = clk::now();
    llama_backend_init();
    const double t_backend_init = ms_since(t0);

    // 2) model load
    t0 = clk::now();
    llama_model_params mparams = llama_model_default_params();
    mparams.load_mode = load_mode == "mmap" ? LLAMA_LOAD_MODE_MMAP : LLAMA_LOAD_MODE_NONE;
    llama_model * model = llama_model_load_from_file(model_path.c_str(), mparams);
    if (!model) { fprintf(stderr, "model load failed\n"); return 1; }
    const double t_model_load = ms_since(t0);

    const llama_vocab * vocab = llama_model_get_vocab(model);

    // 3) tokenize (before ctx init, so n_ctx can fit prompt + gen)
    t0 = clk::now();
    const bool add_bos = llama_vocab_get_add_bos(vocab);
    int n_prompt = -llama_tokenize(vocab, prompt.c_str(), (int32_t) prompt.size(), nullptr, 0, add_bos, false);
    std::vector<llama_token> tokens(n_prompt);
    if (llama_tokenize(vocab, prompt.c_str(), (int32_t) prompt.size(), tokens.data(), n_prompt, add_bos, false) < 0) {
        fprintf(stderr, "tokenize failed\n"); return 1;
    }
    const double t_tokenize = ms_since(t0);

    // 4) context + threadpool (same setup as common/llama-bench: default poll, no strict cpu)
    t0 = clk::now();
    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx   = n_prompt + n_gen;
    cparams.n_batch = 2048;
    cparams.n_ubatch = 512;
    cparams.n_threads = n_threads;
    cparams.n_threads_batch = n_threads;
    cparams.no_perf = false;
    llama_context * ctx = llama_init_from_model(model, cparams);
    if (!ctx) { fprintf(stderr, "context init failed\n"); return 1; }

    auto * cpu_dev = ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_CPU);
    auto * cpu_reg = ggml_backend_dev_backend_reg(cpu_dev);
    auto * tp_new  = (decltype(ggml_threadpool_new)  *) ggml_backend_reg_get_proc_address(cpu_reg, "ggml_threadpool_new");
    auto * tp_free = (decltype(ggml_threadpool_free) *) ggml_backend_reg_get_proc_address(cpu_reg, "ggml_threadpool_free");
    ggml_threadpool_params tpp = ggml_threadpool_params_default(n_threads);
    ggml_threadpool * tp = tp_new(&tpp);
    if (!tp) { fprintf(stderr, "threadpool create failed\n"); return 1; }
    llama_attach_threadpool(ctx, tp, nullptr);
    const double t_ctx_init = ms_since(t0);

    // sampler: llama.cpp common defaults (top_k 40, top_p 0.95, min_p 0.05, temp 0.8) or greedy.
    // EOG tokens are banned (like --ignore-eos) so every run generates exactly n_gen tokens.
    llama_sampler * smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    {
        std::vector<llama_logit_bias> bias;
        const int n_vocab = llama_vocab_n_tokens(vocab);
        for (llama_token t = 0; t < n_vocab; t++) {
            if (llama_vocab_is_eog(vocab, t)) bias.push_back({t, -INFINITY});
        }
        llama_sampler_chain_add(smpl, llama_sampler_init_logit_bias(n_vocab, (int32_t) bias.size(), bias.data()));
    }
    if (greedy) {
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    } else {
        llama_sampler_chain_add(smpl, llama_sampler_init_top_k(40));
        llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.95f, 1));
        llama_sampler_chain_add(smpl, llama_sampler_init_min_p(0.05f, 1));
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(0.80f));
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(seed));
    }

    // 5) prefill. --prefill-reps N > 1 is a diagnostic: repeat prefill on a cleared KV cache to see JIT warm-up.
    //    Then ttft_main includes all repeats, so use it only with N = 1.
    std::vector<double> prefill_ms;
    for (int r = 0; r < prefill_reps; r++) {
        if (r > 0) llama_memory_clear(llama_get_memory(ctx), true);
        t0 = clk::now();
        if (llama_decode(ctx, llama_batch_get_one(tokens.data(), n_prompt)) != 0) {
            fprintf(stderr, "prefill failed\n"); return 1;
        }
        llama_synchronize(ctx);
        prefill_ms.push_back(ms_since(t0));
    }
    const double t_prefill = prefill_ms[0];

    // top-5 logits of the last prompt position (outside the timed stages)
    std::vector<std::pair<float, llama_token>> top5;
    const auto t_top5_start = clk::now();
    {
        const float * logits = llama_get_logits_ith(ctx, -1);
        const int n_vocab = llama_vocab_n_tokens(vocab);
        std::vector<std::pair<float, llama_token>> all(n_vocab);
        for (int i = 0; i < n_vocab; i++) all[i] = {logits[i], i};
        std::partial_sort(all.begin(), all.begin() + 5, all.end(), [](auto & a, auto & b) { return a.first > b.first; });
        top5.assign(all.begin(), all.begin() + 5);
    }
    const double t_top5_ms = ms_since(t_top5_start);

    // verification mode: feed a fixed token sequence (teacher forcing) and record, per step,
    // the argmax token and the logits of the forced token and the argmax. No timing output.
    if (!force_path.empty()) {
        std::vector<llama_token> forced;
        {
            std::ifstream ff(force_path);
            int id;
            while (ff >> id) forced.push_back(id);
        }
        const int n_vocab = llama_vocab_n_tokens(vocab);
        std::vector<int> am;
        std::vector<double> lf, lm, l2;
        for (size_t i = 0; i < forced.size(); i++) {
            const float * lg = llama_get_logits_ith(ctx, -1);
            int best = 0;
            for (int t = 1; t < n_vocab; t++) if (lg[t] > lg[best]) best = t;
            float second = -INFINITY;
            for (int t = 0; t < n_vocab; t++) if (t != best && lg[t] > second) second = lg[t];
            am.push_back(best); lf.push_back(lg[forced[i]]); lm.push_back(lg[best]); l2.push_back(second);
            if (i + 1 < forced.size() && llama_decode(ctx, llama_batch_get_one(&forced[i], 1)) != 0) {
                fprintf(stderr, "decode failed\n"); return 1;
            }
        }
        printf("{\"mode\":\"force\",\"n_prompt\":%d,\"n_force\":%zu,\"argmax\":[", n_prompt, forced.size());
        for (size_t i = 0; i < am.size(); i++) printf("%s%d", i ? "," : "", am[i]);
        printf("],\"forced_logit\":[");
        for (size_t i = 0; i < lf.size(); i++) printf("%s%.5f", i ? "," : "", lf[i]);
        printf("],\"max_logit\":[");
        for (size_t i = 0; i < lm.size(); i++) printf("%s%.5f", i ? "," : "", lm[i]);
        printf("],\"second_logit\":[");
        for (size_t i = 0; i < l2.size(); i++) printf("%s%.5f", i ? "," : "", l2[i]);
        printf("]}\n");
        fflush(stdout);
        return 0;
    }

    // 6) first token
    t0 = clk::now();
    llama_token tok = llama_sampler_sample(smpl, ctx, -1);
    const double t_first_sample = ms_since(t0);
    const double ttft_main = ms_since(t_main) - t_top5_ms;
    const auto t_first_tok = clk::now();
    std::vector<llama_token> gen_tokens = {tok};

    std::string out;
    char piece[256];
    auto detok = [&](llama_token t) {
        int n = llama_token_to_piece(vocab, t, piece, sizeof(piece), 0, true);
        if (n > 0) out.append(piece, n);
    };
    detok(tok);

    // 7) decode loop: n_gen - 1 more tokens
    std::vector<double> tok_decode, tok_sample;
    double t_detok = 0;
    for (int i = 1; i < n_gen; i++) {
        t0 = clk::now();
        if (llama_decode(ctx, llama_batch_get_one(&tok, 1)) != 0) {
            fprintf(stderr, "decode failed at %d\n", i); return 1;
        }
        llama_synchronize(ctx);
        tok_decode.push_back(ms_since(t0));

        t0 = clk::now();
        tok = llama_sampler_sample(smpl, ctx, -1);
        tok_sample.push_back(ms_since(t0));
        gen_tokens.push_back(tok);

        t0 = clk::now();
        detok(tok);
        t_detok += ms_since(t0);
    }
    const double t_gen_total = ms_since(t_first_tok);

    if (verbose) {
        fprintf(stderr, "\n--- prompt tokens: %d, output ---\n%s\n", n_prompt, out.c_str());
    }

    // 8) free
    t0 = clk::now();
    llama_sampler_free(smpl);
    llama_free(ctx);
    tp_free(tp);
    llama_model_free(model);
    llama_backend_free();
    const double t_free = ms_since(t0);

    double sum_dec = 0, sum_smp = 0;
    for (double v : tok_decode) sum_dec += v;
    for (double v : tok_sample) sum_smp += v;

    printf("{\"main_epoch_ms\":%.3f,\"n_prompt\":%d,\"n_gen\":%d,\"n_threads\":%d,\"load_mode\":\"%s\",\"sampler\":\"%s\","
           "\"t_backend_init_ms\":%.3f,\"t_model_load_ms\":%.3f,\"t_tokenize_ms\":%.3f,\"t_ctx_init_ms\":%.3f,"
           "\"t_prefill_ms\":%.3f,\"t_first_sample_ms\":%.3f,\"ttft_main_ms\":%.3f,"
           "\"t_decode_sum_ms\":%.3f,\"t_sample_sum_ms\":%.3f,\"t_detok_sum_ms\":%.3f,\"t_gen_total_ms\":%.3f,"
           "\"t_free_ms\":%.3f,\"t_main_total_ms\":%.3f,",
           main_epoch_ms, n_prompt, n_gen, n_threads, load_mode.c_str(), greedy ? "greedy" : "default",
           t_backend_init, t_model_load, t_tokenize, t_ctx_init,
           t_prefill, t_first_sample, ttft_main,
           sum_dec, sum_smp, t_detok, t_gen_total,
           t_free, ms_since(t_main));
    auto arr = [](const char * name, const std::vector<double> & v, bool last) {
        printf("\"%s\":[", name);
        for (size_t i = 0; i < v.size(); i++) printf("%s%.3f", i ? "," : "", v[i]);
        printf("]%s", last ? "}\n" : ",");
    };
    printf("\"tokens\":[");
    for (size_t i = 0; i < gen_tokens.size(); i++) printf("%s%d", i ? "," : "", gen_tokens[i]);
    printf("],\"top5\":[");
    for (size_t i = 0; i < top5.size(); i++) printf("%s[%d,%.6f]", i ? "," : "", top5[i].second, top5[i].first);
    printf("],");
    arr("prefill_ms", prefill_ms, false);
    arr("tok_decode_ms", tok_decode, false);
    arr("tok_sample_ms", tok_sample, true);
    fflush(stdout);
    return 0;
}
