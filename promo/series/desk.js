// The Mac desktop with the real notch renders: panels grow out of the notch and cross-fade between modules.
import { el, image, set, media, asset, lang, clamp, prog, lerp, ease, back, spring } from './kit.js';

const K = 1920 / 1800;                      // notch renders are 1800×940, drawn 1920 wide from the top
const G = () => window.GEOMETRY[lang];

/** Where a tab icon sits in a render's tab bar (stage px): i-th of n icons. */
export function tab(name, i, n = 8) {
  const [x0, y0, x1] = G()[name].bar;
  return [(x0 + 28 + (i * (x1 - x0 - 56)) / (n - 1)) * K, (y0 - 50) * K];
}
export const at = (x, y) => [x * K, y * K];

/**
 * desk(layer, ['notch-overview', …]) → { root, base, show(name, amount, grow) }.
 * show(): the panel at `amount` (0…1) of the way out of the notch; several can be shown for a cross-fade.
 */
export function desk(layer, names, { compact = 'notch-compact' } = {}) {
  const root = el('div', 'desk', layer, { position: 'absolute', inset: '0', background: 'linear-gradient(#a7a49f, #c6b6a4 60%, #c9b8a5)', transformOrigin: '960px 0' });
  const base = image(media(compact), root, { left: '0px', top: '0px', width: '1920px', height: '1003px' });
  const wash = el('div', '', root, { position: 'absolute', inset: '0', pointerEvents: 'none' });
  const panels = {};
  for (const name of names) {
    const [x0, , x1, y1] = G()[name].panel;
    panels[name] = image(G()[name].asset ? asset(name) : media(name), root, { left: '0px', top: '0px', width: '1920px', height: '1003px', opacity: 0,
      clipPath: `inset(0 ${1920 - x1 * K}px ${1003 - y1 * K}px ${x0 * K}px round 0 0 46px 46px)`, transformOrigin: '960px 0' });
  }
  return {
    root, base, panels,
    hideAll() { for (const p of Object.values(panels)) set(p, { opacity: 0, transform: '' }); },
    /** grow: p is 0…1 of the spring out of the notch (1 = fully open). */
    grow(name, p) {
      const s = spring(p, 1.4, 5.5);
      set(panels[name], { opacity: clamp(p * 5), transform: `scale(${lerp(0.36, 1, s)}, ${lerp(0.18, 1, s)})` });
    },
    shrink(name, p) {
      const e = ease(p);
      set(panels[name], { opacity: 1 - clamp((e - 0.6) / 0.4), transform: `scale(${lerp(1, 0.36, e)}, ${lerp(1, 0.1, e)})` });
    },
    show(name, o = 1) { set(panels[name], { opacity: o, transform: '' }); },
    /** A soft pool of colour behind the panel, in the module's colour. */
    wash(color, amount) {
      set(wash, { opacity: amount, background: `radial-gradient(1500px 900px at 960px 260px, ${color}, transparent 70%)` });
    },
  };
}

/**
 * Plays a sequence of panel states on a desk at local time t:
 * steps = [{ t, name, mode: 'grow' | 'shrink' | undefined (cross-fade) }]
 */
export function playPanels(d, steps, t) {
  d.hideAll();
  let i = -1;
  for (let k = 0; k < steps.length; k++) if (steps[k].t <= t) i = k;
  if (i < 0) return null;
  const cur = steps[i], prev = steps[i - 1];
  if (cur.mode === 'grow') d.grow(cur.name, prog(t, cur.t, cur.t + 0.9));
  else if (cur.mode === 'shrink') { if (prev?.name) d.shrink(prev.name, prog(t, cur.t, cur.t + 0.45)); }
  else {
    const p = ease(prog(t, cur.t, cur.t + 0.28));
    if (prev?.name) d.show(prev.name, 1 - p);
    d.show(cur.name, p);
  }
  return cur.mode === 'shrink' ? null : cur.name;
}
