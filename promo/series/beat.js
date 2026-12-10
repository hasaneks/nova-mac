// The beat grid and per-frame loudness the films move to. Until a music track is analysed (window.BANDS from
// render.mjs), a 120 BPM grid and a synthetic spectrum stand in.
export const BPM = 120, BEAT = 60 / BPM, BAR = BEAT * 4;
export const beatsBetween = (a, b, step = BEAT) => { const out = []; for (let t = Math.ceil(a / step) * step; t < b; t += step) out.push(t); return out; };
/** Seconds since the last beat at t. */
export const beatAge = (t) => t - Math.floor(t / BEAT) * BEAT;
/** 32 bands of 0…1 for time t. */
export function bands(t, n = 32) {
  if (window.BANDS) { const f = window.BANDS[Math.min(window.BANDS.length - 1, Math.round(t * 30))]; if (f) return f; }
  const kick = Math.exp(-beatAge(t) * 9), hat = Math.exp(-((t + BEAT / 2) % (BEAT / 2)) * 22);
  return Array.from({ length: n }, (_, i) => {
    const x = i / n;
    const body = (1 - x) * 0.55 * kick + 0.25 * Math.abs(Math.sin(t * (2 + i * 0.37) + i)) * (1 - x * 0.6);
    return Math.min(1, body + x * x * 0.6 * hat + 0.08);
  });
}
