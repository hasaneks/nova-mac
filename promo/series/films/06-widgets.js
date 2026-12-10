// 06 · Widget'lar — cards are picked up from the shelf and dropped anywhere on the desktop; the theme flips with a
// circle of light; then the look is yours: accent colours and the notch's size change live.
import { el, image, set, tr, prog, clamp, ease, out, lerp, asset, media, cursor, spring } from '../kit.js';
import { Title } from '../titles.js';
import { backdrop, particles } from '../fx.js';

export const DURATION = 24;
const S = 0.5;                                    // cards are cut from a 2880-wide render; drawn at half size
const CARDS = [
  // name, w, h (source px), target x, y on the stage
  ['clock', 1300, 490, 120, 120], ['weather', 624, 490, 1480, 90], ['prayer', 624, 490, 860, 160],
  ['system', 624, 490, 140, 480], ['water', 624, 490, 1500, 520], ['pomodoro', 622, 490, 560, 600], ['todo', 1300, 490, 900, 780],
];
const STEP = 1.25, FIRST = 0.9;

export const arrange = () => {
  const keys = [[0, 1500, 950]];
  const clicks = [];
  CARDS.forEach(([, w, h, x, y], i) => {
    const t0 = FIRST + i * STEP, home = shelf(i, w, h);
    keys.push([t0, home[0] + w * S * 0.15, home[1] + 30], [t0 + 0.12, home[0] + w * S * 0.15, home[1] + 30], [t0 + 0.95, x + w * S * 0.3, y + 40], [t0 + 1.1, x + w * S * 0.3, y + 40]);
    clicks.push(t0 + 0.05);
  });
  keys.push([FIRST + CARDS.length * STEP + 0.8, 1700, 980]);
  return {
    setup(L) {
      this.bg = el('div', '', L, { position: 'absolute', inset: '0', background: 'radial-gradient(1400px 900px at 70% 20%, #3b2a6b, transparent 60%), radial-gradient(1200px 800px at 10% 90%, #0f3b57, transparent 60%), linear-gradient(160deg, #0b1020, #141026)' });
      this.hills = el('div', '', L, { position: 'absolute', left: '-10%', right: '-10%', bottom: '-30%', height: '70%', borderRadius: '50%', background: 'linear-gradient(#1f2547, #0d1023)', opacity: 0.8 });
      this.tray = el('div', 'glass', L, { left: '160px', right: '160px', bottom: '28px', height: '150px', borderRadius: '36px' });
      this.cards = CARDS.map(([name, w, h]) => {
        const c = el('div', 'card', L, { width: `${w * S}px`, height: `${h * S}px`, borderRadius: '24px' });
        image(asset(`card-${name}`, 'png'), c, { position: 'static', width: '100%', height: '100%' });
        return c;
      });
      this.c = cursor(L, keys, clicks);
      this.t = new Title(L, tr('Widget’lar', 'Widgets'), 'sweep', { y: 430, size: 200, glow: '#c084fc', hold: 0.9 });
      this.dust = particles(L, 60);
    },
    draw(t) {
      this.t.draw(t - 0.05);
      set(this.tray, { opacity: out(clamp(t / 0.6)), transform: `translateY(${(1 - out(clamp(t / 0.6))) * 80}px)` });
      CARDS.forEach(([, w, h, x, y], i) => {
        const t0 = FIRST + i * STEP, [hx, hy] = shelf(i, w, h);
        const c = this.cards[i];
        const lift = clamp((t - t0) / 0.15), move = ease(clamp((t - t0 - 0.12) / 0.83)), drop = t - t0 - 0.95;
        const settle = drop > 0 ? spring(clamp(drop / 0.6), 2, 6) : 0;
        const tiny = 0.32;                                         // on the shelf the cards are small thumbnails
        const scale = t < t0 ? tiny : drop < 0 ? lerp(tiny, 1.06, out(lift)) * (move < 1 ? 1 : 1) : lerp(1.06, 1, settle);
        const px = lerp(hx, x, move), py = lerp(hy, y, move);
        set(c, { transform: `translate(${px}px, ${py}px) scale(${scale}) rotate(${drop < 0 && t > t0 ? Math.sin(move * Math.PI) * -4 : 0}deg)`,
          transformOrigin: '0 0', zIndex: t > t0 ? 5 + i : 1,
          boxShadow: drop < 0 && t > t0 ? '0 50px 90px rgba(0,0,0,0.6)' : '0 16px 40px rgba(0,0,0,0.35)', opacity: out(clamp(t / 0.6)) });
      });
      this.dust.draw('dust', 1, t, { colors: ['#c4b5fd', '#67e8f9'], size: 1.4 });
      this.c.draw(t);
    },
  };
};
function shelf(i, w, h) { return [200 + i * 225, 1080 - 28 - 130 + (490 - h) * S * 0.32]; }

/** Theme: dark, light and matte, each opened by a circle from the switch. */
export const theme = () => {
  const SW = (i) => [1556 + i * 96, 76];
  return {
    setup(L) {
      this.imgs = ['widgets-dark', 'widgets-light', 'widgets-matte'].map((n) => image(media(n), L, { left: '0px', top: '-60px', width: '1920px', height: '1200px' }));
      this.sw = el('div', 'glass', L, { left: '1500px', top: '40px', width: '300px', height: '72px', display: 'flex', alignItems: 'center', justifyContent: 'space-around', fontSize: '34px' });
      this.sw.innerHTML = '<span>☾</span><span>☀︎</span><span>◐</span>';
      this.knob = el('div', '', this.sw, { position: 'absolute', top: '8px', left: '8px', width: '84px', height: '56px', borderRadius: '30px', background: '#c084fc', zIndex: -1 });
      this.c = cursor(L, [[0, 1200, 700], [1.0, ...SW(1)], [1.3, ...SW(1)], [2.9, ...SW(2)], [3.2, ...SW(2)], [4.6, 1300, 760]], [1.2, 3.1]);
    },
    draw(t) {
      const [dark, light, matte] = this.imgs;
      set(dark, { opacity: 1, transform: `scale(${1.04 - 0.04 * ease(clamp(t / 4))})` });
      for (const [img, at, i] of [[light, 1.2, 1], [matte, 3.1, 2]]) {
        const [cx, cy] = SW(i), p = ease(prog(t, at, at + 0.8));
        set(img, { opacity: t >= at ? 1 : 0, clipPath: `circle(${p * 2400}px at ${cx}px ${cy + 60}px)`, transform: dark.style.transform });
      }
      const k = t < 1.2 ? 0 : t < 3.1 ? ease(prog(t, 1.2, 1.5)) : 1 + ease(prog(t, 3.1, 3.4));
      set(this.knob, { transform: `translateX(${k * 96}px)` });
      this.c.draw(t);
    },
  };
};

/** Make it yours: the accent changes the whole window, the notch grows with the slider. */
export const customize = () => {
  const SWATCH = (i) => [802 + i * 105, 970];
  const HUES = [0, 150, 220, 300];
  return {
    setup(L) {
      this.bg = backdrop(L, ['#7c3aed', '#db2777', '#0891b2'], '#06060a');
      this.notch = el('div', 'notch', L);
      this.win = image(asset('settings-notch-size'), L, { left: '400px', top: '250px', width: '1120px', borderRadius: '22px', boxShadow: '0 40px 120px rgba(0,0,0,0.6)' });
      this.sw = el('div', 'glass', L, { left: '750px', top: '930px', width: '420px', height: '80px', display: 'flex', alignItems: 'center', justifyContent: 'space-around' });
      ['#ff9f0a', '#30d158', '#0a84ff', '#bf5af2'].forEach((c) => el('i', '', this.sw, { width: '44px', height: '44px', borderRadius: '50%', background: c, display: 'block', boxShadow: `0 0 20px ${c}` }));
      this.c = cursor(L, [[0, 1400, 700], ...HUES.slice(1).flatMap((_, i) => [[0.9 + i * 1.1, ...SWATCH(i + 1)], [1.15 + i * 1.1, ...SWATCH(i + 1)]]), [4.6, 1300, 600]], HUES.slice(1).map((_, i) => 1.05 + i * 1.1));
      this.t = new Title(L, tr('Senin tarzın', 'Your style'), 'counter', { y: 110, size: 110, glow: '#c084fc', hold: 99 });
    },
    draw(t) {
      this.bg.draw(t);
      let hue = 0;
      for (let i = 1; i < HUES.length; i++) if (t >= 1.05 + (i - 1) * 1.1) hue = lerp(HUES[i - 1], HUES[i], ease(prog(t, 1.05 + (i - 1) * 1.1, 1.35 + (i - 1) * 1.1)));
      set(this.win, { filter: `hue-rotate(${hue}deg)`, transform: `translateY(${(1 - out(clamp(t / 0.6))) * 60}px)`, opacity: out(clamp(t / 0.5)) });
      const grow = 1 + 0.35 * Math.sin(t * 1.4) ** 2;
      set(this.notch, { transform: `scaleX(${grow})`, boxShadow: `0 0 60px rgba(192,132,252,${0.4 + 0.3 * grow})` });
      this.t.draw(t - 0.1);
      this.c.draw(t);
    },
  };
};

export function build(film) {
  film.shot(0, 11, arrange(), null)
    .shot(11, 5.6, theme(), { kind: 'whip', len: 0.7 })
    .shot(16.6, 7.4, customize(), { kind: 'notch', len: 0.9, color: 'rgba(192,132,252,0.9)' });
  CARDS.forEach((_, i) => film.cue(FIRST + i * STEP, 'pick').cue(FIRST + i * STEP + 0.95, 'drop'));
  film.cue(11, 'whip').cue(12.2, 'swish').cue(14.1, 'swish');
  [1.05, 2.15, 3.25].forEach((x) => film.cue(16.6 + x, 'tone'));
}
