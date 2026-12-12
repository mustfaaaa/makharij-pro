// Prints out/qaida.html (from build_html.py) to docs/Noorani-Qaida-recording-script.pdf
// through headless Chrome, which shapes Arabic and its harakaat correctly.
// usage: node scripts/qaida_pdf/print_pdf.mjs [chrome.exe]
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '../..');
const CHROME = process.argv[2] || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const PORT = 9341;
const out = join(root, 'docs', 'Noorani-Qaida-recording-script.pdf');

const chrome = spawn(CHROME, [
  '--headless=new', `--remote-debugging-port=${PORT}`, `--user-data-dir=${join(tmpdir(), 'qaida-pdf-chrome')}`,
  '--allow-file-access-from-files', '--no-first-run', '--no-default-browser-check', 'about:blank',
], { stdio: 'ignore' });

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
try {
  let version;
  for (let i = 0; i < 100 && !version; i++) {
    try { version = await (await fetch(`http://127.0.0.1:${PORT}/json/version`)).json(); } catch { await sleep(150); }
  }
  if (!version) throw new Error('Chrome did not start');
  const ws = new WebSocket(version.webSocketDebuggerUrl);
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  let id = 0; const pending = new Map();
  ws.onmessage = (ev) => {
    const m = JSON.parse(ev.data);
    if (m.id && pending.has(m.id)) { const { res, rej } = pending.get(m.id); pending.delete(m.id); m.error ? rej(new Error(JSON.stringify(m.error))) : res(m.result); }
  };
  const send = (method, params = {}, sessionId) => new Promise((res, rej) => { const i = ++id; pending.set(i, { res, rej }); ws.send(JSON.stringify({ id: i, method, params, sessionId })); });
  const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
  const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  const s = (m, p) => send(m, p, sessionId);
  await s('Page.enable');
  await s('Page.navigate', { url: pathToFileURL(join(here, 'out', 'qaida.html')).href });
  for (let i = 0; ; i++) {
    const r = await s('Runtime.evaluate', { expression: 'window.__ready === true', returnByValue: true });
    if (r.result.value) break;
    if (i > 200) throw new Error('page never became ready');
    await sleep(100);
  }
  const fonts = await s('Runtime.evaluate', { expression: 'document.fonts.check("25pt Quran") && document.fonts.check("25pt QaidaStd") && document.fonts.check("700 20pt Amiri") && document.fonts.check("10pt Figtree")', returnByValue: true });
  if (!fonts.result.value) throw new Error('fonts did not load');
  const { data } = await s('Page.printToPDF', { printBackground: true, preferCSSPageSize: true, displayHeaderFooter: false });
  mkdirSync(dirname(out), { recursive: true });
  writeFileSync(out, Buffer.from(data, 'base64'));
  console.log('wrote', out);
  ws.close();
} finally {
  chrome.kill();
}
