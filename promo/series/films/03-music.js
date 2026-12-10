// 03 · Müzik — the cover beats with the track, sound rings ripple out, the spectrum rises; then the same sound
// flows out of the notch around the real music panel.
import { el, set, tr, prog, clamp, ease, out, lerp, media, cursor } from '../kit.js';
import { Title } from '../titles.js';
import { backdrop, sound } from '../fx.js';
import { desk, at, tab } from '../desk.js';
import { bands, beatAge, beatsBetween, BEAT } from '../beat.js';

export const DURATION = 16;
/** The song shown playing (the gallery renders the music panel with it: --gallery-track "Sevmemiş Gibi|Allame"). */
export const TRACK = { title: 'Sevmemiş Gibi', artist: 'Allame' };

/** The cover (cut from the real music panel) in the middle of the sound. */
export const pulse = ({ offset = 0 } = {}) => ({
  setup(L) {
    this.bg = backdrop(L, ['#be185d', '#6d28d9', '#0e7490'], '#07040b');
    this.s = sound(L);
    this.cover = el('div', '', L, { position: 'absolute', left: '810px', top: '330px', width: '300px', height: '300px', borderRadius: '42px', overflow: 'hidden',
      boxShadow: '0 40px 120px rgba(236,72,153,0.55)', backgroundImage: `url(${media('notch-music')})`, backgroundSize: '2504px 1308px', backgroundPosition: '-401px -169px' });
    this.title = new Title(L, tr('Müzik', 'Music'), 'bounce', { y: 110, size: 170, glow: '#f472b6', hold: 99, beats: beatsBetween(0, 30) });
    // Now playing: the song under the cover, with its progress.
    this.now = el('div', '', L, { position: 'absolute', left: '0', right: '0', top: '720px', textAlign: 'center' });
    el('div', '', this.now, { fontSize: '58px', fontWeight: '800', letterSpacing: '0.01em' }).textContent = TRACK.title;
    el('div', '', this.now, { fontSize: '32px', fontWeight: '500', color: 'rgba(255,255,255,0.7)', marginTop: '8px' }).textContent = TRACK.artist;
    const bar = el('div', '', this.now, { width: '520px', height: '6px', borderRadius: '3px', background: 'rgba(255,255,255,0.2)', margin: '26px auto 0', overflow: 'hidden' });
    this.fill = el('div', '', bar, { height: '100%', background: 'linear-gradient(90deg,#f472b6,#a78bfa)' });
  },
  draw(t, L, abs) {
    const time = t + offset;
    const age = beatAge(time);
    const kick = Math.exp(-age * 8);
    this.bg.draw(time, 0.8 + 0.4 * kick);
    this.s.draw(bands(time), time, { cx: 960, cy: 480, radius: 190, beatAge: age, colors: ['#f472b6', '#a78bfa', '#38bdf8'], bars: false });
    set(this.now, { opacity: out(clamp((t - 0.6) / 0.6)), transform: `translateY(${(1 - out(clamp((t - 0.6) / 0.6))) * 30}px)` });
    set(this.fill, { width: `${38 + t * 1.5}%` });
    const enter = out(clamp(t / 0.8));
    set(this.cover, { transform: `scale(${(0.6 + 0.4 * enter) * (1 + 0.06 * kick)}) rotate(${Math.sin(time * 1.3) * 2}deg)`, opacity: enter });
    this.title.draw(t - 0.2);
  },
});

/** The real music panel, with sound flowing out of the notch. */
export const panel = () => ({
  setup(L) {
    this.d = desk(L, ['notch-music']);
    this.s = sound(L);
    this.c = cursor(L, [[0, 1400, 900], [3.2, ...at(1139, 300)], [3.5, ...at(1139, 300)], [6.5, 1500, 950]], [3.4]);
  },
  draw(t) {
    this.d.hideAll();
    this.d.grow('notch-music', prog(t, 0.1, 1.0));
    this.d.wash('#ec4899', 0.9 * clamp(t));
    const age = beatAge(t);
    set(this.d.root, { transform: `scale(${1 + 0.04 * ease(clamp(t / 3)) + 0.008 * Math.exp(-age * 8)})` });
    this.s.draw(bands(t), t, { cx: 960, cy: 0, radius: 120, beatAge: age, colors: ['#f472b6', '#c084fc', '#fb7185'], barCount: 8, barMax: 110, barAlpha: 0.45, ring: 0.5 });
    this.c.draw(t);
  },
});

export function build(film) {
  film.shot(0, 8, pulse(), null)
    .shot(8, 8, panel(), { kind: 'notch', len: 1.0, color: 'rgba(244,114,182,0.9)' });
  for (const t of beatsBetween(0.2, 8, BEAT * 2)) film.cue(t, 'beat');
  film.cue(8, 'whoosh').cue(11.4, 'click');
}
