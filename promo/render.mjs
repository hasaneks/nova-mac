// Renders promo/index.html to MP4, frame by frame: node render.mjs [en|tr] [fps] [--music track.mp3] [--crf 18]
// Output: promo/out/nova-promo-<lang>.mp4 (kept out of git; upload it to YouTube).
// With --music the track replaces the synthesized music; the UI sounds stay on top of it.
// Needs ffmpeg and a local Google Chrome (playwright-core downloads no browser).
import { chromium } from 'playwright-core';
import { spawn } from 'node:child_process';
import { writeFileSync, rmSync, mkdirSync } from 'node:fs';
import os from 'node:os';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';

const args = process.argv.slice(2);
const musicAt = args.indexOf('--music');
const music = musicAt >= 0 ? path.resolve(args.splice(musicAt, 2)[1]) : null;
const crfAt = args.indexOf('--crf');
const crf = crfAt >= 0 ? args.splice(crfAt, 2)[1] : '18';
const lang = args[0] === 'tr' ? 'tr' : 'en';
const fps = Number(args[1] || 30);
const here = path.dirname(fileURLToPath(import.meta.url));
const output = path.join(here, 'out', `nova-promo-${lang}.mp4`);
mkdirSync(path.dirname(output), { recursive: true });
const chrome = process.env.CHROME_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';

const browser = await chromium.launch({ executablePath: chrome, args: ['--allow-file-access-from-files', '--force-color-profile=srgb'] });
const page = await browser.newPage({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: 1 });
await page.goto(pathToFileURL(path.join(here, 'index.html')).href + `?lang=${lang}&record`);
await page.evaluate(() => window.ready);
const duration = await page.evaluate(() => window.DURATION);
// The soundtrack is synthesized in the page (audio.js) and muxed under the frames.
const wav = path.join(os.tmpdir(), `nova-promo-${lang}-${process.pid}.wav`);
writeFileSync(wav, Buffer.from(await page.evaluate((m) => window.soundtrackWav({ music: m }), !music), 'base64'));

// Mastered to -14 LUFS, the usual target for online video.
const master = 'loudnorm=I=-14:TP=-1.5:LRA=11,aresample=48000';
const audio = music
  ? ['-i', music, '-filter_complex', `[2:a]atrim=0:${duration},afade=t=out:st=${duration - 3}:d=3[m];[1:a][m]amix=inputs=2:normalize=0,${master}[a]`, '-map', '0:v', '-map', '[a]']
  : ['-map', '0:v', '-map', '1:a', '-af', master];
const ffmpeg = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', String(fps), '-c:v', 'mjpeg', '-i', '-', '-i', wav,
  ...audio, '-c:a', 'aac', '-b:a', '192k', '-shortest', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-crf', crf, '-preset', 'slow', '-movflags', '+faststart', output],
  { stdio: ['pipe', 'inherit', 'inherit'] });

const frames = Math.round(duration * fps);
for (let i = 0; i < frames; i++) {
  await page.evaluate((t) => window.seek(t), i / fps);
  const jpeg = await page.screenshot({ type: 'jpeg', quality: 92 });
  if (!ffmpeg.stdin.write(jpeg)) await new Promise((r) => ffmpeg.stdin.once('drain', r));
  if (i % (fps * 10) === 0) console.log(`${lang}: ${Math.round((i / frames) * 100)}%`);
}
ffmpeg.stdin.end();
await new Promise((resolve, reject) => ffmpeg.on('close', (code) => (code === 0 ? resolve() : reject(new Error(`ffmpeg ${code}`)))));
await browser.close();
rmSync(wav, { force: true });
console.log(`wrote ${output}`);
