// Loads one film (?film=00…08&lang=tr|en) onto the stage and exposes the recording interface:
// window.ready, window.seek(t), window.DURATION, window.PROMO_EVENTS (sound cues).
import { Film, params } from './kit.js';
import { finish } from './fx.js';

const id = (params.get('film') || '01').padStart(2, '0');
const stage = document.getElementById('stage');
const modules = { '00': 'nova', '01': 'notch', '02': 'ai', '03': 'music', '04': 'home', '05': 'routines', '06': 'widgets', '07': 'system', '08': 'prayer' };
const mod = await import(`./films/${id}-${modules[id]}.js`);
const film = new Film(stage, { duration: mod.DURATION });
mod.build(film);
finish(stage);

window.DURATION = film.duration;
// Music follows the film: groove after the opening, the hook from a third in, a short tail at the end.
const d = film.duration;
window.MUSIC_PLAN = mod.MUSIC_PLAN || { groove: [[Math.min(4, d * 0.2), d - 1.5]], hook: [[d * 0.35, d - 1.5]], hats: [[Math.min(4, d * 0.2), d - 1]],
  arp: [[0.3, d - 0.5]], fills: [d * 0.35] };
window.PROMO_EVENTS = film.events.sort((a, b) => a.t - b.t);
window.seek = (t) => film.seek(t);
window.ready = Promise.all([...document.images].map((i) => i.decode().catch(() => {}))).then(() => document.fonts.ready);
await window.ready;
window.seek(0);

if (!params.has('record')) {
  const fit = () => { const k = Math.min(innerWidth / 1920, innerHeight / 1080); stage.style.transform = `scale(${k})`; };
  addEventListener('resize', fit); fit();
  const t0 = performance.now();
  const loop = () => { window.seek(((performance.now() - t0) / 1000) % film.duration); requestAnimationFrame(loop); };
  loop();
}
