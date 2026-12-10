// 07 · Sistem — the Mac's vitals race on huge gauges; a radar sweeps the disk, the found gigabytes climb, and the
// junk spirals into the Trash.
import { el, image, set, tr, prog, clamp, ease, out, lerp, asset, rand, spring, inExpo } from '../kit.js';
import { Title } from '../titles.js';
import { backdrop, particles } from '../fx.js';
import { desk } from '../desk.js';

export const DURATION = 22;
const fmt = (v, d = 1) => v.toLocaleString(document.documentElement.lang === 'tr' ? 'tr-TR' : 'en-US', { minimumFractionDigits: d, maximumFractionDigits: d });

function gauge(L, x, label, color) {
  const box = el('div', '', L, { position: 'absolute', left: `${x}px`, top: '640px', width: '300px', height: '300px' });
  box.innerHTML = `<svg viewBox="0 0 300 300" width="300" height="300"><circle cx="150" cy="150" r="128" fill="none" stroke="rgba(255,255,255,0.1)" stroke-width="18"/><circle class="a" cx="150" cy="150" r="128" fill="none" stroke="${color}" stroke-width="18" stroke-linecap="round" transform="rotate(-90 150 150)" stroke-dasharray="804" stroke-dashoffset="804" style="filter:drop-shadow(0 0 18px ${color})"/></svg>`;
  const num = el('div', '', box, { position: 'absolute', inset: '0', display: 'grid', placeItems: 'center', fontSize: '76px', fontWeight: '900', fontVariantNumeric: 'tabular-nums' });
  const cap = el('div', '', box, { position: 'absolute', left: '0', right: '0', top: '196px', textAlign: 'center', fontSize: '26px', fontWeight: '700', color, letterSpacing: '4px' });
  cap.textContent = label;
  return { box, arc: box.querySelector('.a'), num };
}

export const vitals = () => ({
  setup(L) {
    this.bg = backdrop(L, ['#065f46', '#1e3a8a', '#0e7490'], '#030608');
    this.grid = el('div', '', L, { position: 'absolute', inset: '0', backgroundImage: 'linear-gradient(rgba(94,234,212,0.07) 1px, transparent 1px), linear-gradient(90deg, rgba(94,234,212,0.07) 1px, transparent 1px)', backgroundSize: '64px 64px' });
    this.d = desk(L, ['notch-system']);
    // The desktop fades into the dark below the panel, like a screen in a dim room.
    el('div', '', L, { position: 'absolute', inset: '0', background: 'linear-gradient(transparent 22%, #030608 52%)' });
    this.g = [gauge(L, 330, 'CPU', '#34d399'), gauge(L, 810, 'RAM', '#60a5fa'), gauge(L, 1290, 'SSD', '#f472b6')];
    this.t = new Title(L, tr('Sistem', 'System'), 'counter', { y: 400, size: 190, glow: '#5eead4', hold: 1.6 });
  },
  draw(t) {
    this.bg.draw(t);
    set(this.grid, { backgroundPosition: `0 ${t * 40}px` });
    this.d.hideAll();
    this.d.grow('notch-system', prog(t, 0.2, 1.1));
    this.t.draw(t - 0.3);
    // Gauges race up, then settle as Nova frees memory.
    const targets = [[96, 31], [88, 54], [74, 61]];
    this.g.forEach((g, i) => {
      const up = out(prog(t, 2.2 + i * 0.12, 3.4 + i * 0.12)), down = ease(prog(t, 4.2, 5.4));
      const v = lerp(0, targets[i][0], up) - (targets[i][0] - targets[i][1]) * down;
      g.arc.setAttribute('stroke-dashoffset', String(804 * (1 - v / 100)));
      g.num.textContent = `${Math.round(v)}%`;
      set(g.box, { opacity: out(prog(t, 2.0 + i * 0.12, 2.5 + i * 0.12)), transform: `translateY(${(1 - out(prog(t, 2.0 + i * 0.12, 2.6 + i * 0.12))) * 60}px)` });
    });
  },
});

/** The disk as a field of files; a radar sweep finds the junk, the counter climbs, the junk spirals away. */
export const scan = () => {
  const COLS = 30, ROWS = 13, CELL = 52;
  const COLORS = ['#f472b6', '#60a5fa', '#fbbf24', '#34d399', '#a78bfa'];
  return {
    setup(L) {
      this.bg = backdrop(L, ['#0e7490', '#4c1d95', '#be185d'], '#04060a');
      this.field = el('div', '', L, { position: 'absolute', left: `${(1920 - COLS * CELL) / 2}px`, top: '180px', width: `${COLS * CELL}px`, height: `${ROWS * CELL}px` });
      this.tiles = [];
      for (let r = 0; r < ROWS; r++) for (let c = 0; c < COLS; c++) {
        const i = r * COLS + c, junk = rand(i) < 0.32;
        this.tiles.push({ e: el('i', '', this.field, { position: 'absolute', left: `${c * CELL}px`, top: `${r * CELL}px`, width: `${CELL - 10}px`, height: `${CELL - 10}px`, borderRadius: '10px' }),
          junk, c, r, color: COLORS[Math.floor(rand(i + 7) * COLORS.length)], ang: Math.atan2(r - ROWS / 2, c - COLS / 2) });
      }
      this.sweep = el('div', '', L, { position: 'absolute', left: '960px', top: '518px', width: '2400px', height: '2400px', margin: '-1200px 0 0 -1200px', borderRadius: '50%',
        background: 'conic-gradient(from 0deg, rgba(94,234,212,0.55), rgba(94,234,212,0) 40deg, transparent 360deg)', mixBlendMode: 'screen' });
      this.count = el('div', '', L, { position: 'absolute', left: '0', right: '0', top: '400px', textAlign: 'center', fontSize: '210px', fontWeight: '900', fontVariantNumeric: 'tabular-nums', textShadow: '0 0 60px rgba(94,234,212,0.7)' });
      this.trash = el('div', '', L, { position: 'absolute', left: '900px', top: '920px', width: '120px', height: '140px', borderRadius: '10px 10px 24px 24px', background: 'linear-gradient(90deg,#cfd3da,#f2f4f7 40%,#c2c7cf)', boxShadow: '0 20px 60px rgba(0,0,0,0.6)' });
      this.t = new Title(L, tr('Temizlik', 'Clean up'), 'sweep', { y: 120, size: 150, glow: '#5eead4', hold: 99 });
    },
    draw(t) {
      this.bg.draw(t);
      const sweepAng = t * 200;                                   // degrees
      set(this.sweep, { transform: `rotate(${sweepAng}deg)`, opacity: t < 4.2 ? out(clamp(t / 0.4)) : 1 - clamp((t - 4.2) * 3) });
      this.tiles.forEach((tile, i) => {
        // A tile is "found" once the sweep has passed its angle in the current turn (or a full turn ago).
        const a = ((tile.ang * 180) / Math.PI + 360 + 90) % 360;
        const seen = sweepAng >= a;
        const vortex = clamp((t - 4.4 - rand(i + 3) * 0.6) / 0.9);
        let x = 0, y = 0, s = 1, o = 0.16;
        if (tile.junk && seen) o = 1;
        if (tile.junk && vortex > 0) {
          const e = inExpo(vortex), dx = 960 - ((1920 - COLS * CELL) / 2 + tile.c * CELL), dy = 990 - (180 + tile.r * CELL);
          const swirl = (1 - e) * 2.5;
          x = dx * e + Math.cos(swirl + i) * 60 * Math.sin(Math.PI * e); y = dy * e + Math.sin(swirl + i) * 60 * Math.sin(Math.PI * e); s = 1 - 0.85 * e; o = 1 - clamp((e - 0.85) / 0.15);
        }
        set(tile.e, { background: tile.junk && seen ? tile.color : 'rgba(255,255,255,0.9)', opacity: o * out(clamp(t * 3 - (tile.r + tile.c) * 0.02)),
          transform: `translate(${x}px, ${y}px) scale(${s}) rotate(${tile.junk && vortex > 0 ? vortex * 400 : 0}deg)`, boxShadow: tile.junk && seen ? `0 0 18px ${tile.color}` : 'none' });
      });
      this.count.textContent = `${fmt(18.4 * ease(prog(t, 0.3, 4.0)))} GB`;
      set(this.count, { opacity: clamp(t * 2) * (t > 4.2 && t < 5.4 ? 0.55 : 1), transform: `scale(${t > 5.3 ? 1 + 0.1 * Math.exp(-(t - 5.3) * 5) : 1})` });
      set(this.trash, { opacity: out(prog(t, 3.8, 4.3)), transform: `scale(${1 + 0.12 * Math.abs(Math.sin(Math.max(0, t - 4.6) * 10)) * (t > 4.6 && t < 5.6 ? 1 : 0)})` });
      this.t.draw(t - 5.6);
    },
  };
};

export const result = () => ({
  setup(L) {
    this.bg = backdrop(L, ['#0e7490', '#4c1d95', '#be185d'], '#04060a');
    this.win = image(asset('storage-trashed'), L, { left: '300px', top: '90px', width: '1320px', borderRadius: '22px', boxShadow: '0 40px 120px rgba(0,0,0,0.6)' });
  },
  draw(t) {
    this.bg.draw(t);
    set(this.win, { transform: `scale(${1.02 - 0.02 * ease(clamp(t / 3))})` });
  },
});

export function build(film) {
  film.shot(0, 6.2, vitals(), null)
    .shot(6.2, 10.4, scan(), { kind: 'whip', len: 0.7 })
    .shot(16.6, 5.4, result(), { kind: 'focus', len: 1.0 });
  film.cue(0.3, 'counter').cue(0.4, 'whoosh').cue(2.2, 'riser2').cue(4.2, 'release').cue(6.2, 'whip').cue(6.4, 'scan').cue(10.6, 'vacuum').cue(11.6, 'success');
}
