// e2e.html 을 headless Chrome 에서 실행하고 결과를 JSON 한 줄로 stdout 에 쓴다 (run-e2e-chrome.py 가 호출).
//
//   node run-e2e-chrome.mjs <mode> <gguf 파일명> [e2e 인자...]
//
// mode
//   cold     새 프로필(빈 캐시)로 첫 방문. Node 의 wasm 구성에 해당
//   eager    cold 와 같고 V8 플래그 --no-liftoff --no-wasm-lazy-compilation (Node 의 wasm-eager-turbofan 에 해당)
//   revisit  새 프로필로 한 번 방문한 뒤, 같은 브라우저의 새 탭에서 다시 방문한 두 번째 결과.
//            .js/.wasm 은 캐시 가능 헤더로 주므로 브라우저의 HTTP 캐시와 wasm 컴파일 코드 캐시를 쓸 수 있다.
//            모델은 no-store 로 매번 받는다 (캐시하지 않음).
// 환경변수: CHROME, BIN_DIR, E2E_JS (기본 e2e-web.js), MODELS, PROMPT, TIMEOUT_S, REVISIT_GAP_MS (기본 2000)
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import puppeteer from 'puppeteer-core';

const [mode, model, ...args] = process.argv.slice(2);
if (!['cold', 'eager', 'revisit'].includes(mode) || !model) {
  console.error('usage: run-e2e-chrome.mjs <cold|eager|revisit> <model.gguf> [args...]');
  process.exit(2);
}
const HERE = path.dirname(new URL(import.meta.url).pathname);
const WS = process.env.WASM_STUDY || path.join(os.homedir(), 'wasm-study');
const BIN_DIR = process.env.BIN_DIR || path.join(WS, 'e2e-bin');
const MODELS = process.env.MODELS || path.join(WS, 'models');
const PROMPT = process.env.PROMPT || path.join(HERE, '../e2e/prompt.txt');
const TIMEOUT_S = +(process.env.TIMEOUT_S || 900);
const GAP_MS = +(process.env.REVISIT_GAP_MS || 2000);

const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.txt': 'text/plain' };
let pending = null;
const server = http.createServer((req, res) => {
  res.setHeader('Cross-Origin-Opener-Policy', 'same-origin');
  res.setHeader('Cross-Origin-Embedder-Policy', 'require-corp');
  res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
  const url = new URL(req.url, 'http://x');
  if (req.method === 'POST' && url.pathname === '/result') {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => { res.end('ok'); pending(JSON.parse(body)); });
    return;
  }
  let file, cache = 'no-store';
  if (url.pathname === '/e2e.html') file = path.join(HERE, 'e2e.html');
  else if (url.pathname === '/prompt.txt') file = PROMPT;
  else if (url.pathname.startsWith('/bin/')) { file = path.join(BIN_DIR, path.basename(url.pathname)); cache = 'public, max-age=86400'; }
  else if (url.pathname.startsWith('/models/')) file = path.join(MODELS, path.basename(url.pathname));
  if (!file || !fs.existsSync(file)) { res.statusCode = 404; res.end(); return; }
  const st = fs.statSync(file);
  res.setHeader('Content-Type', TYPES[path.extname(file)] || 'application/octet-stream');
  res.setHeader('Content-Length', st.size);
  res.setHeader('Cache-Control', cache);
  res.setHeader('Last-Modified', st.mtime.toUTCString());
  fs.createReadStream(file).pipe(res);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const port = server.address().port;

const flags = ['--no-sandbox', '--no-first-run', '--no-default-browser-check'];
if (mode === 'eager') flags.push('--js-flags=--no-liftoff --no-wasm-lazy-compilation');
const tLaunch0 = Date.now();
const browser = await puppeteer.launch({ executablePath: process.env.CHROME, headless: true, args: flags });
const browserLaunchMs = Date.now() - tLaunch0;
const cdp = await browser.target().createCDPSession();
const { product, jsVersion } = await cdp.send('Browser.getVersion');

async function visit() {
  const page = await browser.newPage();
  const q = new URLSearchParams({ model, args: JSON.stringify(args), js: process.env.E2E_JS || 'e2e-web.js' });
  const result = new Promise((r) => { pending = r; });
  const timer = setTimeout(() => pending({ status: 'timeout', lines: [], page: {} }), TIMEOUT_S * 1000);
  await page.goto(`http://127.0.0.1:${port}/e2e.html?${q}`);
  const r = await result;
  clearTimeout(timer);
  await page.close();
  return r;
}

const visits = [await visit()];
if (mode === 'revisit' && visits[0].status === 'exit 0') {
  await new Promise((r) => setTimeout(r, GAP_MS));
  visits.push(await visit());
}
await browser.close();
server.close();

const r = visits[visits.length - 1];
const out = r.lines.filter((l) => l.startsWith('{')).pop();
const rec = {
  status: r.status, mode, browser: product, v8: jsVersion, isolated: r.isolated, browser_launch_ms: browserLaunchMs,
  page: r.page, e2e: out ? JSON.parse(out) : null,
  first_visit: mode === 'revisit' ? { page: visits[0].page, e2e: JSON.parse(visits[0].lines.filter((l) => l.startsWith('{')).pop() || 'null') } : undefined,
  stderr: r.lines.filter((l) => l.startsWith('#ERR')).slice(-10),
};
process.stdout.write(JSON.stringify(rec) + '\n');
process.exit(r.status === 'exit 0' && out ? 0 : 1);
