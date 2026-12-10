// 04 · Akıllı Ev — a dark room. The word lights up bulb by bulb; a tap on the lamp floods the room with light,
// and every colour picked in the notch becomes the colour of the room.
import { el, set, tr, prog, clamp, ease, out, lerp, cursor, spring } from '../kit.js';
import { Title } from '../titles.js';
import { light, particles } from '../fx.js';
import { desk, playPanels, at } from '../desk.js';

export const DURATION = 19;
const WARM = '#ffb347';
// Colour dots on the light's detail (render px) and the colours they stand for.
const DOTS = [[1132, '#ff3b30'], [1254, '#34c759'], [1314, '#0a84ff'], [1374, '#bf5af2']];

const hexToRgb = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
const mix = (a, b, p) => `rgb(${hexToRgb(a).map((v, i) => Math.round(lerp(v, hexToRgb(b)[i], p))).join(',')})`;

/** The dark room and the word, bulb by bulb. */
export const dark = () => ({
  setup(L) {
    this.d = desk(L, ['notch-home-off']);
    this.t = new Title(L, tr('Akıllı Ev', 'Smart Home'), 'bulbs', { y: 520, size: 190, color: '#fff3d6', glow: WARM, hold: 99 });
  },
  draw(t) {
    this.d.hideAll(); this.d.show('notch-home-off');
    set(this.d.root, { filter: 'brightness(0.18) saturate(0.4)' });
    this.t.draw(t - 0.3);
  },
});

/** Lights on, then colour after colour. */
export const lights = () => {
  const steps = [{ t: 0, name: 'notch-home-off' }, { t: 1.2, name: 'notch-home' }, { t: 3.6, name: 'notch-home-detail-color' }];
  const picks = DOTS.map(([, c], i) => ({ t: 5.4 + i * 1.6, c }));
  const keys = [[0, 1300, 880], [0.8, ...at(410, 160)], [1.15, ...at(410, 160)], [3.2, ...at(854, 114)], [3.55, ...at(854, 114)],
    ...DOTS.flatMap(([x], i) => [[5.0 + i * 1.6, ...at(x, 448)], [5.35 + i * 1.6, ...at(x, 448)]]), [12.6, 1500, 900]];
  return {
    picks,
    setup(L) {
      this.d = desk(L, ['notch-home-off', 'notch-home', 'notch-home-detail-color']);
      // The light fills the room behind the panel; the panel itself stays crisp in front of it.
      this.l = light(this.d.root, { x: 384, y: 160, spread: 70, angle: 10 });
      for (const p of Object.values(this.d.panels)) this.d.root.appendChild(p);
      this.sparks = particles(L, 70);
      this.c = cursor(L, keys, [1.05, 3.45, ...picks.map((p) => p.t - 0.1)]);
    },
    draw(t) {
      playPanels(this.d, steps, t);
      // The switch: a flicker, then the room comes up.
      const on = t < 1.05 ? 0 : t < 1.25 ? (Math.floor(t * 40) % 2 ? 0.6 : 0.1) : out(prog(t, 1.25, 2.0));
      let color = WARM;
      for (let i = 0; i < picks.length; i++) {
        if (t >= picks[i].t) color = mix(i ? picks[i - 1].c : WARM, picks[i].c, ease(prog(t, picks[i].t, picks[i].t + 0.5)));
      }
      const pickPulse = picks.reduce((m, p) => Math.max(m, t >= p.t ? Math.exp(-(t - p.t) * 4) : 0), 0);
      set(this.d.root, { filter: `brightness(${0.18 + 0.82 * on}) saturate(${0.4 + 0.6 * on})`, transform: `scale(${1 + 0.035 * ease(clamp((t - 1.2) / 3))})` });
      this.d.wash(color, 0.6 * on);
      this.l.draw(on * (0.85 + 0.25 * pickPulse), color);
      const last = picks.filter((p) => t >= p.t).pop();
      this.sparks.draw('burst', last ? prog(t, last.t, last.t + 1.2) : prog(t, 1.25, 2.4), t,
        { x: last ? at(DOTS[picks.indexOf(last)][0], 448)[0] : 384, y: last ? at(0, 448)[1] : 171, colors: [color, '#ffffff'], size: 3, spread: 0.45 });
      this.c.draw(t);
    },
  };
};

export function build(film) {
  const l = lights();
  film.shot(0, 4.6, dark(), null).shot(4.6, 14.4, l, { kind: 'light', len: 0.8 });
  film.cue(0.3, 'hum').cue(5.65, 'switch').cue(8.05, 'click');
  for (const p of l.picks) film.cue(4.6 + p.t - 0.1, 'tone');
}
