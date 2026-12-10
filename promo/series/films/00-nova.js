// 00 · Nova — the main film: the strongest moment of every episode, cut together with the signature notch iris.
import { el, image, set, tr, prog, clamp, out, spring, appIcon } from '../kit.js';
import { Title } from '../titles.js';
import { backdrop, particles } from '../fx.js';
import * as notch from './01-notch.js';
import * as ai from './02-ai.js';
import * as music from './03-music.js';
import * as home from './04-home.js';
import * as routines from './05-routines.js';
import * as widgets from './06-widgets.js';
import * as system from './07-system.js';
import * as prayer from './08-prayer.js';

export const DURATION = 62;
const withOffset = (shot, offset) => Object.assign(shot, { offset });

/** Nova, free and open source. */
const outro = () => ({
  setup(L) {
    this.bg = backdrop(L, ['#7c3aed', '#db2777', '#f59e0b'], '#05050a');
    this.icon = image(appIcon, L, { left: '850px', top: '170px', width: '220px', height: '220px', filter: 'drop-shadow(0 30px 70px rgba(167,139,250,0.6))' });
    this.t = new Title(L, 'Nova', 'emerge', { y: 420, size: 230, glow: '#a78bfa', hold: 99 });
    this.sub = el('div', '', L, { position: 'absolute', left: '0', right: '0', top: '700px', textAlign: 'center', fontSize: '56px', fontWeight: '800', letterSpacing: '-1px',
      background: 'linear-gradient(100deg, #fde68a, #f472b6, #a78bfa)', WebkitBackgroundClip: 'text', backgroundClip: 'text', color: 'transparent' });
    this.sub.textContent = tr('Ücretsiz · Açık kaynak', 'Free · Open source');
    this.url = el('div', '', L, { position: 'absolute', left: '0', right: '0', top: '810px', textAlign: 'center', fontSize: '30px', fontWeight: '600', color: 'rgba(255,255,255,0.7)' });
    this.url.textContent = 'github.com/hasaneks/nova-mac';
    this.p = particles(L, 160);
  },
  draw(t) {
    this.bg.draw(t);
    set(this.icon, { transform: `scale(${spring(clamp(t / 1.2), 1.4, 5)})` });
    this.t.draw(t - 0.4);
    for (const [e, at] of [[this.sub, 1.6], [this.url, 2.2]]) { const p = out(prog(t, at, at + 0.7)); set(e, { opacity: p, transform: `translateY(${(1 - p) * 30}px)` }); }
    this.p.draw('burst', prog(t, 0.2, 2.6), t, { x: 960, y: 280, colors: ['#fde68a', '#f472b6', '#a78bfa', '#67e8f9'], size: 3, spread: 1.2 });
  },
});

export function build(film) {
  const n = (c = 'rgba(167,139,250,0.9)') => ({ kind: 'notch', len: 0.9, color: c });
  film.shot(0, 3.6, withOffset(notch.inhale(), 0.4), null)
    .shot(3.6, 3.4, notch.word('Nova'), { kind: 'cut', len: 0 })
    .shot(7.0, 5.6, withOffset(notch.tour(), 0.2), n())
    .shot(12.6, 5.0, withOffset(ai.orbit(), 0.5), { kind: 'whip', len: 0.7 })
    .shot(17.6, 2.2, ai.pour(), { kind: 'cut', len: 0 })
    .shot(19.8, 4.8, music.pulse(), n('rgba(244,114,182,0.9)'))
    .shot(24.6, 7.0, withOffset(home.lights(), 0.5), { kind: 'light', len: 0.8 })
    .shot(31.6, 4.0, withOffset(routines.drink(), 0.4), n('rgba(56,189,248,0.9)'))
    .shot(35.6, 4.0, withOffset(routines.eyes(), 0.6), { kind: 'liquid', len: 1.0 })
    .shot(39.6, 6.0, withOffset(widgets.arrange(), 2.5), { kind: 'focus', len: 0.9 })
    .shot(45.6, 5.0, withOffset(system.scan(), 0.5), { kind: 'whip', len: 0.7 })
    .shot(50.6, 5.0, withOffset(prayer.day(), 2.0), { kind: 'focus', len: 0.9 })
    .shot(55.6, 6.4, outro(), { kind: 'notchClose', len: 1.1 });
  for (const t of [0, 3.6, 7.0, 12.6, 19.8, 24.6, 31.6, 35.6, 39.6, 45.6, 50.6, 55.6]) film.cue(t, t ? 'impact' : 'riser4');
}
