// The promo soundtrack, synthesized here with Web Audio: an original upbeat track (no samples, no third-party
// music, nothing to license) plus UI sounds at the moments listed in window.PROMO_EVENTS.
// window.renderSoundtrack(sampleRate, { music }) → AudioBuffer; window.soundtrackWav({ music }) → base64 WAV for
// render.mjs (music: false gives the UI sounds alone, to lay under another music track).

(() => {
  const BPM = 120, BEAT = 60 / BPM, BAR = BEAT * 4, STEP = BEAT / 4;
  const hz = (midi) => 440 * Math.pow(2, (midi - 69) / 12);
  // Am · F · C · G, one bar each: bright and lifting.
  const CHORDS = [[57, 60, 64, 67], [53, 57, 60, 64], [48, 52, 55, 60], [55, 59, 62, 66]];
  const ROOTS = [45, 41, 48, 43];
  // The hook: eighth notes per bar (null rests), sung by a soft square lead.
  const HOOK = [[76, null, 74, 76, null, 79, 76, null], [77, null, 76, 74, null, 72, 74, null],
    [76, null, 74, 72, null, 67, 72, null], [74, null, null, 71, 74, null, 79, null]];

  // Sections (seconds): the video's cuts are 6.6, 55, 66.4, 75.2, 88.4, 93.2.
  // Where each part plays: window.MUSIC_PLAN (the film series sets one per film) or the original 100 s promo's.
  const inside = (spans) => (t) => spans.some(([a, b]) => t >= a && t < b);
  const plan = () => window.MUSIC_PLAN || {
    groove: [[6.6, 66.4], [75.2, 88.4]], hook: [[21, 55], [59, 66.4], [75.2, 88.4]], hats: [[6.6, 66.4], [75.2, 93.2]],
    arp: [[0.8, 96]], fills: [21, 55, 75.2, 93.2],
  };
  let groove, hookOn, hatsOn, arpOn, FILLS;                                    // set per render from the plan

  window.renderSoundtrack = async (sampleRate = 48000, { music = true } = {}) => {
    const P = plan();
    groove = inside(P.groove); hookOn = inside(P.hook); hatsOn = inside(P.hats); arpOn = inside(P.arp); FILLS = P.fills;
    const duration = window.DURATION || 100;
    const ctx = new OfflineAudioContext(2, Math.ceil(duration * sampleRate), sampleRate);

    const noise = ctx.createBuffer(1, sampleRate * 2, sampleRate);
    { const d = noise.getChannelData(0); let seed = 7; for (let i = 0; i < d.length; i++) { seed = (seed * 16807) % 2147483647; d[i] = (seed / 2147483647) * 2 - 1; } }

    const master = ctx.createGain();
    const comp = ctx.createDynamicsCompressor();
    comp.threshold.value = -16; comp.ratio.value = 3; comp.attack.value = 0.01; comp.release.value = 0.25;
    master.connect(comp); comp.connect(ctx.destination);
    master.gain.setValueAtTime(0, 0);
    master.gain.linearRampToValueAtTime(0.9, 1.2);
    master.gain.setValueAtTime(0.9, duration - 3);
    master.gain.linearRampToValueAtTime(0, duration);

    // A generated room for pads, plucks and chimes.
    const reverb = ctx.createConvolver();
    { const len = sampleRate * 2.6, ir = ctx.createBuffer(2, len, sampleRate);
      for (let ch = 0; ch < 2; ch++) { const d = ir.getChannelData(ch); let seed = 11 + ch; for (let i = 0; i < len; i++) { seed = (seed * 48271) % 2147483647; d[i] = ((seed / 2147483647) * 2 - 1) * Math.pow(1 - i / len, 3); } }
      reverb.buffer = ir; }
    const wet = ctx.createGain(); wet.gain.value = 0.28; reverb.connect(wet); wet.connect(master);
    // Sidechain: pads and arpeggio duck under every kick, which gives the groove its pump.
    const pump = ctx.createGain(); pump.connect(master);
    const bus = (dry = 1, send = 0, dest = master) => { const g = ctx.createGain(); g.gain.value = dry; g.connect(dest); if (send) { const s = ctx.createGain(); s.gain.value = send; g.connect(s); s.connect(reverb); } return g; };
    const padBus = bus(1, 0.9, pump), pluckBus = bus(1, 0.6, pump), drumBus = bus(1, 0.08), sfxBus = bus(1, 0.35);

    const env = (g, t, a, peak, hold, r) => { g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(peak, t + a); g.gain.setValueAtTime(peak, t + a + hold); g.gain.exponentialRampToValueAtTime(0.0001, t + a + hold + r); };
    const osc = (type, f, t, stop, dest) => { const o = ctx.createOscillator(); o.type = type; o.frequency.setValueAtTime(f, t); o.connect(dest); o.start(t); o.stop(stop); return o; };
    const noiseAt = (t, stop, dest) => { const s = ctx.createBufferSource(); s.buffer = noise; s.loop = true; s.connect(dest); s.start(t, (t * 0.37) % 1.5); s.stop(stop); return s; };
    const filter = (type, f, q, dest) => { const b = ctx.createBiquadFilter(); b.type = type; b.frequency.value = f; b.Q.value = q; b.connect(dest); return b; };

    // ---- music ----
    const bars = Math.ceil(duration / BAR);
    for (let b = 0; music && b < bars; b++) {
      const t = b * BAR, chord = CHORDS[b % 4], root = ROOTS[b % 4];
      if (t > duration - 0.5) break;
      const last = t + BAR >= duration - 6;
      // Pad: detuned saws; the filter opens through the intro, the last chord rings out.
      const padLen = last ? duration - t : BAR;
      const lp = filter('lowpass', t < 6.6 ? 500 + 1400 * (t / 6.6) : t >= 66.4 && t < 75.2 ? 1100 : 2200, 0.7, padBus);
      for (const n of chord) for (const det of [-9, 9]) {
        const g = ctx.createGain(); g.connect(lp);
        const o = osc('sawtooth', hz(n), t, t + padLen + 1.2, g); o.detune.value = det;
        env(g, t, 0.15, 0.02, padLen - 0.3, 0.9);
      }
      for (let i = 0; i < 16; i++) {
        const st = t + i * STEP;
        if (st >= duration - 4.5) break;
        // Arpeggio in sixteenths, two octaves of the chord.
        if (arpOn(st)) {
          const n = chord[[0, 1, 2, 3, 2, 1, 3, 2][i % 8]] + (i % 4 === 3 ? 24 : 12);
          const g = ctx.createGain(); g.connect(filter('lowpass', st < 6.6 ? 1200 + 3000 * (st / 6.6) : 4200, 0.6, pluckBus));
          osc('triangle', hz(n), st, st + 0.3, g); osc('square', hz(n), st, st + 0.12, g);
          const level = (st >= 66.4 && st < 75.2 ? 0.035 : 0.045) * (i % 4 === 0 ? 1 : 0.7);
          env(g, st, 0.003, level, 0.0, 0.16);
        }
        const beat = i % 4 === 0, offbeat = i % 4 === 2;
        if (groove(st)) {
          // Four-on-the-floor kick with a click, and the pump.
          if (beat) {
            const g = ctx.createGain(); g.connect(drumBus);
            const o = osc('sine', 150, st, st + 0.45, g); o.frequency.exponentialRampToValueAtTime(44, st + 0.12);
            env(g, st, 0.001, 0.75, 0.03, 0.3);
            const c = ctx.createGain(); c.connect(drumBus); noiseAt(st, st + 0.02, filter('highpass', 2500, 0.7, c)); env(c, st, 0.001, 0.12, 0, 0.012);
            pump.gain.setValueAtTime(0.35, st); pump.gain.linearRampToValueAtTime(1, st + BEAT * 0.6);
          }
          // Clap on two and four: three quick bursts.
          if (beat && (i === 4 || i === 12)) for (const d of [0, 0.012, 0.026]) {
            const g = ctx.createGain(); noiseAt(st + d, st + d + 0.2, filter('bandpass', 1500, 0.9, g)); g.connect(drumBus);
            env(g, st + d, 0.001, 0.22, 0.0, d === 0.026 ? 0.16 : 0.03);
          }
          // Offbeat bass, root and octave.
          if (offbeat) {
            const g = ctx.createGain(); g.connect(filter('lowpass', 700, 1.2, master));
            const n = root - 12 + (i % 8 === 6 ? 12 : 0);
            osc('sawtooth', hz(n), st, st + 0.3, g); osc('sine', hz(n), st, st + 0.3, g);
            env(g, st, 0.004, 0.13, 0.08, 0.12);
          }
        }
        if (hatsOn(st)) {
          // Closed hats in sixteenths, an open hat on every offbeat.
          const h = ctx.createGain(); noiseAt(st, st + 0.06, filter('highpass', 8000, 0.7, h)); h.connect(drumBus);
          env(h, st, 0.001, offbeat ? 0 : (i % 2 ? 0.018 : 0.03), 0.0, 0.035);
          if (offbeat) { const o = ctx.createGain(); noiseAt(st, st + 0.3, filter('highpass', 6500, 0.7, o)); o.connect(drumBus); env(o, st, 0.002, 0.05, 0.03, 0.18); }
        }
        // Snare roll in the bar before a section starts: sixteenths that grow.
        for (const f of FILLS) if (st >= f - BAR && st < f - 0.01) {
          const k = (st - (f - BAR)) / BAR;
          const g = ctx.createGain(); noiseAt(st, st + 0.12, filter('bandpass', 1800 + 1500 * k, 0.8, g)); g.connect(drumBus);
          env(g, st, 0.001, 0.04 + 0.14 * k, 0.0, 0.08);
        }
      }
      // The hook, on a soft square lead with its own echo.
      if (hookOn(t)) HOOK[b % 4].forEach((n, i) => {
        if (n === null) return;
        const nt = t + i * BEAT / 2; if (nt >= duration - 5) return;
        const g = ctx.createGain(); g.connect(filter('lowpass', 2600, 0.8, pluckBus));
        const o1 = osc('square', hz(n), nt, nt + 0.5, g), o2 = osc('sawtooth', hz(n), nt, nt + 0.5, g); o2.detune.value = 8;
        env(g, nt, 0.01, 0.032, 0.12, 0.22);
        const echo = ctx.createGain(); echo.connect(pluckBus); const e = osc('triangle', hz(n + 12), nt + BEAT * 0.75, nt + BEAT * 0.75 + 0.4, echo);
        env(echo, nt + BEAT * 0.75, 0.01, 0.012, 0.05, 0.2);
      });
    }

    // ---- UI sounds ----
    const sfx = {
      click(t) {
        const g = ctx.createGain(); g.connect(sfxBus);
        osc('sine', 2300, t, t + 0.05, g); env(g, t, 0.001, 0.12, 0.0, 0.03);
        const n = ctx.createGain(); n.connect(sfxBus); noiseAt(t, t + 0.03, filter('highpass', 3000, 0.7, n)); env(n, t, 0.001, 0.08, 0, 0.015);
      },
      whoosh(t, up = true) {
        const g = ctx.createGain(); g.connect(sfxBus);
        const b = filter('bandpass', up ? 400 : 2600, 0.9, g);
        b.frequency.setValueAtTime(up ? 400 : 2600, t); b.frequency.exponentialRampToValueAtTime(up ? 2600 : 380, t + 0.45);
        noiseAt(t, t + 0.6, b);
        g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(0.22, t + 0.15); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.55);
      },
      drop(t) {
        const g = ctx.createGain(); g.connect(sfxBus);
        const o = osc('sine', 180, t, t + 0.35, g); o.frequency.exponentialRampToValueAtTime(70, t + 0.2);
        env(g, t, 0.003, 0.3, 0.02, 0.25); sfx.click(t);
      },
      ding(t) {
        for (const [f, d] of [[1318.5, 0], [1975.5, 0.11]]) { const g = ctx.createGain(); g.connect(sfxBus); osc('sine', f, t + d, t + d + 1.4, g); env(g, t + d, 0.004, 0.09, 0.02, 1.2); }
      },
      chime(t) {
        [84, 88, 91].forEach((n, i) => { const g = ctx.createGain(); g.connect(sfxBus); const at = t + i * 0.07; osc('sine', hz(n), at, at + 1, g); env(g, at, 0.003, 0.07, 0.0, 0.8); });
      },
      swish(t) {
        const g = ctx.createGain(); g.connect(sfxBus);
        const b = filter('bandpass', 1200, 1.2, g); b.frequency.setValueAtTime(1200, t); b.frequency.exponentialRampToValueAtTime(5200, t + 0.3);
        noiseAt(t, t + 0.4, b); env(g, t, 0.05, 0.12, 0.05, 0.2);
      },
      riser(t) {
        const len = 0.9, g = ctx.createGain(); g.connect(sfxBus);
        const b = filter('bandpass', 300, 1.4, g); b.frequency.setValueAtTime(300, t); b.frequency.exponentialRampToValueAtTime(6000, t + len);
        noiseAt(t, t + len + 0.05, b);
        g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.16, t + len - 0.05); g.gain.linearRampToValueAtTime(0, t + len);
      },
      impact(t) {
        const g = ctx.createGain(); g.connect(sfxBus);
        const o = osc('sine', 90, t, t + 1.2, g); o.frequency.exponentialRampToValueAtTime(38, t + 0.6);
        env(g, t, 0.004, 0.42, 0.05, 0.9);
        const n = ctx.createGain(); n.connect(sfxBus); noiseAt(t, t + 0.5, filter('lowpass', 1600, 0.6, n)); env(n, t, 0.002, 0.12, 0, 0.35);
      },
      trash(t) {
        const g = ctx.createGain(); g.connect(sfxBus); noiseAt(t, t + 0.2, filter('lowpass', 900, 0.8, g)); env(g, t, 0.002, 0.22, 0.02, 0.12);
        const th = ctx.createGain(); th.connect(sfxBus); const o = osc('sine', 110, t, t + 0.25, th); o.frequency.exponentialRampToValueAtTime(60, t + 0.15); env(th, t, 0.002, 0.25, 0, 0.18);
      },
    };
    // The film series names its cues by meaning; each maps onto one of the sounds above.
    const ALIAS = { riser2: 'riser', riser4: 'riser', success: 'chime', switch: 'click', tone: 'chime', water: 'whoosh', blurIn: 'whooshDown',
      relief: 'chime', breath: 'whoosh', ticks: 'click', pick: 'click', whip: 'whoosh', counter: 'click', release: 'whooshDown', scan: 'swish',
      vacuum: 'whooshDown', sleep: 'whooshDown', wake: 'chime', glitch: 'swish' };
    for (const e of window.PROMO_EVENTS || []) {
      const kind = ALIAS[e.kind] || e.kind;
      if (kind === 'whooshDown') sfx.whoosh(e.t, false); else sfx[kind]?.(e.t);
    }
    return ctx.startRendering();
  };

  window.soundtrackWav = async (options = {}) => {
    const buffer = await window.renderSoundtrack(48000, options);
    const ch = [buffer.getChannelData(0), buffer.getChannelData(1)], n = buffer.length;
    const bytes = new Uint8Array(44 + n * 4), view = new DataView(bytes.buffer);
    const str = (o, s) => { for (let i = 0; i < s.length; i++) bytes[o + i] = s.charCodeAt(i); };
    str(0, 'RIFF'); view.setUint32(4, 36 + n * 4, true); str(8, 'WAVEfmt '); view.setUint32(16, 16, true);
    view.setUint16(20, 1, true); view.setUint16(22, 2, true); view.setUint32(24, 48000, true); view.setUint32(28, 48000 * 4, true);
    view.setUint16(32, 4, true); view.setUint16(34, 16, true); str(36, 'data'); view.setUint32(40, n * 4, true);
    for (let i = 0, o = 44; i < n; i++) for (let c = 0; c < 2; c++, o += 2) view.setInt16(o, Math.max(-1, Math.min(1, ch[c][i])) * 32767, true);
    let s = ''; for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(s);
  };
})();
