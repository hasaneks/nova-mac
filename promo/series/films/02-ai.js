// 02 · Yapay Zekâ — Claude, Codex, Cursor and Antigravity orbit the word, each with its live state, then pour
// into the notch, which opens on the agent waiting for you.
import { el, set, tr, prog, clamp, ease, out, lerp, cursor, spring, inExpo } from '../kit.js';
import { Title } from '../titles.js';
import { backdrop, particles } from '../fx.js';
import { desk, at } from '../desk.js';

export const DURATION = 18;
// icon: a brand's full app icon; logo: its mark, set on `tile`. Both live in assets/brand/ (kept out of git).
const AGENTS = [
  { name: 'Claude', state: 'working', color: '#f97316', icon: 'assets/brand/claude.png' },
  { name: 'Codex', state: 'waiting', color: '#fbbf24', icon: 'assets/brand/codex.png' },
  { name: 'Cursor', state: 'done', color: '#34d399', logo: 'assets/brand/cursor-mark.png', tile: '#f4f4f1' },
  { name: 'Antigravity', state: 'working', color: '#60a5fa', logo: 'assets/brand/antigravity.png', tile: '#ffffff' },
];

/** The orbit: four marks on a tilted ring around the word, nearer ones larger and brighter. */
export const orbit = ({ withTitle = true } = {}) => ({
  setup(L) {
    this.bg = backdrop(L, ['#7c2d12', '#4c1d95', '#0e7490'], '#05060b');
    this.notch = el('div', 'notch', L);
    this.title = withTitle ? new Title(L, tr('Yapay Zekâ', 'AI Agents'), 'decode', { y: 470, size: 170, glow: '#fb923c', hold: 99 }) : null;
    this.marks = AGENTS.map((a) => {
      const box = el('div', '', L, { position: 'absolute', left: '0', top: '0', width: '150px', height: '150px', borderRadius: '44px',
        background: a.icon ? 'transparent' : a.tile, border: a.icon ? 'none' : '1px solid rgba(255,255,255,0.16)', display: 'grid', placeItems: 'center', boxShadow: '0 20px 60px rgba(0,0,0,0.5)' });
      const img = a.icon
        ? el('img', '', box, { width: '150px', height: '150px', borderRadius: '36px', objectFit: 'cover' })
        : el('img', '', box, { width: '92px', height: '92px', objectFit: 'contain' });
      img.src = a.icon || a.logo;
      const ring = el('div', '', box, { position: 'absolute', inset: '-10px', borderRadius: '54px', border: `4px solid ${a.color}` });
      return { a, box, ring, img };
    });
    this.p = particles(L, 120);
  },
  /** drain: 0…1 of the marks spiralling up into the notch. */
  draw(t, L, _, drain = 0) {
    this.bg.draw(t);
    this.title?.draw(t - 0.6);
    const cx = 960, cy = 540, rx = 640, ry = 210;
    const spin = t * 0.55;
    const items = this.marks.map((m, i) => {
      const ang = spin + (i / AGENTS.length) * Math.PI * 2;
      const z = Math.sin(ang);                                        // -1 back … 1 front
      return { m, i, ang, z };
    }).sort((a, b) => a.z - b.z);
    items.forEach(({ m, i, ang, z }, order) => {
      const enter = spring(clamp((t - 0.2 - i * 0.15) / 1.2), 1.2, 5);
      const d = clamp(drain * 1.4 - i * 0.12);
      const e = inExpo(d);
      const x = lerp(cx + Math.cos(ang) * rx * enter, 960, e), y = lerp(cy + z * ry * enter, 34, e);
      const s = lerp(0.7 + 0.35 * (z + 1) / 2, 0.15, e);
      set(m.box, { transform: `translate(${x - 75}px, ${y - 75}px) scale(${s})`, zIndex: z > 0 ? 10 + order : 1 + order,
        opacity: clamp(enter * 2) * (1 - clamp((d - 0.85) / 0.15)), filter: `brightness(${0.65 + 0.35 * (z + 1) / 2})` });
      // Live state: working spins a gap around the ring, waiting pulses, done glows steady.
      const { state, color } = m.a;
      if (state === 'working') set(m.ring, { borderColor: `${color} ${color} transparent ${color}`, transform: `rotate(${t * 360}deg)`, boxShadow: `0 0 30px ${color}` });
      else if (state === 'waiting') set(m.ring, { transform: `scale(${1 + 0.08 * Math.abs(Math.sin(t * 4))})`, opacity: 0.5 + 0.5 * Math.abs(Math.sin(t * 4)), boxShadow: `0 0 40px ${color}` });
      else set(m.ring, { boxShadow: `0 0 26px ${color}` });
    });
    set(this.notch, { boxShadow: `0 0 ${60 + 160 * drain}px ${20 * drain}px rgba(251,146,60,${0.3 + 0.6 * drain})` });
    if (this.title && drain > 0) set(this.title.box, { opacity: 1 - clamp(drain * 2), filter: `blur(${drain * 20}px)` });
    this.p.draw('dust', 1, t, { colors: ['#fdba74', '#c4b5fd', '#67e8f9'], size: 1.6 });
  },
});

/** The marks pour into the notch. */
export const pour = () => {
  const o = orbit({ withTitle: true });
  return { ...o, setup(L) { o.setup.call(this, L); }, draw(t, L) { o.draw.call(this, t + 6, L, null, clamp(t / 2.2)); } };
};

/** The notch opens on the agent waiting for approval; the cursor approves and it goes green. */
export const approve = () => ({
  setup(L) {
    this.d = desk(L, ['notch-ai-approval']);
    this.c = cursor(L, [[0, 1450, 900], [2.4, ...at(930, 301)], [2.9, ...at(930, 301)], [5.5, 1500, 920]], [2.7]);
    this.pulse = el('div', '', L, { position: 'absolute', borderRadius: '24px', border: '4px solid #fbbf24', pointerEvents: 'none' });
    this.ok = el('div', '', L, { position: 'absolute', left: '0', top: '0', width: '120px', height: '120px', borderRadius: '50%', background: '#22c55e',
      display: 'grid', placeItems: 'center', fontSize: '74px', fontWeight: '900', boxShadow: '0 0 80px #22c55e' });
    this.ok.textContent = '✓';
    this.burst = particles(L, 90);
  },
  draw(t) {
    this.d.hideAll();
    this.d.grow('notch-ai-approval', prog(t, 0.1, 1.0));
    this.d.wash('#f59e0b', 0.85 * clamp(t));
    set(this.d.root, { transform: `scale(${1 + 0.05 * ease(clamp(t / 3))})` });
    // The waiting row breathes amber until approved.
    const [x, y] = at(300, 280);
    set(this.pulse, { left: `${x - 30}px`, top: `${y - 40}px`, width: '930px', height: '96px',
      opacity: t < 2.7 && t > 1 ? 0.5 + 0.5 * Math.abs(Math.sin(t * 5)) : 0 });
    const p = spring(clamp((t - 2.75) / 0.8), 1.5, 6);
    const [ox, oy] = at(930, 301);
    set(this.ok, { opacity: t > 2.75 ? clamp((4.6 - t) * 2) : 0, transform: `translate(${ox - 60}px, ${oy - 60}px) scale(${p})` });
    this.burst.draw('burst', prog(t, 2.75, 4.2), t, { x: ox, y: oy, colors: ['#4ade80', '#bbf7d0', '#fde68a'], size: 4, spread: 0.6 });
    this.c.draw(t);
  },
});

export function build(film) {
  film.shot(0, 7, orbit(), null)
    .shot(7, 2.6, pour(), { kind: 'cut', len: 0 })
    .shot(9.6, 8.4, approve(), { kind: 'notch', len: 1.0, color: 'rgba(251,146,60,0.9)' });
  film.cue(0.6, 'glitch').cue(7.2, 'riser2').cue(9.6, 'impact').cue(10.1, 'whoosh').cue(12.3, 'click').cue(12.4, 'success');
}
