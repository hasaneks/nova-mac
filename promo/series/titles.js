// Title words, each with a motion that says what the word means. No sentences, no subtitles: one word, said well.
import { el, set, clamp, prog, lerp, out, outExpo, back, spring, rand, ease } from './kit.js';

const GLYPHS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#%&*+=<>/\\{}[]';

/**
 * new Title(layer, 'Yapay Zekâ', 'decode', { size, y, color, glow, beats })
 * draw(local): local < 0 is before the title; `hold` seconds after it lands it leaves (style-specific exit).
 */
export class Title {
  constructor(layer, text, style, o = {}) {
    this.style = style;
    this.o = { size: 168, y: 470, color: '#fff', glow: '#a78bfa', hold: 1.6, ...o };
    this.box = el('div', `title title-${style}`, layer, { top: `${this.o.y}px`, fontSize: `${this.o.size}px`, color: this.o.color,
      '--glow': this.o.glow });
    this.letters = [...text].map((ch) => { const s = el('span', '', this.box); s.textContent = ch; s.dataset.ch = ch; return s; });
    this.n = this.letters.length;
  }

  draw(t) {
    const { box, letters, n, o } = this;
    box.style.opacity = t < -0.05 ? 0 : 1;
    if (t < -0.05) return;
    const exit = prog(t, o.hold, o.hold + 0.5);
    letters.forEach((s, i) => { s.style.transform = ''; s.style.filter = ''; s.style.opacity = 1; s.textContent = s.dataset.ch; s.style.textShadow = ''; });
    const stagger = (i, step = 0.045) => t - i * step;
    switch (this.style) {
      case 'emerge':      // out of the camera notch: letters fly down from the notch and settle
        letters.forEach((s, i) => {
          const p = spring(clamp(stagger(i, 0.05) / 1.1), 1.6, 5);
          const r = s.getBoundingClientRect();
          const dx = 960 - (s.offsetLeft + s.offsetWidth / 2 + box.offsetLeft), dy = 34 - (o.y + o.size * 0.6);
          s.style.transform = `translate(${dx * (1 - p)}px, ${dy * (1 - p)}px) scale(${0.15 + 0.85 * p})`;
          s.style.opacity = clamp(stagger(i, 0.05) * 6);
        });
        break;
      case 'decode':      // scrambles like code until each letter resolves
        letters.forEach((s, i) => {
          const settle = 0.25 + i * 0.07;
          if (s.dataset.ch !== ' ' && t < settle) s.textContent = GLYPHS[Math.floor(rand(i * 31 + Math.floor(t * 24)) * GLYPHS.length)];
          s.style.opacity = clamp(t * 5 - i * 0.2);
          s.style.color = t < settle ? o.glow : '';
          s.style.textShadow = `0 0 ${t < settle ? 30 : 18}px ${o.glow}`;
        });
        break;
      case 'bulbs':       // each letter is a bulb: dark, a flicker, then on with a warm halo
        letters.forEach((s, i) => {
          const at = 0.15 + i * 0.11, k = t - at;
          const flick = k < 0 ? 0.08 : k < 0.18 ? (Math.floor(k * 40) % 2 ? 1 : 0.15) : 1;
          s.style.opacity = 0.15 + 0.85 * flick;
          s.style.color = flick > 0.5 ? o.color : '#3a3a40';
          s.style.textShadow = flick > 0.5 ? `0 0 24px ${o.glow}, 0 0 70px ${o.glow}` : 'none';
        });
        break;
      case 'water': {     // outlined letters fill up with water, the waterline rocking
        const level = clamp(out(prog(t, 0.1, 1.6)));
        box.style.setProperty('--level', `${(1 - level) * 100}%`);
        box.style.setProperty('--wave', `${Math.sin(t * 5) * 6}%`);
        break;
      }
      case 'focus':       // blurred, too close, then the eyes find it
        letters.forEach((s, i) => {
          const p = ease(prog(t, 0.0, 1.4));
          s.style.filter = `blur(${(1 - p) * 26}px)`;
          s.style.transform = `scale(${1.25 - 0.25 * p}) translateX(${(i - n / 2) * (1 - p) * 18}px)`;
          s.style.opacity = 0.3 + 0.7 * p;
        });
        break;
      case 'bounce': {    // letters jump on the beat
        const beats = o.beats || [];
        letters.forEach((s, i) => {
          const enter = back(prog(stagger(i, 0.04), 0, 0.5));
          let hop = 0;
          for (const b of beats) { const k = t - b - i * 0.025; if (k >= 0 && k < 0.35) hop = Math.max(hop, Math.sin(Math.PI * k / 0.35)); }
          s.style.transform = `translateY(${(1 - enter) * 120 - hop * 46}px) scale(${1 + hop * 0.06}, ${1 - hop * 0.06})`;
          s.style.opacity = clamp(enter * 2);
        });
        break;
      }
      case 'counter':     // each letter rolls like an odometer and locks in
        letters.forEach((s, i) => {
          const lock = 0.35 + i * 0.09;
          if (s.dataset.ch !== ' ' && t < lock) s.textContent = GLYPHS[Math.floor((t * 30 + i * 7)) % 36];
          s.style.transform = `translateY(${t < lock ? (((t * 30) % 1) - 0.5) * 40 : 0}px)`;
          s.style.opacity = clamp(t * 6);
          s.style.filter = t < lock ? 'blur(2px)' : '';
        });
        break;
      case 'stamp':       // slammed down, the frame shakes
        letters.forEach((s) => {
          const p = prog(t, 0, 0.32);
          s.style.transform = `scale(${lerp(3.2, 1, outExpo(p))})`;
          s.style.opacity = clamp(p * 3);
        });
        box.style.transform = `translateX(-50%) translate(${t > 0.3 && t < 0.6 ? Math.sin(t * 90) * 8 * (0.6 - t) * 3 : 0}px, 0)`;
        break;
      case 'breathe': {   // the word inhales and exhales
        const b = 0.5 - 0.5 * Math.cos(t * 1.6);
        box.style.letterSpacing = `${-4 + 22 * b}px`;
        box.style.opacity = clamp(t * 2);
        letters.forEach((s) => { s.style.textShadow = `0 0 ${20 + 40 * b}px ${o.glow}`; });
        break;
      }
      case 'sweep':       // a clean wipe in; the exit sweeps it away like dust
      default:
        letters.forEach((s, i) => {
          const p = outExpo(prog(stagger(i, 0.035), 0, 0.6));
          s.style.transform = `translateY(${(1 - p) * 70}px)`;
          s.style.opacity = p;
        });
    }
    // Exits: the sweep style blows the letters away; the others lift and dissolve.
    if (exit > 0) letters.forEach((s, i) => {
      const e = clamp(exit * 1.4 - i * 0.04);
      if (this.style === 'sweep') { s.style.transform += ` translate(${e * 600}px, ${-e * 120 * rand(i)}px) rotate(${e * 40 * (rand(i + 3) - 0.5)}deg)`; }
      else s.style.transform += ` translateY(${-e * 40}px)`;
      s.style.opacity = Number(s.style.opacity || 1) * (1 - e);
      s.style.filter = `${s.style.filter || ''} blur(${e * 12}px)`;
    });
  }
}
