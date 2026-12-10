// Nova film kit: time, motion curves, shots, cuts and the signature notch iris. Every frame is a pure function of
// time: a film's seek(t) sets every style, so a frame-by-frame recording is exactly reproducible.

export const W = 1920, H = 1080;
export const NOTCH = { x: 660, w: 600, h: 68, r: 34 };   // the camera notch on a 1920-wide desktop render

// ---------- curves ----------
export const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
export const prog = (t, a, b) => clamp((t - a) / (b - a));
export const lerp = (a, b, p) => a + (b - a) * p;
export const ease = (x) => (x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2);
export const out = (x) => 1 - Math.pow(1 - x, 3);
export const outExpo = (x) => (x >= 1 ? 1 : 1 - Math.pow(2, -10 * x));
export const inExpo = (x) => (x <= 0 ? 0 : Math.pow(2, 10 * x - 10));
export const expo = (x) => (x <= 0 ? 0 : x >= 1 ? 1 : x < 0.5 ? Math.pow(2, 20 * x - 10) / 2 : (2 - Math.pow(2, -20 * x + 10)) / 2);
export const back = (x, c = 1.4) => 1 + (c + 1) * Math.pow(x - 1, 3) + c * Math.pow(x - 1, 2);
/** Damped spring from 0 to 1: overshoots and settles, like a real object. */
export const spring = (x, freq = 2.2, damp = 6) => (x <= 0 ? 0 : 1 - Math.exp(-damp * x) * Math.cos(freq * 2 * Math.PI * x));
/** Deterministic pseudo-random in [0, 1) for an integer seed. */
export const rand = (seed) => { const s = Math.sin(seed * 127.1 + 311.7) * 43758.5453; return s - Math.floor(s); };

// ---------- DOM ----------
export function el(tag, className, parent, style = {}) {
  const e = document.createElement(tag);
  if (className) e.className = className;
  Object.assign(e.style, style);
  if (parent) parent.appendChild(e);
  return e;
}
export function image(src, parent, style = {}) {
  const i = el('img', '', parent, { position: 'absolute', ...style });
  i.src = src; i.decoding = 'sync';
  return i;
}
export const set = (e, style) => { for (const k in style) e.style[k] = style[k]; };

// ---------- films ----------
/**
 * A film is a list of shots on one stage. Each shot gets its own full-stage layer; cuts between consecutive shots
 * blend the two layers with a transition. Shots draw with their local time (seconds since the shot started).
 */
export class Film {
  constructor(stage, { duration }) {
    this.stage = stage; this.duration = duration;
    this.shots = []; this.overlays = [];
    this.events = [];            // sound cues: { t, kind }
    this.images = [];
  }
  /** shot = { at, len, offset?, setup(layer, film), draw(local, layer, t) }; cut = transition into this shot.
   *  offset starts the shot's own clock later (the main film reuses moments of the episode shots). */
  shot(at, len, shot, cut = { kind: 'notch', len: 0.9 }) {
    const layer = el('div', 'layer', this.stage);
    Object.assign(shot, { at, len, cut, layer });
    shot.setup?.(layer, this);
    this.shots.push(shot);
    return this;
  }
  overlay(draw) { this.overlays.push(draw); return this; }
  cue(t, kind) { this.events.push({ t, kind }); return this; }

  seek(t) {
    const shots = this.shots;
    for (let i = 0; i < shots.length; i++) {
      const s = shots[i], next = shots[i + 1];
      const inLen = s.cut?.len ?? 0, outLen = next?.cut?.len ?? 0;
      const start = s.at - inLen / 2, end = s.at + s.len + outLen / 2;
      const visible = t >= start && t < end;
      const L = s.layer;
      L.style.visibility = visible ? 'visible' : 'hidden';
      if (!visible) continue;
      reset(L);
      s.draw(t - s.at + (s.offset || 0), L, t);
      if (i > 0 && t < s.at + inLen / 2) transition(s.cut.kind, prog(t, s.at - inLen / 2, s.at + inLen / 2), shots[i - 1].layer, L, s.cut);
    }
    for (const o of this.overlays) o(t);
  }
}

function reset(L) { L.style.opacity = 1; L.style.transform = ''; L.style.filter = ''; L.style.clipPath = ''; L.style.zIndex = ''; }

// ---------- transitions ----------
let rim;
/** Sets both layers' styles for a cut at progress p (0 → 1). */
export function transition(kind, p, from, to, opts = {}) {
  rim ??= el('div', 'iris-rim', from.parentNode);
  rim.style.opacity = 0;
  to.style.zIndex = 2; from.style.zIndex = 1;
  const e = expo(p);
  switch (kind) {
    case 'notch': {
      // Signature: the new shot opens out of the camera notch, a capsule that grows to the whole screen.
      const x0 = lerp(NOTCH.x, 0, e), x1 = lerp(NOTCH.x + NOTCH.w, W, e), y1 = lerp(NOTCH.h, H, e), r = lerp(NOTCH.r, 0, e * e);
      to.style.clipPath = `inset(0 ${W - x1}px ${H - y1}px ${x0}px round 0 0 ${r}px ${r}px)`;
      from.style.transform = `scale(${1 - 0.08 * e})`; from.style.filter = `brightness(${1 - 0.6 * e})`;
      set(rim, { opacity: Math.sin(Math.PI * p), left: `${x0}px`, width: `${x1 - x0}px`, top: '0px', height: `${y1}px`,
        borderRadius: `0 0 ${r}px ${r}px`, boxShadow: `0 0 80px 10px ${opts.color || 'rgba(167,139,250,0.8)'}` });
      break;
    }
    case 'notchClose': {
      // The old shot folds back into the notch; the new one is behind it.
      const q = 1 - e;
      const x0 = lerp(NOTCH.x, 0, q), x1 = lerp(NOTCH.x + NOTCH.w, W, q), y1 = lerp(NOTCH.h, H, q), r = lerp(NOTCH.r, 0, q * q);
      from.style.zIndex = 2; to.style.zIndex = 1;
      from.style.clipPath = `inset(0 ${W - x1}px ${H - y1}px ${x0}px round 0 0 ${r}px ${r}px)`;
      from.style.opacity = 1 - clamp((p - 0.85) / 0.15);
      to.style.transform = `scale(${1.08 - 0.08 * e})`;
      set(rim, { opacity: Math.sin(Math.PI * p), left: `${x0}px`, width: `${x1 - x0}px`, top: '0px', height: `${y1}px`,
        borderRadius: `0 0 ${r}px ${r}px`, boxShadow: `0 0 80px 10px ${opts.color || 'rgba(167,139,250,0.8)'}` });
      break;
    }
    case 'liquid': {
      // A wave of colour wipes up from the bottom (water).
      const level = H * (1 - e);
      to.style.clipPath = `polygon(${Array.from({ length: 25 }, (_, i) => `${(i / 24) * W}px ${level + Math.sin(i * 0.9 + p * 12) * 40 * Math.sin(Math.PI * p)}px`).join(',')}, ${W}px ${H}px, 0 ${H}px)`;
      break;
    }
    case 'focus':
      from.style.filter = `blur(${30 * e}px)`; from.style.transform = `scale(${1 + 0.06 * e})`; from.style.opacity = 1 - e;
      to.style.filter = `blur(${30 * (1 - e)}px)`; to.style.transform = `scale(${0.95 + 0.05 * e})`; to.style.opacity = e;
      break;
    case 'whip': {
      const blur = 70 * Math.sin(Math.PI * p);
      from.style.transform = `translateX(${-W * e}px)`; to.style.transform = `translateX(${W * (1 - e)}px)`;
      from.style.filter = to.style.filter = `blur(${blur * 0.35}px)`;
      break;
    }
    case 'light': {
      // Over-exposure: the old shot burns to white, the new one comes out of it.
      const b = Math.sin(Math.PI * p);
      from.style.filter = `brightness(${1 + 4 * b})`; to.style.filter = `brightness(${1 + 4 * b})`;
      to.style.opacity = e;
      break;
    }
    case 'zoom':
      from.style.transform = `scale(${1 + 2.5 * inExpo(p)})`; from.style.opacity = 1 - clamp((p - 0.5) * 2);
      to.style.transform = `scale(${0.6 + 0.4 * outExpo(p)})`; to.style.opacity = clamp(p * 2);
      break;
    default: to.style.opacity = e;
  }
}

// ---------- cursor ----------
/** A macOS pointer that follows [t, x, y] keys (null hides) and clicks at the given times. */
export function cursor(stage, keys, clicks = []) {
  const svg = el('div', 'cursor', stage);
  svg.innerHTML = '<svg width="44" height="44" viewBox="0 0 40 40"><path d="M8 4 L8 30 L14.5 24 L19 34 L23.5 32 L19 22.5 L28 22.5 Z" fill="#111" stroke="#fff" stroke-width="2.2" stroke-linejoin="round"/></svg>';
  const ring = el('div', 'click-ring', stage);
  const at = (t) => {
    let a = null, b = null;
    for (const k of keys) { if (k[0] <= t) a = k; else { b = k; break; } }
    if (!a || a[1] == null) return null;
    if (!b || b[1] == null) return [a[1], a[2]];
    const p = ease(prog(t, a[0], b[0]));
    return [lerp(a[1], b[1], p), lerp(a[2], b[2], p)];
  };
  return {
    at,
    draw(t) {
      const c = at(t);
      svg.style.opacity = c ? 1 : 0; ring.style.opacity = 0;
      if (!c) return;
      const press = clicks.some((k) => t >= k && t < k + 0.12) ? 0.82 : 1;
      svg.style.transform = `translate(${c[0] - 9}px, ${c[1] - 5}px) scale(${press})`;
      const k = clicks.find((x) => t >= x && t < x + 0.5);
      if (k !== undefined) {
        const p = prog(t, k, k + 0.5), q = at(k);
        set(ring, { opacity: 1 - p, transform: `translate(${q[0]}px, ${q[1]}px) scale(${0.3 + 1.2 * out(p)})` });
      }
    },
  };
}

// ---------- assets ----------
export const params = new URLSearchParams(location.search);
export const lang = params.get('lang') === 'en' ? 'en' : 'tr';
export const media = (name) => `../../docs/media/${lang}/${name}.jpg`;
export const asset = (name, ext = 'jpg') => `assets/${lang}/${name}.${ext}`;
export const mark = (name) => `../../Resources/Assets.xcassets/${name}Mark.imageset/${name}Mark.svg`;
export const appIcon = '../../Resources/Assets.xcassets/AppIcon.appiconset/icon_512x512.png';
export const tr = (trText, enText) => (lang === 'tr' ? trText : enText);
