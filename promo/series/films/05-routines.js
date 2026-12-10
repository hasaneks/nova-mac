// 05 · Rutinler — each routine is felt, not described: water fills the screen, tired eyes blur the screen until
// the rest makes it sharp again, the frame breathes, the pomodoro ring runs its lap.
import { el, image, set, tr, prog, clamp, ease, out, lerp, asset, media } from '../kit.js';
import { Title } from '../titles.js';
import { backdrop, water, particles } from '../fx.js';
import { desk } from '../desk.js';

export const DURATION = 26;
const full = (L, name) => image(asset(name), L, { left: '0px', top: '-84px', width: '1920px', height: '1248px', transformOrigin: '50% 40%' });

export const intro = () => ({
  setup(L) { this.bg = backdrop(L, ['#b91c1c', '#0e7490', '#6d28d9'], '#060509'); this.t = new Title(L, tr('Rutinler', 'Routines'), 'stamp', { y: 450, size: 210, glow: '#f87171', hold: 99 }); },
  draw(t) { this.bg.draw(t); this.t.draw(t - 0.15); },
});

/** Su: the water break, and water rising until it covers the frame. */
export const drink = () => ({
  setup(L) {
    this.img = full(L, 'routine-water');
    this.w = water(L);
    this.t = new Title(L, tr('Su', 'Water'), 'water', { y: 430, size: 260, hold: 99 });
  },
  draw(t) {
    set(this.img, { transform: `scale(${1.05 - 0.05 * ease(clamp(t / 4))})` });
    this.w.draw(lerp(0, 1.08, ease(prog(t, 0.6, 4.8))), t);
    this.t.draw(t - 0.8);
  },
});

/** Göz: a busy screen blurs as the eyes tire; the rest screen comes in, and everything turns sharp and calm. */
export const eyes = () => ({
  setup(L) {
    this.d = desk(L, ['notch-overview']);
    this.rest = full(L, 'routine-eye');
    this.tint = el('div', '', L, { position: 'absolute', inset: '0', background: 'radial-gradient(circle at 50% 40%, transparent 30%, rgba(120,20,20,0.5))' });
    this.t = new Title(L, tr('Göz', 'Eyes'), 'focus', { y: 760, size: 200, glow: '#5eead4', hold: 99 });
  },
  draw(t) {
    this.d.hideAll(); this.d.show('notch-overview');
    const strain = ease(prog(t, 0.2, 2.2));
    const rest = ease(prog(t, 2.2, 2.9));
    const sharp = ease(prog(t, 3.0, 4.6));
    set(this.d.root, { filter: `blur(${strain * 16}px) brightness(${1 - 0.25 * strain})`, transform: `scale(${1 + 0.06 * strain})`, opacity: 1 - rest });
    set(this.rest, { opacity: rest, filter: `blur(${(1 - sharp) * 18}px) saturate(${0.7 + 0.3 * sharp})`, transform: `scale(${1.04 - 0.04 * sharp})` });
    set(this.tint, { opacity: strain * (1 - rest) });
    this.t.draw(t - 2.6);
  },
});

/** Nefes: the frame breathes, inhale teal, exhale violet. */
export const breathe = () => ({
  setup(L) {
    this.img = full(L, 'routine-breathing');
    this.glow = el('div', '', L, { position: 'absolute', inset: '0', mixBlendMode: 'soft-light' });
    this.t = new Title(L, tr('Nefes', 'Breathe'), 'breathe', { y: 800, size: 170, glow: '#5eead4', hold: 99 });
  },
  draw(t) {
    const b = 0.5 - 0.5 * Math.cos(t * 1.6);
    set(this.img, { transform: `scale(${1 + 0.07 * b})` });
    set(this.glow, { background: `radial-gradient(circle at 50% 38%, ${b > 0.5 ? 'rgba(45,212,191,0.9)' : 'rgba(167,139,250,0.9)'}, transparent ${40 + 30 * b}%)`, opacity: 0.4 + 0.5 * b });
    this.t.draw(t - 0.3);
  },
});

/** Pomodoro: the ring runs a whole lap in seconds, ticking, and lands with a burst. */
export const focus = () => ({
  setup(L) {
    this.img = full(L, 'routine-pomodoro');
    const svg = el('div', '', L, { position: 'absolute', left: '760px', top: '131px', width: '400px', height: '400px' });
    svg.innerHTML = '<svg viewBox="0 0 400 400" width="400" height="400"><circle cx="200" cy="200" r="186" fill="none" stroke="rgba(255,255,255,0.12)" stroke-width="12"/><circle class="arc" cx="200" cy="200" r="186" fill="none" stroke="#ff6b4a" stroke-width="12" stroke-linecap="round" transform="rotate(-90 200 200)" stroke-dasharray="1169" stroke-dashoffset="1169"/></svg>';
    this.arc = svg.querySelector('.arc'); this.ringBox = svg;
    this.burst = particles(L, 120);
    this.t = new Title(L, 'Pomodoro', 'stamp', { y: 780, size: 160, glow: '#fb923c', hold: 99 });
  },
  draw(t) {
    const lap = ease(prog(t, 0.4, 3.6));
    this.arc.setAttribute('stroke-dashoffset', String(1169 * (1 - lap)));
    set(this.ringBox, { filter: `drop-shadow(0 0 ${20 + 30 * lap}px #ff6b4a)` });
    set(this.img, { transform: `scale(${1 + 0.02 * Math.sin(t * 8) * (t < 3.6 ? 0.2 : 0)})` });
    this.burst.draw('burst', prog(t, 3.6, 5.2), t, { x: 960, y: 331, colors: ['#ff6b4a', '#fde68a', '#4ade80', '#ffffff'], size: 4.5, spread: 0.9 });
    this.t.draw(t - 0.9);
  },
});

export function build(film) {
  film.shot(0, 2.6, intro(), null)
    .shot(2.6, 5.6, drink(), { kind: 'notch', len: 0.9, color: 'rgba(56,189,248,0.9)' })
    .shot(8.2, 5.8, eyes(), { kind: 'liquid', len: 1.0 })
    .shot(14.0, 5.6, breathe(), { kind: 'focus', len: 1.0 })
    .shot(19.6, 6.4, focus(), { kind: 'notch', len: 0.9, color: 'rgba(255,107,74,0.9)' });
  film.cue(0.15, 'impact').cue(3.2, 'water').cue(10.4, 'blurIn').cue(11.2, 'relief').cue(14.3, 'breath').cue(17.2, 'breath').cue(20.0, 'ticks').cue(23.2, 'success').cue(20.5, 'impact');
}
