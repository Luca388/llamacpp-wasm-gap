// Chrome(headless) 에서 llama-bench 웹 빌드를 한 번 실행하고 CSV 를 저장한다. 매 실행 새 브라우저.
//
//   node run-chrome.mjs <gguf 파일명> <출력 csv> [llama-bench 인자...]
//
// 환경변수: CHROME (실행 파일), BIN_DIR (build-wasm-web-bench/bin), MODELS (모델 폴더), JS (기본 llama-bench.js),
//           JS_FLAGS (V8 플래그, 한 인자로 전달), CHROME_FLAGS (추가 플래그, 공백 구분), TIMEOUT_S (기본 1800)
// 모델 파일명을 '-' 로 주면 모델 없이 실행한다 (test-backend-ops).
// 코어 고정은 이 스크립트를 taskset 으로 실행해 브라우저 프로세스 전체에 상속시킨다.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import puppeteer from 'puppeteer-core';

const [model, outCsv, ...args] = process.argv.slice(2);
if (!model || !outCsv) { console.error('usage: run-chrome.mjs <model.gguf> <out.csv> [args...]'); process.exit(2); }
const HERE = path.dirname(new URL(import.meta.url).pathname);
const BIN_DIR = process.env.BIN_DIR || path.join(os.homedir(), 'llama.cpp/build-wasm-web-bench/bin');
const MODELS = process.env.MODELS || path.join(os.homedir(), 'wasm-study/models');
const CHROME = process.env.CHROME;
const TIMEOUT_S = +(process.env.TIMEOUT_S || 1800);

const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.gguf': 'application/octet-stream' };
let resolveResult;
const result = new Promise((r) => { resolveResult = r; });

const server = http.createServer((req, res) => {
  // cross-origin isolation (SharedArrayBuffer 필요)
  res.setHeader('Cross-Origin-Opener-Policy', 'same-origin');
  res.setHeader('Cross-Origin-Embedder-Policy', 'require-corp');
  res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
  const url = new URL(req.url, 'http://x');
  if (req.method === 'POST' && url.pathname === '/result') {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => { res.end('ok'); resolveResult(JSON.parse(body)); });
    return;
  }
  let file;
  if (url.pathname === '/bench.html') file = path.join(HERE, 'bench.html');
  else if (url.pathname.startsWith('/bin/')) file = path.join(BIN_DIR, path.basename(url.pathname));
  else if (url.pathname.startsWith('/models/')) file = path.join(MODELS, path.basename(url.pathname));
  if (!file || !fs.existsSync(file)) { res.statusCode = 404; res.end(); return; }
  res.setHeader('Content-Type', TYPES[path.extname(file)] || 'application/octet-stream');
  fs.createReadStream(file).pipe(res);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const port = server.address().port;

const browser = await puppeteer.launch({
  executablePath: CHROME,
  headless: true,
  args: ['--no-sandbox', '--no-first-run', '--no-default-browser-check',
         ...(process.env.JS_FLAGS ? [`--js-flags=${process.env.JS_FLAGS}`] : []),
         ...(process.env.CHROME_FLAGS ? process.env.CHROME_FLAGS.split(' ') : [])],
});
const version = await browser.version();
const cdp = await browser.target().createCDPSession();
const { jsVersion } = await cdp.send('Browser.getVersion');
const page = await browser.newPage();
const q = new URLSearchParams({ model, args: JSON.stringify(args), js: process.env.JS || 'llama-bench.js' });
await page.goto(`http://127.0.0.1:${port}/bench.html?${q}`);

const timer = setTimeout(() => resolveResult({ status: 'timeout', lines: [] }), TIMEOUT_S * 1000);
const r = await result;
clearTimeout(timer);
await browser.close();
server.close();

const csv = r.lines.filter((l) => !l.startsWith('#ERR'));
fs.writeFileSync(outCsv, csv.join('\n') + '\n');
fs.writeFileSync(outCsv + '.meta', JSON.stringify({
  browser: version, v8: jsVersion, ua: r.ua, crossOriginIsolated: r.isolated, hardwareConcurrency: r.hc,
  status: r.status, model, args, js: process.env.JS || 'llama-bench.js', js_flags: process.env.JS_FLAGS || '', t_model_fetch_ms: r.t_fetch_ms, stderr: r.lines.filter((l) => l.startsWith('#ERR')).slice(-20),
}, null, 1) + '\n');
console.log(`${model}: ${r.status} (${version}, V8 ${jsVersion}, isolated=${r.isolated})`);
process.exit(r.status === 'exit 0' ? 0 : 1);
