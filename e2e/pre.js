// Startup timestamps for the wasm e2e harness (main thread only). Printed to stderr as one
// "E2E_JS {...}" line when the runtime is ready (just before main()).
//   node_origin_ms   node process start (performance.timeOrigin)
//   js_start_ms      this pre-js runs (glue script started evaluating)
//   worker_first_ms / worker_last_ms / n_workers   pthread pool Worker objects created (PThread.init)
//   wasm_read_start_ms / wasm_read_end_ms          reading the .wasm file (fs.readFileSync)
//   inst_start_ms / inst_end_ms                    WebAssembly.instantiate (compile + instantiate)
//   runtime_ready_ms                               after workers loaded the module, before main()
if (require('node:worker_threads').isMainThread) {
  const now = () => performance.timeOrigin + performance.now();
  const e2eJs = { node_origin_ms: performance.timeOrigin, js_start_ms: now(), n_workers: 0 };

  // the glue sets globalThis.Worker before this pre-js runs and calls `new Worker(...)` for the pool
  const OrigWorker = globalThis.Worker;
  globalThis.Worker = class extends OrigWorker {
    constructor(...args) {
      const t = now();
      if (e2eJs.worker_first_ms === undefined) e2eJs.worker_first_ms = t;
      super(...args);
      e2eJs.worker_last_ms = now();
      e2eJs.n_workers++;
    }
  };

  const fs = require('node:fs');
  const origRead = fs.readFileSync;
  fs.readFileSync = function (p, ...rest) {
    const isWasm = String(p).endsWith('.wasm');
    const t = now();
    const r = origRead.call(this, p, ...rest);
    if (isWasm && e2eJs.wasm_read_start_ms === undefined) {
      e2eJs.wasm_read_start_ms = t;
      e2eJs.wasm_read_end_ms = now();
    }
    return r;
  };

  const origInstantiate = WebAssembly.instantiate;
  WebAssembly.instantiate = async function (...args) {
    if (e2eJs.inst_start_ms === undefined) e2eJs.inst_start_ms = now();
    const r = await origInstantiate.apply(this, args);
    if (e2eJs.inst_end_ms === undefined) e2eJs.inst_end_ms = now();
    return r;
  };

  Module['onRuntimeInitialized'] = () => {
    e2eJs.runtime_ready_ms = now();
    process.stderr.write('E2E_JS ' + JSON.stringify(e2eJs) + '\n');
  };
}
