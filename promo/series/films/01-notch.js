// 01 · Çentik — light pours into the camera notch, the word falls out of it, and the panel opens like liquid.
import { el, set, tr, prog, clamp, ease, out, outExpo, lerp, cursor } from '../kit.js';
import { Title } from '../titles.js';
import { desk, playPanels, tab } from '../desk.js';

export const DURATION = 18;
export const WASH = {
  'notch-overview': '#8b5cf6', 'notch-music': '#ec4899', 'notch-ai': '#f97316', 'notch-prayer': '#14b8a6', 'notch-routines': '#ef4444',
};

/** The camera moves in on the notch: slowly at first, then it fills the frame. */
export const inhale = () => ({
  setup(L) {
    this.d = desk(L, []);
    this.halo = el('div', '', L, { position: 'absolute', left: '660px', top: '-40px', width: '600px', height: '160px', borderRadius: '50%',
      background: 'radial-gradient(closest-side, rgba(196,181,253,0.7), transparent)', filter: 'blur(12px)', mixBlendMode: 'screen', transformOrigin: '300px 40px' });
  },
  draw(t) {
    const z = ease(clamp(t / 4.2));
    const zoom = 1 + 1.7 * z;
    set(this.d.root, { transform: `scale(${zoom})`, filter: `brightness(${0.55 + 0.3 * z})` });
    set(this.halo, { opacity: 0.25 + 0.55 * z * (0.85 + 0.15 * Math.sin(t * 4)), transform: `scale(${zoom * (0.8 + 0.2 * z)})` });
  },
});

/** The word falls out of the notch. */
export const word = (text = tr('Çentik', 'Notch')) => ({
  setup(L) {
    this.d = desk(L, []);
    this.glow = el('div', '', L, { position: 'absolute', left: '360px', top: '260px', width: '1200px', height: '520px', borderRadius: '50%', background: 'radial-gradient(closest-side, rgba(167,139,250,0.75), rgba(236,72,153,0.35) 55%, transparent)', filter: 'blur(30px)' });
    this.t = new Title(L, text, 'emerge', { y: 430, size: 230, glow: '#a78bfa', hold: 3.2 });
    this.halo = el('div', '', L, { position: 'absolute', left: '460px', top: '-160px', width: '1000px', height: '360px', borderRadius: '50%',
      background: 'radial-gradient(closest-side, rgba(196,181,253,0.9), transparent)', mixBlendMode: 'screen' });
  },
  draw(t) {
    // Pulls back from the close-up on the notch while the word falls out of it.
    const back = outExpo(clamp(t / 1.4));
    set(this.d.root, { transform: `scale(${2.7 - 1.7 * back})`, filter: `brightness(${0.85 - 0.45 * back}) saturate(0.75)` });
    set(this.halo, { opacity: 1 - clamp(t / 1.2) });
    set(this.glow, { opacity: out(clamp((t - 0.4) / 1.0)) * (0.8 + 0.2 * Math.sin(t * 3)), transform: `scale(${0.8 + 0.2 * out(clamp((t - 0.4) / 1.0))})` });
    this.t.draw(t - 0.15);
  },
});

/** The panel springs out of the notch and the cursor walks the modules; each module tints the room. */
export const tour = () => {
  const steps = [
    { t: 0.4, name: 'notch-overview', mode: 'grow' },
    { t: 2.4, name: 'notch-music' }, { t: 4.0, name: 'notch-ai' }, { t: 5.6, name: 'notch-prayer' }, { t: 7.2, name: 'notch-routines' },
  ];
  const keys = [[0, 1300, 880], [0.35, 960, 30], [1.8, 960, 30],
    [2.2, ...tab('notch-overview', 1)], [2.45, ...tab('notch-overview', 1)], [3.8, ...tab('notch-music', 2)], [4.05, ...tab('notch-music', 2)],
    [5.4, ...tab('notch-ai', 4)], [5.65, ...tab('notch-ai', 4)], [7.0, ...tab('notch-prayer', 5)], [7.25, ...tab('notch-prayer', 5)], [9.6, 1400, 900]];
  return {
    steps,
    setup(L) { this.d = desk(L, Object.keys(WASH)); this.c = cursor(L, keys, [2.3, 3.9, 5.5, 7.1]); },
    draw(t) {
      const name = playPanels(this.d, steps, t);
      // Each tab click punches the camera in a touch, on the beat.
      const punch = steps.slice(1).reduce((m, s) => Math.max(m, Math.exp(-Math.max(0, t - s.t) * 7) * (t >= s.t ? 1 : 0)), 0);
      const dolly = 1 + 0.04 * ease(clamp((t - 0.4) / 2)) + 0.015 * punch;
      set(this.d.root, { transform: `scale(${dolly})`, filter: '' });
      if (name) this.d.wash(WASH[name], 0.85 * clamp((t - 0.4) * 2));
      this.c.draw(t);
    },
  };
};

export function build(film) {
  film.shot(0, 4.2, inhale(), null)
    .shot(4.2, 4.0, word(), { kind: 'cut', len: 0 })
    .shot(8.2, 9.8, tour(), { kind: 'notch', len: 1.0 });
  film.cue(0, 'riser4').cue(4.2, 'impact').cue(8.6, 'whoosh');
  for (const t of [10.5, 12.1, 13.7, 15.3]) film.cue(t, 'click');
}
