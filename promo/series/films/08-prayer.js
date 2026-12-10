// 08 · Namaz Vakitleri — a day passes in ten seconds: the sky moves from dawn to night and each prayer lights up
// as its time comes; then the Mac rests and Standby keeps the time.
import { el, image, set, tr, prog, clamp, ease, out, lerp, media } from '../kit.js';
import { Title } from '../titles.js';
import { particles } from '../fx.js';

export const DURATION = 19;
const K = 1920 / 1800;
// Sky per prayer (top, horizon) in mosque tones, and the times row (render y of each row in notch-prayer).
const PHASES = [
  { sky: ['#1b1440', '#c98a7d'], row: 133 },   // Sabah: indigo night giving way to a rose dawn
  { sky: ['#0d4d5a', '#a8dccf'], row: 193 },   // Öğle: tile turquoise
  { sky: ['#4a2f14', '#e6b867'], row: 253 },   // İkindi: old gold
  { sky: ['#35102b', '#d4733c'], row: 315 },   // Akşam: crimson and amber
  { sky: ['#040918', '#0e2a36'], row: 377 },   // Yatsı: deep night
];

const PHASE = 1.9;

// A mosque on the horizon: a central dome on its drum, half domes, four minarets with crescent finials.
const MOSQUE = `<svg viewBox="0 0 1920 440" width="1920" height="440" xmlns="http://www.w3.org/2000/svg">
  <g fill="#070b16">
    <rect x="0" y="392" width="1920" height="48"/>
    <rect x="560" y="300" width="800" height="100"/>
    <rect x="800" y="230" width="320" height="80"/>
    <path d="M790 238 A170 150 0 0 1 1130 238 Z"/>
    <path d="M950 92 h20 v-26 h-20 Z"/>
    <path d="M600 304 A110 90 0 0 1 820 304 Z"/><path d="M1100 304 A110 90 0 0 1 1320 304 Z"/>
    <path d="M500 330 A70 56 0 0 1 640 330 Z"/><path d="M1280 330 A70 56 0 0 1 1420 330 Z"/>
    ${[380, 470, 1430, 1520].map((x, i) => { const top = i % 3 === 0 ? 110 : 60;
      return `<rect x="${x}" y="${top + 40}" width="30" height="${400 - top - 40}"/><path d="M${x - 2} ${top + 40} L${x + 15} ${top - 10} L${x + 32} ${top + 40} Z"/>` +
        `<rect x="${x - 8}" y="${top + 120}" width="46" height="10" rx="3"/><rect x="${x - 8}" y="${top + 230}" width="46" height="10" rx="3"/>`; }).join('')}
  </g>
  <g fill="#070b16">
    ${[[960, 50], [395, 90], [485, 40], [1445, 40], [1535, 90]].map(([x, y]) => `<path d="M${x - 9} ${y} a12 12 0 1 0 18 0 a9 9 0 1 1 -18 0 Z"/>`).join('')}
  </g>
  <g class="windows" fill="#f5c76b">
    ${[0, 1, 2, 3, 4, 5, 6, 7].map((i) => `<path d="M${620 + i * 90} 372 v-34 a14 14 0 0 1 28 0 v34 Z"/>`).join('')}
    ${[0, 1, 2, 3, 4].map((i) => `<path d="M${850 + i * 52} 296 v-30 a11 11 0 0 1 22 0 v30 Z"/>`).join('')}
  </g>
</svg>`;
// Eight-pointed stars, the tiling of mosque walls and doors, drawn faintly over the sky.
const PATTERN = `url("data:image/svg+xml,${encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="140" height="140" viewBox="0 0 140 140"><g fill="none" stroke="#f5d48a" stroke-width="1.4"><rect x="35" y="35" width="70" height="70"/><rect x="35" y="35" width="70" height="70" transform="rotate(45 70 70)"/><circle cx="70" cy="70" r="18"/><path d="M0 0 L35 35 M140 0 L105 35 M0 140 L35 105 M140 140 L105 105"/></g></svg>')}")`;

const hex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
const mix = (a, b, p) => `rgb(${hex(a).map((v, i) => Math.round(lerp(v, hex(b)[i], p))).join(',')})`;

export const day = () => ({
  setup(L) {
    this.sky = el('div', '', L, { position: 'absolute', inset: '0' });
    this.pattern = el('div', '', L, { position: 'absolute', inset: '0', backgroundImage: PATTERN, backgroundSize: '140px 140px', mixBlendMode: 'overlay',
      WebkitMaskImage: 'linear-gradient(#000, transparent 75%)', maskImage: 'linear-gradient(#000, transparent 75%)' });
    this.rays = el('div', '', L, { position: 'absolute', left: '0', top: '0', width: '2400px', height: '2400px', margin: '-1200px 0 0 -1200px', borderRadius: '50%', mixBlendMode: 'screen',
      background: 'repeating-conic-gradient(from 0deg, rgba(255,236,190,0.16) 0deg 4deg, transparent 4deg 16deg)', WebkitMaskImage: 'radial-gradient(closest-side, #000, transparent)', maskImage: 'radial-gradient(closest-side, #000, transparent)' });
    this.sun = el('div', '', L, { position: 'absolute', left: '0', top: '0', width: '170px', height: '170px', marginLeft: '-85px', marginTop: '-85px', borderRadius: '50%' });
    this.stars = particles(L, 160);
    this.mosque = el('div', '', L, { position: 'absolute', left: '0', bottom: '0', width: '1920px', height: '440px' });
    this.mosque.innerHTML = MOSQUE;
    this.windows = this.mosque.querySelector('.windows');
    // Just the panel: the measured box also holds its shadow and the tab bar below it.
    const geo = window.GEOMETRY[document.documentElement.lang === 'en' ? 'en' : 'tr']['notch-prayer'];
    const x0 = geo.panel[0] + 36, x1 = geo.panel[2] - 36, y1 = geo.bar[1] - 100;
    this.card = el('div', '', L, { position: 'absolute', left: `${960 - (x1 - x0) * K * 0.36}px`, top: '230px', width: `${(x1 - x0) * K * 0.72}px`, height: `${y1 * K * 0.72}px`,
      borderRadius: '0 0 36px 36px', overflow: 'hidden', boxShadow: '0 40px 120px rgba(0,0,0,0.55), 0 0 0 1px rgba(245,212,138,0.25)' });
    this.img = image(media('notch-prayer'), this.card, { left: `${-x0 * K * 0.72}px`, top: '0px', width: `${1920 * 0.72}px` });
    this.hi = el('div', '', this.card, { position: 'absolute', left: `${(800 - x0) * K * 0.72}px`, width: `${(1590 - 800) * K * 0.72}px`, height: '42px', borderRadius: '12px', mixBlendMode: 'screen' });
    this.t = new Title(L, tr('Namaz Vakitleri', 'Prayer Times'), 'focus', { y: 70, size: 112, glow: '#f5d48a', color: '#fff7e6', hold: 99 });
  },
  draw(t) {
    const k = clamp(t / PHASE, 0, PHASES.length - 1), i = Math.floor(k), f = ease(k - i);
    const a = PHASES[i], b = PHASES[Math.min(i + 1, PHASES.length - 1)];
    set(this.sky, { background: `linear-gradient(${mix(a.sky[0], b.sky[0], f)}, ${mix(a.sky[1], b.sky[1], f)} 78%)` });
    const dayP = clamp(t / (PHASE * 4));
    const night = clamp((t - PHASE * 3.6) / 1.2);
    const sx = lerp(260, 1660, dayP), sy = 860 - Math.sin(Math.PI * dayP) * 600 + night * 60;
    set(this.sun, { transform: `translate(${sx}px, ${sy}px)`,
      background: night > 0.5 ? 'radial-gradient(circle at 35% 35%, #fff, #e2e8f0 60%, #94a3b8)' : 'radial-gradient(circle, #fff8e1, #f5c76b 55%, rgba(245,199,107,0))',
      boxShadow: night > 0.5 ? '0 0 80px rgba(226,232,240,0.5)' : '0 0 140px 50px rgba(245,199,107,0.45)' });
    set(this.rays, { transform: `translate(${sx}px, ${sy}px) rotate(${t * 4}deg)`, opacity: (1 - night) * 0.9 });
    set(this.pattern, { opacity: 0.18 + 0.12 * night, backgroundPosition: `${t * 6}px 0` });
    this.stars.draw('stars', night, t, { colors: ['#fff', '#fde68a'], size: 1.5 });
    // The mosque's windows light up as the evening comes.
    set(this.windows, { opacity: clamp((t - PHASE * 2.6) / 2) * (0.85 + 0.15 * Math.sin(t * 3)), filter: 'drop-shadow(0 0 10px #f5c76b)' });
    const row = PHASES[Math.round(k)].row;
    set(this.hi, { top: `${(row - 21) * K * 0.72}px`, background: `linear-gradient(90deg, rgba(245,199,107,0.75), transparent)`, opacity: 0.5 + 0.25 * Math.sin(t * 5) });
    set(this.card, { transform: `translateY(${(1 - out(clamp(t / 0.8))) * 80}px)`, opacity: out(clamp(t / 0.6)) });
    this.t.draw(t - 0.2);
  },
});

/** The Mac goes to sleep, Standby keeps the time. */
export const rest = () => ({
  setup(L) {
    this.img = image(media('standby'), L, { left: '0px', top: '0px', width: '1920px', height: '1080px' });
    this.dim = el('div', '', L, { position: 'absolute', inset: '0', background: '#000' });
    this.stars = particles(L, 120);
    this.t = new Title(L, tr('Bekleme', 'Standby'), 'breathe', { y: 470, size: 170, glow: '#a5b4fc', hold: 2.2 });
  },
  draw(t) {
    const wake = ease(prog(t, 2.6, 3.6));
    set(this.dim, { opacity: 1 - wake * 1 });
    set(this.img, { filter: `blur(${(1 - wake) * 20}px)`, transform: `scale(${1.06 - 0.06 * wake})` });
    this.stars.draw('stars', 1 - wake, t, { colors: ['#fff', '#c7d2fe'], size: 1.4 });
    this.t.draw(t - 0.3);
  },
});

export function build(film) {
  film.shot(0, 11, day(), null).shot(11, 8, rest(), { kind: 'notchClose', len: 1.1, color: 'rgba(165,180,252,0.9)' });
  PHASES.forEach((_, i) => film.cue(i * PHASE + 0.05, 'chime'));
  film.cue(11, 'sleep').cue(13.6, 'wake');
}
