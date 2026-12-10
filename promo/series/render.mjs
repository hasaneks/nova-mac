// Records a film: node series/render.mjs <film> <lang> [--stills 1.5,6,12] [--draft] [--fps 60] [--music track.mp3]
//   --stills  PNG frames at those seconds into promo/out/stills/ (style frames, cheap)
//   --draft   960×540, 30 fps (animatics); default 1920×1080, 60 fps
// Frames go to promo/out/frames/<film>-<lang>/ and are reused, so a stopped render resumes where it left off.
// It waits while the machine is busy (1-minute load above half the cores) and runs at low priority.
import { chromium } from 'playwright-core';
import { createServer } from 'node:http';
import { readFile, mkdir, writeFile, access } from 'node:fs/promises';
import { spawn } from 'node:child_process';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '..', '..');                       // repository root, served as /
const out = path.resolve(here, '..', 'out');
const args = process.argv.slice(2);
const flag = (name, fallback) => { const i = args.indexOf(name); if (i < 0) return fallback; const v = args[i + 1]; args.splice(i, 2); return v; };
const bool = (name) => { const i = args.indexOf(name); if (i < 0) return false; args.splice(i, 1); return true; };
const stills = flag('--stills', null);
const draft = bool('--draft');
const music = flag('--music', null);
const fps = Number(flag('--fps', draft ? 30 : 60));
const [film = '01', lang = 'tr'] = args;
const scale = draft ? 0.5 : 1;
try { os.setPriority(15); } catch {}

const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json',
  '.jpg': 'image/jpeg', '.png': 'image/png', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.woff': 'font/woff', '.mp3': 'audio/mpeg', '.wav': 'audio/wav' };
const server = createServer(async (req, res) => {
  const file = path.join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname));
  if (!file.startsWith(root)) { res.writeHead(403).end(); return; }
  try { const data = await readFile(file); res.writeHead(200, { 'content-type': types[path.extname(file)] || 'application/octet-stream' }).end(data); }
  catch { res.writeHead(404).end(); }
}).listen(0, '127.0.0.1');
await new Promise((r) => server.once('listening', r));
const base = `http://127.0.0.1:${server.address().port}/promo/series/index.html?film=${film}&lang=${lang}&record`;

// NOVA_LOAD (fraction of the cores, default 0.5) sets how busy the Mac may be before rendering pauses.
const busy = () => os.loadavg()[0] > os.cpus().length * Number(process.env.NOVA_LOAD || 0.5);
async function waitForQuiet() {
  let said = false;
  while (busy()) { if (!said) { console.log(`waiting: load ${os.loadavg()[0].toFixed(1)}`); said = true; } await new Promise((r) => setTimeout(r, 15000)); }
}

const chrome = process.env.CHROME_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const browser = await chromium.launch({ executablePath: chrome, args: ['--force-color-profile=srgb'] });
const page = await browser.newPage({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: scale });
const errors = [];
page.on('pageerror', (e) => errors.push(String(e)));
await page.goto(base);
const loaded = await page.waitForFunction(() => window.seek, null, { timeout: 30000 }).then(() => true, () => false);
if (!loaded) { console.error('film did not load:', errors.join('\n') || '(no page error)'); await browser.close(); server.close(); process.exit(1); }
await page.evaluate(() => window.ready);
const duration = await page.evaluate(() => window.DURATION);

if (stills) {
  await mkdir(path.join(out, 'stills'), { recursive: true });
  for (const t of stills.split(',').map(Number)) {
    await page.evaluate((x) => window.seek(x), t);
    await page.screenshot({ path: path.join(out, 'stills', `${film}-${lang}-${String(t).replace('.', '_')}.png`) });
  }
  console.log(`stills: ${stills}`, errors.length ? errors : '');
} else {
  const dir = path.join(out, 'frames', `${film}-${lang}${draft ? '-draft' : ''}`);
  await mkdir(dir, { recursive: true });
  const frames = Math.round(duration * fps);
  for (let i = 0; i < frames; i++) {
    const file = path.join(dir, `${String(i).padStart(5, '0')}.jpg`);
    if (await access(file).then(() => true, () => false)) continue;
    if (i % fps === 0) await waitForQuiet();
    await page.evaluate((x) => window.seek(x), i / fps);
    await writeFile(file, await page.screenshot({ type: 'jpeg', quality: draft ? 85 : 95 }));
    if (i % (fps * 5) === 0) console.log(`${film}-${lang}: ${Math.round((i / frames) * 100)}%`);
  }
  // Sound: the synthesized cues (and music, or the given track), mastered to −14 LUFS.
  const wav = path.join(dir, 'sound.wav');
  await writeFile(wav, Buffer.from(await page.evaluate(async (m) => (window.soundtrackWav ? window.soundtrackWav({ music: m }) : ''), !music), 'base64'));
  const mp4 = path.join(out, `nova-${film}-${lang}${draft ? '-draft' : ''}.mp4`);
  const master = 'loudnorm=I=-14:TP=-1.5:LRA=11,aresample=48000';
  const audio = music
    ? ['-i', music, '-filter_complex', `[2:a]atrim=0:${duration},afade=t=out:st=${duration - 2}:d=2[m];[1:a][m]amix=inputs=2:normalize=0,${master}[a]`, '-map', '0:v', '-map', '[a]']
    : ['-map', '0:v', '-map', '1:a', '-af', master];
  await new Promise((resolve, reject) => spawn('nice', ['-n', '15', 'ffmpeg', '-y', '-loglevel', 'error', '-framerate', String(fps), '-i', path.join(dir, '%05d.jpg'), '-i', wav,
    ...audio, '-c:a', 'aac', '-b:a', '256k', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', draft ? '23' : '16', '-preset', 'slow', '-movflags', '+faststart', mp4],
    { stdio: 'inherit' }).on('close', (c) => (c === 0 ? resolve() : reject(new Error(`ffmpeg ${c}`)))));
  console.log(`wrote ${mp4}`, errors.length ? errors : '');
}
await browser.close();
server.close();
