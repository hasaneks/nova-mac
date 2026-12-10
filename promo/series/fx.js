// Effects that make a feature felt: coloured backdrops, volumetric light, water, sound, particles.
import { el, set, W, H, clamp, lerp, rand } from './kit.js';

/** Slow-moving colour field behind a shot: three blurred blobs in the film's palette. */
export function backdrop(layer, colors = ['#7c3aed', '#ec4899', '#f59e0b'], base = '#07080d') {
  const box = el('div', 'backdrop', layer, { background: base });
  const blobs = colors.map((c, i) => el('i', '', box, { background: c, width: `${900 - i * 120}px`, height: `${900 - i * 120}px` }));
  return {
    box,
    draw(t, energy = 1) {
      blobs.forEach((b, i) => {
        const x = [200, 1300, 700][i] + Math.sin(t * (0.21 + i * 0.07) + i) * 260;
        const y = [-200, 500, 300][i] + Math.cos(t * (0.17 + i * 0.05) + i * 2) * 200;
        set(b, { transform: `translate(${x - 450}px, ${y - 450}px) scale(${1 + 0.08 * Math.sin(t * 0.8 + i)})`, opacity: 0.45 * energy });
      });
    },
    tint(colorsNow) { colorsNow.forEach((c, i) => { if (blobs[i]) blobs[i].style.background = c; }); },
  };
}

/** A pool of light from a source: cone, bloom and a soft wash over the room in `color`. */
export function light(layer, { x = 960, y = 0, angle = 0, spread = 46 } = {}) {
  const dark = el('div', '', layer, { position: 'absolute', inset: '0', pointerEvents: 'none' });
  const wash = el('div', 'light-wash', layer);
  const cone = el('div', 'light-cone', layer, { left: `${x}px`, top: `${y}px` });
  const bloom = el('div', 'light-bloom', layer, { left: `${x}px`, top: `${y}px` });
  return {
    draw(intensity, color, flicker = 0) {
      const i = clamp(intensity) * (1 - flicker);
      set(wash, { opacity: i * 0.55, background: `radial-gradient(1500px 1000px at ${x}px ${y + 260}px, ${color}, transparent 70%)` });
      set(dark, { opacity: i * 0.4, background: `radial-gradient(1300px 900px at ${x}px ${y + 200}px, transparent 30%, rgba(0,0,0,0.6) 80%)` });
      set(cone, { opacity: i * 0.5, background: `conic-gradient(from ${180 - spread / 2 + angle}deg at 50% 0%, transparent 0deg, ${color} ${spread * 0.35}deg, ${color} ${spread * 0.65}deg, transparent ${spread}deg)` });
      set(bloom, { opacity: i * 0.6, background: `radial-gradient(closest-side, #fff, ${color} 30%, transparent 100%)`, transform: `scale(${0.7 + 0.3 * i})` });
    },
  };
}

/** Water that rises over the whole frame: layered waves, a gradient body, bubbles and caustic glints. */
export function water(layer) {
  const c = el('canvas', 'fx-canvas', layer); c.width = W; c.height = H;
  const g = c.getContext('2d');
  return {
    draw(level, t, tint = [56, 189, 248]) {
      g.clearRect(0, 0, W, H);
      if (level <= 0) return;
      const surface = H * (1 - level);
      const [r, gg, b] = tint;
      for (let layerIdx = 2; layerIdx >= 0; layerIdx--) {
        const amp = 18 + layerIdx * 10, k = 0.006 - layerIdx * 0.0012, sp = 1.4 + layerIdx * 0.5;
        g.beginPath(); g.moveTo(0, H);
        for (let x = 0; x <= W; x += 16) g.lineTo(x, surface + layerIdx * 26 + Math.sin(x * k + t * sp + layerIdx) * amp + Math.sin(x * k * 2.3 - t * 1.1) * amp * 0.4);
        g.lineTo(W, H); g.closePath();
        const grad = g.createLinearGradient(0, surface, 0, H);
        grad.addColorStop(0, `rgba(${r},${gg},${b},${0.55 - layerIdx * 0.12})`);
        grad.addColorStop(1, `rgba(${r * 0.2},${gg * 0.35},${b * 0.6},${0.92 - layerIdx * 0.2})`);
        g.fillStyle = grad; g.fill();
      }
      // Caustic glints and rising bubbles.
      g.globalCompositeOperation = 'lighter';
      for (let i = 0; i < 70; i++) {
        const bx = rand(i) * W, speed = 90 + rand(i + 9) * 160;
        const by = H - ((t * speed + rand(i + 4) * H) % (H - surface + 40));
        if (by < surface + 10) continue;
        const rr = 3 + rand(i + 2) * 9;
        g.beginPath(); g.arc(bx + Math.sin(t * 2 + i) * 8, by, rr, 0, Math.PI * 2);
        g.strokeStyle = 'rgba(255,255,255,0.35)'; g.lineWidth = 2; g.stroke();
      }
      for (let i = 0; i < 40; i++) {
        const gx = (rand(i + 50) * W + t * 40 * (rand(i) - 0.5)) % W, gy = surface + 60 + rand(i + 70) * (H - surface);
        g.fillStyle = `rgba(255,255,255,${0.05 + 0.08 * Math.sin(t * 3 + i)})`;
        g.beginPath(); g.ellipse(gx, gy, 60 + rand(i) * 80, 6, Math.sin(i) * 0.4, 0, Math.PI * 2); g.fill();
      }
      g.globalCompositeOperation = 'source-over';
    },
  };
}

/**
 * Sound: a radial waveform around a point, spectrum bars along the bottom and rings that ripple out on each beat.
 * `bands` is an array of 0…1 loudness per frequency band for this frame (from the soundtrack analysis).
 */
export function sound(layer) {
  const c = el('canvas', 'fx-canvas', layer); c.width = W; c.height = H;
  const g = c.getContext('2d');
  return {
    draw(bands, t, { cx = 960, cy = 520, radius = 210, beatAge = 9, colors = ['#f472b6', '#a78bfa', '#38bdf8'], bars = true, barCount = 10, barMax = 150, barAlpha = 0.5, ring = 0.6 } = {}) {
      g.clearRect(0, 0, W, H);
      const n = bands.length;
      // Rings on the beat.
      for (let k = 0; k < 2; k++) {
        const age = beatAge + k * 0.22;
        if (age > 1.2) continue;
        g.beginPath(); g.arc(cx, cy, radius + age * 420, 0, Math.PI * 2);
        g.strokeStyle = `rgba(244,114,182,${0.35 * ring * (1 - age / 1.2)})`; g.lineWidth = 3 * (1 - age / 1.2); g.stroke();
      }
      // A calm radial waveform.
      g.beginPath();
      for (let i = 0; i <= 120; i++) {
        const a = (i / 120) * Math.PI * 2, v = bands[Math.floor((i % 60) / 60 * n)] || 0;
        const r = radius + 14 + v * 60 * ring + Math.sin(a * 5 + t * 2) * 4;
        const x = cx + Math.cos(a - Math.PI / 2) * r, y = cy + Math.sin(a - Math.PI / 2) * r;
        i ? g.lineTo(x, y) : g.moveTo(x, y);
      }
      const grad = g.createLinearGradient(cx - radius, cy - radius, cx + radius, cy + radius);
      colors.forEach((col, i) => grad.addColorStop(i / (colors.length - 1), col));
      g.globalAlpha = 0.8; g.strokeStyle = grad; g.lineWidth = 3; g.shadowColor = colors[0]; g.shadowBlur = 18; g.stroke(); g.shadowBlur = 0; g.globalAlpha = 1;
      if (!bars) return;
      // A few soft equalizer bars, mirrored from the centre.
      const step = Math.max(1, Math.floor(n / barCount)), bw = 26, gap = 22;
      for (let k = 0; k < barCount; k++) {
        const v = bands[k * step] || 0, h = 12 + v * barMax;
        for (const side of [1, -1]) {
          const x = W / 2 + side * (gap / 2 + k * (bw + gap)) - (side < 0 ? bw : 0);
          const bg = g.createLinearGradient(0, H - 40, 0, H - 40 - h);
          bg.addColorStop(0, colors[2]); bg.addColorStop(1, colors[0]);
          g.globalAlpha = barAlpha * (1 - k / barCount * 0.6); g.fillStyle = bg;
          g.beginPath(); g.roundRect(x, H - 40 - h, bw, h, 13); g.fill();
        }
      }
      g.globalAlpha = 1;
    },
  };
}

/** Deterministic particles: modes 'attract' (sucked into a point), 'burst', 'stars', 'dust'. */
export function particles(layer, count = 160) {
  const c = el('canvas', 'fx-canvas', layer); c.width = W; c.height = H;
  const g = c.getContext('2d');
  return {
    draw(mode, p, t, { x = 960, y = 34, colors = ['#fff'], size = 3, spread = 1 } = {}) {
      g.clearRect(0, 0, W, H);
      g.globalCompositeOperation = 'lighter';
      for (let i = 0; i < count; i++) {
        let px, py, a = 1, s = size * (0.5 + rand(i + 5));
        const sx = rand(i) * W, sy = rand(i + 1) * H;
        if (mode === 'attract') {
          const k = clamp(p * 1.3 - rand(i + 2) * 0.3); const e = k * k * k;
          px = lerp(sx, x, e) + Math.sin(t * 2 + i) * 20 * (1 - e); py = lerp(sy, y, e); a = (1 - e) * 0.9 + 0.1;
        } else if (mode === 'burst') {
          const ang = rand(i + 3) * Math.PI * 2, d = (200 + rand(i + 4) * 900) * spread * (1 - Math.pow(1 - p, 3));
          px = x + Math.cos(ang) * d; py = y + Math.sin(ang) * d + 400 * p * p; a = 1 - p;
        } else if (mode === 'stars') {
          px = sx; py = sy * 0.7; a = (0.3 + 0.7 * Math.abs(Math.sin(t * (0.5 + rand(i + 6)) + i))) * p;
        } else {
          px = (sx + t * 20 * (rand(i + 7) - 0.5)) % W; py = (sy - t * 30 * rand(i + 8) + H) % H; a = 0.4 * p;
        }
        g.fillStyle = colors[i % colors.length]; g.globalAlpha = clamp(a);
        if (mode === 'attract') {
          // A streak pointing at the target: light being pulled in.
          const dx = x - px, dy = y - py, d = Math.hypot(dx, dy) || 1, len = Math.min(140, 30 + 120 * p) * (0.4 + rand(i + 9));
          const grad = g.createLinearGradient(px - (dx / d) * len, py - (dy / d) * len, px, py);
          grad.addColorStop(0, 'rgba(255,255,255,0)'); grad.addColorStop(1, colors[i % colors.length]);
          g.strokeStyle = grad; g.lineWidth = s; g.lineCap = 'round';
          g.beginPath(); g.moveTo(px - (dx / d) * len, py - (dy / d) * len); g.lineTo(px, py); g.stroke();
        } else { g.beginPath(); g.arc(px, py, s, 0, Math.PI * 2); g.fill(); }
      }
      g.globalAlpha = 1; g.globalCompositeOperation = 'source-over';
    },
  };
}

/** Film finish over everything: still grain and a vignette. */
export function finish(stage) {
  const v = el('div', 'vignette', stage);
  const grain = el('div', 'grain', stage);
  const c = document.createElement('canvas'); c.width = c.height = 256;
  const g = c.getContext('2d'), img = g.createImageData(256, 256);
  for (let i = 0; i < img.data.length; i += 4) { const x = rand(i) * 255; img.data[i] = img.data[i + 1] = img.data[i + 2] = x; img.data[i + 3] = 255; }
  g.putImageData(img, 0, 0);
  grain.style.backgroundImage = `url(${c.toDataURL()})`;
  return { v, grain };
}
