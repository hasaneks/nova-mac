// Nova promo: every frame is a pure function of time. `window.seek(t)` draws the frame at t seconds;
// `window.ready` resolves once every image is decoded; `window.DURATION` is the length; `window.PROMO_EVENTS`
// lists the moments the soundtrack (audio.js) marks with UI sounds. ?lang=en|tr, default en.

const params = new URLSearchParams(location.search);
const lang = params.get('lang') === 'tr' ? 'tr' : 'en';
document.documentElement.lang = lang;

const TEXT = {
  en: {
    tagline: 'Your MacBook’s notch, finally useful.',
    notchTitle: 'Hover the notch. It opens.', notchSub: 'Everything you need, right around the camera.',
    music: 'Music', musicSub: 'Apple Music, Spotify and YouTube — artwork and controls.',
    ai: 'AI agents', aiTabSub: 'Claude Code, Codex, Cursor and Antigravity, live.',
    prayer: 'Prayer times', prayerSub: 'Any city in the world, a reminder for each prayer.',
    routines: 'Routines', routinesSub: 'Pomodoro, eye rest, breathing and water.',
    shelfTitle: 'Drag files to the notch', shelfSub: 'Keep them at hand, convert, shrink or AirDrop them.',
    aiTitle: 'Know when your agent needs you', aiSub: 'Approve in a glance, jump straight to the terminal.',
    homeTitle: 'Your smart home, in the notch', homeSub: 'Lights, plugs, fans and scenes — over your local network.',
    providers: ['Home Assistant', 'Philips Hue', 'Shelly', 'Elgato', 'WLED', 'Nanoleaf', 'ESPHome'],
    widgetsTitle: 'Desktop widgets', widgetsSub: '13 widget families on every display — light, dark or matte.',
    light: 'Light', dark: 'Dark', matte: 'Matte',
    standbyTitle: 'Step away. Standby takes over.', standbySub: 'Clock, prayer times and weather, full screen.',
    uninstallTitle: 'Uninstall apps — completely', uninstallSub: 'Support files, caches, preferences and launch agents go too.',
    moveToTrash: 'Move to Trash', toast: '✓  7 items moved to Trash · 1.32 GB',
    privacyTitle: 'Private by design',
    p1: 'Runs on your Mac — no account, no analytics',
    p2: 'Secrets stay in the macOS Keychain',
    p3: 'Each permission only when you turn a feature on',
    outroTitle: 'Free & open source',
    outroSub: 'MIT licensed · macOS 15+ · Apple Silicon',
    chapters: ['Notch', 'Shelf', 'AI agents', 'Smart home', 'Widgets', 'Standby', 'Clean up'],
    chips: ['🎵 Music', '🤖 AI agents', '🕌 Prayer times', '⏱ Routines', '🗂 Shelf', '🏠 Smart home', '🧩 Widgets', '🧹 Uninstaller'],
  },
  tr: {
    tagline: 'MacBook’unun çentiği sonunda işe yarıyor.',
    notchTitle: 'İmleci çentiğe getir. Açılsın.', notchSub: 'İhtiyacın olan her şey, kameranın hemen yanında.',
    music: 'Müzik', musicSub: 'Apple Music, Spotify ve YouTube — kapak ve kontroller.',
    ai: 'Yapay zekâ ajanları', aiTabSub: 'Claude Code, Codex, Cursor ve Antigravity, canlı.',
    prayer: 'Namaz vakitleri', prayerSub: 'Dünyanın her şehri, her vakit için ayrı hatırlatma.',
    routines: 'Rutinler', routinesSub: 'Pomodoro, göz dinlendirme, nefes ve su.',
    shelfTitle: 'Dosyaları çentiğe sürükle', shelfSub: 'Elinin altında tut, dönüştür, küçült ya da AirDrop ile gönder.',
    aiTitle: 'Ajanın seni beklediğinde haberin olsun', aiSub: 'Bir bakışta onayla, doğrudan terminale geç.',
    homeTitle: 'Akıllı evin çentikte', homeSub: 'Işıklar, prizler, fanlar ve sahneler — yerel ağ üzerinden.',
    providers: ['Home Assistant', 'Philips Hue', 'Shelly', 'Elgato', 'WLED', 'Nanoleaf', 'ESPHome'],
    widgetsTitle: 'Masaüstü widget’ları', widgetsSub: 'Her monitörde 13 widget ailesi — açık, koyu ya da mat.',
    light: 'Açık', dark: 'Koyu', matte: 'Mat',
    standbyTitle: 'Masadan kalk. Bekleme devralsın.', standbySub: 'Saat, namaz vakitleri ve hava, tam ekran.',
    uninstallTitle: 'Uygulamaları tamamen kaldır', uninstallSub: 'Destek dosyaları, önbellekler, tercihler ve başlatma ajanları da gider.',
    moveToTrash: 'Çöp Sepeti’ne taşı', toast: '✓  7 öge Çöp’e taşındı · 1,32 GB',
    privacyTitle: 'Gizlilik baştan',
    p1: 'Mac’inde çalışır — hesap yok, analiz yok',
    p2: 'Sırlar macOS Anahtar Zinciri’nde kalır',
    p3: 'Her izin, yalnız özelliği açtığında',
    outroTitle: 'Ücretsiz ve açık kaynak',
    outroSub: 'MIT lisansı · macOS 15+ · Apple Silicon',
    chapters: ['Çentik', 'Raf', 'Yapay zekâ', 'Akıllı ev', 'Widget’lar', 'Bekleme', 'Temizlik'],
    chips: ['🎵 Müzik', '🤖 Yapay zekâ', '🕌 Namaz vakitleri', '⏱ Rutinler', '🗂 Raf', '🏠 Akıllı ev', '🧩 Widget’lar', '🧹 Kaldırıcı'],
  },
};
const T = TEXT[lang];
const G = window.GEOMETRY[lang];
const media = (name) => `../docs/media/${lang}/${name}.jpg`;
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];

for (const el of $$('[data-t]')) el.textContent = T[el.dataset.t];
for (const img of $$('img[data-src]')) img.src = media(img.dataset.src);

// ---------- math ----------
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
const prog = (t, a, b) => clamp((t - a) / (b - a));
const ease = (x) => (x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2);
const out = (x) => 1 - Math.pow(1 - x, 3);
const back = (x) => { const c1 = 1.3, c3 = c1 + 1; return 1 + c3 * Math.pow(x - 1, 3) + c1 * Math.pow(x - 1, 2); };
const lerp = (a, b, p) => a + (b - a) * p;
const window01 = (t, a, b, f = 0.4) => Math.min(prog(t, a, a + f), 1 - prog(t, b - f, b));

// ---------- notch geometry (source pixels → stage) ----------
const K = 1920 / 1800;
const tab = (name, i, n) => {
  const [x0, y0, x1] = G[name].bar;
  return [(x0 + 28 + (i * (x1 - x0 - 56)) / (n - 1)) * K, (y0 - 50) * K];
};
const closeAt = (name) => [G[name].close[0] * K, (G[name].close[1] - 50) * K];
const at = (x, y) => [x * K, y * K];
const NOTCH = [960, 34];

// ---------- timeline ----------
// Notch panel states: grow out of the notch, cross-fade between renders, shrink back.
const PANELS = [
  { t: 8.9, name: 'notch-overview', mode: 'grow' },
  { t: 12.9, name: 'notch-music' }, { t: 15.0, name: 'notch-ai' }, { t: 17.1, name: 'notch-prayer' }, { t: 19.2, name: 'notch-routines' },
  { t: 20.9, mode: 'shrink' },
  { t: 23.5, name: 'notch-shelf-drop', mode: 'grow' }, { t: 24.8, name: 'notch-shelf' }, { t: 27.0, name: 'notch-shelf-actions-image' },
  { t: 30.6, mode: 'shrink' },
  { t: 34.6, name: 'notch-ai-approval', mode: 'grow' },
  { t: 40.9, mode: 'shrink' },
  { t: 42.9, name: 'notch-home-off', mode: 'grow' }, { t: 44.7, name: 'notch-home' }, { t: 46.9, name: 'notch-home-detail-color' },
  { t: 53.7, mode: 'shrink' },
];

const FILE_SPOTS = [[240, 600], [440, 630], [640, 600]];
const ROW_SRC = [458, 609, 688, 766, 845, 924, 1081]; // uninstaller rows (app + checked leftovers), detail render y
const W = 1500 / 1620, WIN = [210, 26];
const TRASH_BUTTON = [1440, 990];
const SEG = (i) => [1428 + 6 + 70 + 140 * i, 74];

// Cursor path: [t, x, y]; a null point hides it until the next point.
const CURSOR = [
  [7.4, 1320, 860], [8.6, ...NOTCH], [11.8, ...NOTCH],
  [12.6, ...tab('notch-overview', 1, 8)], [12.9, ...tab('notch-overview', 1, 8)],
  [14.7, ...tab('notch-music', 2, 8)], [15.0, ...tab('notch-music', 2, 8)],
  [16.8, ...tab('notch-ai', 4, 8)], [17.1, ...tab('notch-ai', 4, 8)],
  [18.9, ...tab('notch-prayer', 5, 8)], [19.2, ...tab('notch-prayer', 5, 8)],
  [20.5, ...closeAt('notch-routines')], [20.9, ...closeAt('notch-routines')],
  [21.9, 330, 690], [22.3, 330, 690], [23.0, 700, 420], [23.5, 960, 80], [24.3, ...at(510, 250)], [24.6, ...at(510, 250)],
  [26.4, ...at(1316, 134)], [26.9, ...at(1316, 134)],
  [29.9, ...closeAt('notch-shelf-actions-image')], [30.6, ...closeAt('notch-shelf-actions-image')],
  [32.6, 1380, 720], [33.6, 1380, 720], [34.4, ...NOTCH], [35.6, ...NOTCH], [36.7, ...at(930, 301)], [37.2, ...at(930, 301)],
  [40.2, ...closeAt('notch-ai-approval')], [40.9, ...closeAt('notch-ai-approval')],
  [42.6, ...NOTCH], [43.5, ...NOTCH], [44.3, ...at(360, 160)], [44.7, ...at(360, 160)],
  [46.4, ...at(854, 114)], [46.9, ...at(854, 114)], [48.1, ...at(1194, 448)], [48.6, ...at(1194, 448)],
  [53.0, ...closeAt('notch-home-detail-color')], [53.7, ...closeAt('notch-home-detail-color')], [54.2, null],
  [56.6, 1200, 640], [58.8, ...SEG(1)], [59.2, ...SEG(1)], [61.8, ...SEG(2)], [62.4, ...SEG(2)], [64.4, 1500, 500], [64.8, null],
  [76.0, 1300, 760], [76.8, 696, 374], [77.2, 696, 374], [78.6, ...TRASH_BUTTON], [79.3, ...TRASH_BUTTON], [83.0, 1300, 760], [83.4, null],
];
const CLICKS = [12.7, 14.8, 16.9, 19.0, 20.7, 26.7, 30.4, 37.0, 40.7, 44.5, 46.7, 48.4, 53.5, 59.0, 62.2, 77.0, 79.1];

const CAPTIONS = [
  [9.6, 12.5, 'notchTitle', 'notchSub'],
  [12.9, 14.9, 'music', 'musicSub'], [15.0, 17.0, 'ai', 'aiTabSub'], [17.1, 19.1, 'prayer', 'prayerSub'], [19.2, 20.9, 'routines', 'routinesSub'],
  [21.5, 30.8, 'shelfTitle', 'shelfSub'],
  [33.4, 40.9, 'aiTitle', 'aiSub'],
  [43.2, 48.9, 'homeTitle', 'homeSub'],
  [56.0, 65.8, 'widgetsTitle', 'widgetsSub'],
  [68.4, 75.0, 'standbyTitle', 'standbySub'],
  [76.2, 78.5, 'uninstallTitle', 'uninstallSub'],
];

// Each scene owns the time between its cuts; a cut blends the two scenes in its own way.
const SCENES = {
  intro: [0, 6.6], desk: [6.6, 55.0], widgets: [55.0, 66.4], standby: [66.4, 75.2],
  uninstall: [75.2, 88.4], privacy: [88.4, 93.2], outro: [93.2, 100],
};
// [time, length, kind]: dive through the notch, whip pan, display sleep, focus pull, push back, light flash.
const CUTS = [[6.6, 1.4, 'dive'], [55.0, 0.7, 'whip'], [66.4, 1.2, 'sleep'], [75.2, 1.3, 'focus'], [88.4, 1.1, 'push'], [93.2, 1.2, 'flash']];
window.DURATION = 100;

// Colour per chapter (gradient pairs) and per notch render (the light behind the panel).
const CHAPTERS = [
  [7.0, ['#a78bfa', '#ec4899']], [21.0, ['#38bdf8', '#818cf8']], [31.3, ['#fb923c', '#f43f5e']], [41.3, ['#fbbf24', '#f97316']],
  [55.5, ['#c084fc', '#f472b6']], [66.6, ['#818cf8', '#22d3ee']], [75.7, ['#f87171', '#fb7185']],
];
const CHAPTER_LEN = 1.6;
const chapterColors = (t) => { let c = CHAPTERS[0][1]; for (const [at, col] of CHAPTERS) if (t >= at - 0.2) c = col; return c; };
const WASH = {
  'notch-overview': '#8b5cf6', 'notch-music': '#ec4899', 'notch-ai': '#f97316', 'notch-prayer': '#14b8a6', 'notch-routines': '#ef4444',
  'notch-shelf-drop': '#3b82f6', 'notch-shelf': '#3b82f6', 'notch-shelf-actions-image': '#6366f1', 'notch-ai-approval': '#f59e0b',
  'notch-home-off': '#64748b', 'notch-home': '#f59e0b', 'notch-home-detail-color': '#a855f7',
};
const SPARK_COLORS = ['#f472b6', '#fbbf24', '#34d399', '#60a5fa', '#a78bfa', '#fb923c'];

const TRASH_FLIGHT = 79.6, TRASH_STEP = 0.14, TRASH_TIME = 0.7;
window.PROMO_EVENTS = [
  ...CLICKS.map((t) => ({ t, kind: 'click' })),
  ...PANELS.filter((p) => p.mode).map((p) => ({ t: p.t, kind: p.mode === 'grow' ? 'whoosh' : 'whooshDown' })),
  { t: 24.55, kind: 'drop' }, { t: 33.2, kind: 'ding' }, { t: 44.55, kind: 'chime' },
  { t: 59.1, kind: 'swish' }, { t: 62.3, kind: 'swish' },
  ...ROW_SRC.map((_, i) => ({ t: TRASH_FLIGHT + i * TRASH_STEP + TRASH_TIME, kind: 'trash' })),
  { t: 81.6, kind: 'chime' },
  // Risers lead into the big cuts and land on them.
  ...CUTS.filter(([, , kind]) => kind !== 'sleep').flatMap(([t]) => [{ t: t - 0.9, kind: 'riser' }, { t, kind: 'impact' }]),
  // The opening: the notch lands, the logo rings; each chapter title swishes in.
  { t: 0.45, kind: 'impact' }, { t: 1.3, kind: 'chime' },
  ...CHAPTERS.map(([t]) => ({ t, kind: 'swish' })),
];

// ---------- DOM built from the timeline ----------
const panelNames = [...new Set(PANELS.filter((p) => p.name).map((p) => p.name))];
const panelEls = {};
for (const name of panelNames) {
  const img = document.createElement('img');
  img.src = media(name);
  const [x0, , x1, y1] = G[name].panel;
  img.style.clipPath = `inset(0 ${1920 - x1 * K}px ${1003 - y1 * K}px ${x0 * K}px round 0 0 46px 46px)`;
  img.style.transformOrigin = '960px 0';
  $('#panels').appendChild(img);
  panelEls[name] = img;
}
for (let i = 0; i < 40; i++) $('#sparks').appendChild(document.createElement('i'));
T.chips.forEach((label, i) => {
  const s = document.createElement('span'); s.textContent = label;
  s.style.background = `linear-gradient(120deg, ${SPARK_COLORS[i % 6]}, ${SPARK_COLORS[(i + 2) % 6]})`;
  $('#outro .chips').appendChild(s);
});
for (const name of T.providers) { const s = document.createElement('span'); s.textContent = name; $('#providers').appendChild(s); }

const rows = ROW_SRC.map((y) => {
  const top = y * W - 36, left = 398 * W, width = (1575 - 398) * W, height = 72;
  const hole = document.createElement('div');
  const strip = document.createElement('div');
  for (const el of [hole, strip]) Object.assign(el.style, { left: `${left}px`, top: `${top}px`, width: `${width}px`, height: `${height}px` });
  strip.style.background = `url(${media('settings-apps')}) ${-left}px ${-top}px / 1500px 1028px`;
  $('#holes').appendChild(hole); $('#strips').appendChild(strip);
  return { hole, strip, left, top, width, height, y };
});
const trashButton = document.createElement('div');
trashButton.textContent = T.moveToTrash;
Object.assign(trashButton.style, { position: 'absolute', left: `${TRASH_BUTTON[0] - WIN[0] - 150}px`, top: `${TRASH_BUTTON[1] - WIN[1] - 30}px`,
  width: '300px', height: '60px', borderRadius: '30px', background: '#ff453a', color: '#fff', font: '700 24px -apple-system, sans-serif',
  display: 'grid', placeItems: 'center', boxShadow: '0 10px 30px rgba(255,69,58,0.4)' });
$('#uninstall .window').appendChild(trashButton);
$('#toast').textContent = T.toast;

const images = [...document.images];
window.ready = Promise.all(images.map((img) => img.decode().catch(() => {}))).then(() => {
  // Holes take the card colour beside each row, so a row that flies away leaves the card empty.
  const src = $('#uninstall img[data-src="settings-apps"]');
  const c = document.createElement('canvas'); c.width = src.naturalWidth; c.height = src.naturalHeight;
  const g = c.getContext('2d'); g.drawImage(src, 0, 0);
  for (const r of rows) {
    const [red, green, blue] = g.getImageData(1200, Math.round(r.y - 26), 1, 1).data;
    r.hole.style.background = `rgb(${red},${green},${blue})`;
  }
});

// Film grain: one still noise tile (moving grain would multiply the video's size).
{
  const c = document.createElement('canvas'); c.width = c.height = 256;
  const g = c.getContext('2d'), img = g.createImageData(256, 256);
  let seed = 3;
  for (let i = 0; i < img.data.length; i += 4) { seed = (seed * 16807) % 2147483647; const v = (seed / 2147483647) * 255; img.data[i] = img.data[i + 1] = img.data[i + 2] = v; img.data[i + 3] = 255; }
  g.putImageData(img, 0, 0);
  $('#grain').style.backgroundImage = `url(${c.toDataURL()})`;
}

// ---------- drawing ----------
const expo = (x) => (x <= 0 ? 0 : x >= 1 ? 1 : x < 0.5 ? Math.pow(2, 20 * x - 10) / 2 : (2 - Math.pow(2, -20 * x + 10)) / 2);

const hex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
const mix = (a, b, p) => { const x = hex(a), y = hex(b); return `rgb(${x.map((v, i) => Math.round(lerp(v, y[i], p))).join(',')})`; };

// The light behind the notch panel takes the colour of the module on screen.
function drawWash(t) {
  let i = -1;
  for (let k = 0; k < PANELS.length; k++) if (PANELS[k].t <= t) i = k;
  const el = $('#wash');
  if (i < 0) { el.style.opacity = 0; return; }
  const cur = PANELS[i], prev = PANELS[i - 1];
  let color, amount;
  if (cur.mode === 'shrink') { color = WASH[prev.name]; amount = 1 - ease(prog(t, cur.t, cur.t + 0.5)); }
  else if (cur.mode === 'grow') { color = WASH[cur.name]; amount = ease(prog(t, cur.t, cur.t + 0.7)); }
  else { color = mix(WASH[prev.name], WASH[cur.name], ease(prog(t, cur.t, cur.t + 0.5))); amount = 1; }
  if (color.startsWith('#')) color = mix(color, color, 0);
  const pulse = 0.85 + 0.15 * Math.sin(t * 2.4);
  el.style.opacity = amount;
  el.style.background = `radial-gradient(1500px 900px at 960px 260px, ${color.replace('rgb', 'rgba').replace(')', `, ${0.8 * pulse})`)}, transparent 70%)`;
}

// Chapter titles: a number, a gradient word that rises letter by letter, a light sweep, then away.
function drawChapter(t) {
  const el = $('#chapter');
  const idx = CHAPTERS.findIndex(([at]) => t >= at && t < at + CHAPTER_LEN);
  if (idx < 0) { el.style.opacity = 0; return; }
  const [at, [c1, c2]] = CHAPTERS[idx];
  el.style.setProperty('--c1', c1); el.style.setProperty('--c2', c2);
  if (el.dataset.idx !== String(idx)) {
    el.dataset.idx = idx;
    $('small', el).textContent = String(idx + 1).padStart(2, '0');
    const h = $('h3', el); h.textContent = '';
    for (const ch of T.chapters[idx]) { const s = document.createElement('span'); s.textContent = ch; h.appendChild(s); }
  }
  const leave = ease(prog(t, at + CHAPTER_LEN - 0.4, at + CHAPTER_LEN));
  el.style.opacity = 1 - leave;
  el.style.transform = `translateY(${-30 * leave}px) scale(${1 + 0.06 * leave})`;
  $$('h3 span', el).forEach((s, i) => {
    const q = back(prog(t, at + i * 0.035, at + 0.45 + i * 0.035));
    s.style.transform = `translateY(${(1 - q) * 60}px)`;
    s.style.opacity = clamp(q * 1.5);
    s.style.filter = q < 1 ? `blur(${(1 - clamp(q)) * 10}px)` : 'none';
  });
  const sw = out(prog(t, at + 0.25, at + 0.9));
  $('.sweep', el).style.transform = `scaleX(${sw})`;
  $('small', el).style.opacity = out(prog(t, at, at + 0.3));
  const card = out(prog(t, at - 0.05, at + 0.35));
  $('.scrim', el).style.opacity = card;
  $('.scrim', el).style.transform = `scale(${0.9 + 0.1 * card})`;
}

// Bursts: coloured sparks on every click, warm ones when a light turns on, confetti when the Trash is done.
const BURSTS = [
  ...CLICKS.map((t) => ({ t, n: 10, r: 70, life: 0.5, colors: SPARK_COLORS, gravity: 0 })),
  { t: 44.55, at: [384, 171], n: 26, r: 220, life: 1.1, colors: ['#fde68a', '#fbbf24', '#fb923c', '#fff7ed'], gravity: 60 },
  { t: 81.6, at: [960, 930], n: 40, r: 420, life: 1.6, colors: SPARK_COLORS, gravity: 520 },
];
function drawSparks(t) {
  const dots = $$('#sparks i');
  dots.forEach((d) => { d.style.opacity = 0; });
  const b = BURSTS.filter((x) => t >= x.t && t < x.t + x.life).pop();
  if (!b) return;
  let at = b.at ? [...b.at] : cursorAt(b.t);
  if (!at) return;
  const inDesk = b.t >= SCENES.desk[0] && b.t < SCENES.desk[1];
  if (inDesk) at = toDesk(at[0], at[1], t);
  const p = prog(t, b.t, b.t + b.life);
  for (let i = 0; i < b.n; i++) {
    const a = (i / b.n) * Math.PI * 2 + (i % 3) * 0.35, sp = 0.6 + ((i * 37) % 10) / 25;
    const r = b.r * sp * out(p);
    const d = dots[i];
    d.style.background = b.colors[i % b.colors.length];
    d.style.opacity = 1 - p;
    const size = b.r > 300 ? 1.3 : 1;
    d.style.transform = `translate(${at[0] + Math.cos(a) * r}px, ${at[1] + Math.sin(a) * r + b.gravity * p * p}px) scale(${size * (1 - 0.5 * p)}) rotate(${p * 360}deg)`;
    d.style.borderRadius = b.r > 300 && i % 2 ? '2px' : '50%';
  }
}

// Camera inside the desktop: a slow dolly in while a panel is open, back out when it closes.
function deskCamera(t) {
  let s = 1;
  for (let i = 0; i < PANELS.length; i++) {
    if (PANELS[i].mode !== 'grow') continue;
    const close = PANELS.slice(i).find((p) => p.mode === 'shrink').t;
    const open = PANELS[i].t;
    s = Math.max(s, 1 + 0.045 * ease(prog(t, open + 0.3, open + 2.2)) * (1 - ease(prog(t, close - 0.15, close + 0.6))));
  }
  return s;
}
const toDesk = (x, y, t) => { const s = deskCamera(t); return [960 + (x - 960) * s, y * s]; };

function drawPanels(t) {
  for (const el of Object.values(panelEls)) { el.style.opacity = 0; el.style.transform = ''; }
  let i = -1;
  for (let k = 0; k < PANELS.length; k++) if (PANELS[k].t <= t) i = k;
  if (i < 0) return;
  const cur = PANELS[i], prev = PANELS[i - 1];
  const s0 = 0.36;
  if (cur.mode === 'grow') {
    const p = prog(t, cur.t, cur.t + 0.6);
    const el = panelEls[cur.name];
    el.style.opacity = clamp(p * 4);
    el.style.transform = `scale(${lerp(s0, 1, back(p))}, ${lerp(0.2, 1, back(p))})`;
  } else if (cur.mode === 'shrink') {
    const p = ease(prog(t, cur.t, cur.t + 0.45));
    if (prev?.name) {
      const el = panelEls[prev.name];
      el.style.opacity = 1 - clamp((p - 0.6) / 0.4);
      el.style.transform = `scale(${lerp(1, s0, p)}, ${lerp(1, 0.1, p)})`;
    }
  } else {
    const p = ease(prog(t, cur.t, cur.t + 0.3));
    if (prev?.name) panelEls[prev.name].style.opacity = 1 - p;
    panelEls[cur.name].style.opacity = p;
  }
}

function cursorAt(t) {
  let a = null, b = null;
  for (const k of CURSOR) { if (k[0] <= t) a = k; else { b = k; break; } }
  if (!a || a[1] === null) return null;
  if (!b || b[1] === null) return [a[1], a[2], a[0]];
  const p = ease(prog(t, a[0], b[0]));
  return [lerp(a[1], b[1], p), lerp(a[2], b[2], p), a[0]];
}

function drawCursor(t) {
  let c = cursorAt(t); const el = $('#cursor');
  const inDesk = t >= SCENES.desk[0] && t < SCENES.desk[1];
  if (c && inDesk) c = [...toDesk(c[0], c[1], t), c[2]];
  if (!c) { el.style.opacity = 0; $('#ripple').style.opacity = 0; return; }
  const appear = prog(t, c[2], c[2] + 0.25);
  const press = CLICKS.some((k) => t >= k && t < k + 0.14) ? 0.85 : 1;
  el.style.opacity = isFirstOfSpan(c[2]) ? appear : 1;
  el.style.transform = `translate(${c[0] - 8}px, ${c[1] - 4}px) scale(${press})`;
  const click = CLICKS.find((k) => t >= k && t < k + 0.45);
  const r = $('#ripple');
  if (click !== undefined) {
    const p = prog(t, click, click + 0.45); let at = cursorAt(click);
    if (inDesk) at = toDesk(at[0], at[1], t);
    r.style.opacity = 0.9 * (1 - p);
    r.style.transform = `translate(${at[0]}px, ${at[1]}px) scale(${0.3 + p})`;
    r.style.left = '0px'; r.style.top = '0px';
  } else r.style.opacity = 0;
}
function isFirstOfSpan(time) {
  const i = CURSOR.findIndex((k) => k[0] === time);
  return i === 0 || CURSOR[i - 1][1] === null;
}

let captionKey = null;
function drawCaption(t) {
  const el = $('#caption');
  const c = CAPTIONS.find(([a, b]) => t >= a && t < b);
  if (!c) { el.style.opacity = 0; return; }
  const [a, b, h, p] = c;
  // Neighbouring captions swap in place; others fade. Words arrive one after another, out of a soft blur.
  const joinedBefore = CAPTIONS.some(([, e]) => Math.abs(e - a) < 0.15), joinedAfter = CAPTIONS.some(([s]) => Math.abs(s - b) < 0.15);
  const o = Math.min(joinedBefore ? 1 : prog(t, a, a + 0.3), joinedAfter ? 1 : 1 - prog(t, b - 0.35, b));
  el.style.opacity = o;
  el.style.transform = `translateX(-50%) translateY(${(1 - o) * 16}px)`;
  if (captionKey !== h) {
    captionKey = h;
    for (const [sel, key] of [['h2', h], ['p', p]]) {
      const box = $(sel, el); box.textContent = '';
      for (const word of (key ? T[key] : '').split(/(\s+)/)) { const s = document.createElement('span'); s.textContent = word; box.appendChild(s); }
    }
  }
  $$('span', el).forEach((w, i) => {
    const q = out(prog(t, a + 0.05 + i * 0.035, a + 0.45 + i * 0.035));
    w.style.opacity = q;
    w.style.transform = `translateY(${(1 - q) * 14}px)`;
    w.style.filter = q < 1 ? `blur(${(1 - q) * 8}px)` : 'none';
  });
}

const draw = {
  intro(t) {
    const s = $('#intro');
    const p = out(prog(t, 1.2, 2.4));
    $('.logo', s).style.transform = `scale(${0.7 + 0.3 * p}) rotate(${(1 - p) * -20}deg)`;
    $('.ring', s).style.opacity = 0.75 * p;
    $('.ring', s).style.transform = `rotate(${t * 70}deg) scale(${0.8 + 0.2 * p + 0.05 * Math.sin(t * 3)})`;
    $('h1', s).style.backgroundPosition = `${100 - (t * 30) % 200}% 0`;
    $('.logo', s).style.opacity = p;
    for (const [sel, at] of [['h1', 1.8], ['.tagline', 2.5]]) {
      const q = out(prog(t, at, at + 0.8));
      $(sel, s).style.opacity = q;
      $(sel, s).style.transform = `translateY(${(1 - q) * 40}px)`;
    }
  },
  desk(t) {
    $('#desk .cam').style.transform = `scale(${deskCamera(t)})`;
    drawWash(t);
    drawPanels(t);
    // Files: on the desktop, picked up, carried to the notch and dropped on "Keep on shelf".
    $$('#files .file').forEach((f, i) => {
      const pop = back(prog(t, 21.2 + i * 0.12, 21.6 + i * 0.12));
      const c = cursorAt(t);
      const [hx, hy] = FILE_SPOTS[i];
      let x = hx, y = hy, scale = pop, o = t < 21.2 ? 0 : 1;
      if (t >= 22.3 && c) {
        const follow = out(prog(t, 22.3, 22.3 + 0.25 + i * 0.08));
        x = lerp(hx, c[0] - 80 + i * 20, follow); y = lerp(hy, c[1] + 6 + i * 14, follow);
        scale = lerp(1, 0.85, follow);
      }
      if (t >= 24.5) { const d = ease(prog(t, 24.5, 24.85)); scale *= 1 - d; o = 1 - d; }
      f.style.opacity = o;
      f.style.transform = `translate(${x}px, ${y}px) scale(${scale}) rotate(${t >= 22.3 && t < 24.5 ? (i - 1) * 6 : 0}deg)`;
    });
    // An agent waiting for approval: the compact notch glows before it is opened.
    $('#alert').style.opacity = window01(t, 33.2, 34.7, 0.2) * (0.6 + 0.4 * Math.sin((t - 33.2) * 9));
    $('#glow').style.opacity = 0.9 * Math.min(prog(t, 44.6, 44.8), 1 - prog(t, 45.2, 46.6));
    $$('#providers span').forEach((s, i) => {
      const p = back(prog(t, 49.0 + i * 0.16, 49.45 + i * 0.16));
      s.style.opacity = clamp(p) * (1 - prog(t, 53.2, 53.7));
      s.style.transform = `translateY(${(1 - p) * 30}px) scale(${0.8 + 0.2 * p})`;
    });
  },
  widgets(t) {
    const s = $('#widgets');
    const [light, dark, matte] = $$('img', s);
    const zoom = out(prog(t, 54.2, 56.0));
    for (const img of [light, dark, matte]) img.style.transform = `scale(${1.12 - 0.12 * zoom})`;
    const reveal = (img, at, [cx, cy]) => {
      const p = ease(prog(t, at, at + 0.75));
      img.style.opacity = t < at ? 0 : 1;
      img.style.clipPath = `circle(${p * 2300}px at ${cx}px ${cy}px)`;
    };
    reveal(dark, 59.1, SEG(1)); reveal(matte, 62.3, SEG(2));
    const idx = t < 59.1 ? 0 : t < 62.3 ? ease(prog(t, 59.1, 59.4)) : 1 + ease(prog(t, 62.3, 62.6));
    $('.segmented b', s).style.transform = `translateX(${140 * idx}px)`;
    $('.segmented', s).style.opacity = out(prog(t, 56.0, 56.6));
  },
  standby(t) {
    const s = $('#standby');
    $('.dim', s).style.opacity = 1 - ease(prog(t, 67.6, 68.6));
    const z = $('.zzz', s);
    z.style.opacity = window01(t, 66.3, 67.9, 0.3);
    $$('span', z).forEach((sp, i) => { sp.style.transform = `translateY(${-Math.max(0, Math.sin((t - 66.3) * 4 - i)) * 24}px)`; });
    $$('img', s).forEach((img, n) => {
      const start = 68.0 + n * 2.6;
      img.style.opacity = n === 0 ? 1 : ease(prog(t, start - 0.4, start + 0.4));
      img.style.transform = `scale(${1.02 + 0.05 * prog(t, start - 0.4, start + 3.4)})`;
    });
  },
  uninstall(t) {
    const s = $('#uninstall');
    const [list, detail] = $$('.window img', s);
    detail.style.opacity = ease(prog(t, 77.2, 77.5));
    list.style.opacity = 1;
    trashButton.style.opacity = ease(prog(t, 77.6, 78.0)) * (1 - prog(t, 81.2, 81.6));
    trashButton.style.transform = `scale(${t >= 79.1 && t < 79.25 ? 0.94 : 1})`;
    const trash = $('#trash', s);
    trash.style.opacity = out(prog(t, 78.4, 78.9));
    const target = [1815 - WIN[0], 950 - WIN[1]];
    let lid = 0;
    rows.forEach((r, i) => {
      const start = TRASH_FLIGHT + i * TRASH_STEP;
      const p = prog(t, start, start + TRASH_TIME);
      const show = t >= 77.5 && p < 1;
      r.hole.style.opacity = t >= start ? 1 : 0;
      r.strip.style.opacity = show ? (t < start ? 0 : 1) : 0;
      if (t >= start && p < 1) {
        const e = ease(p);
        const x = lerp(r.left, target[0] - r.width / 2, e);
        const y = lerp(r.top, target[1] - r.height / 2, e) - Math.sin(Math.PI * e) * 180;
        const sc = lerp(1, 0.05, e);
        r.strip.style.transform = `translate(${x - r.left}px, ${y - r.top}px) scale(${sc})`;
        r.strip.style.boxShadow = `0 16px 40px rgba(0,0,0,${0.5 * (1 - e)})`;
      }
      const arrived = start + TRASH_TIME;
      lid = Math.max(lid, 1 - prog(t, arrived, arrived + 0.25) - (t < arrived ? 1 : 0));
    });
    $('.lid', trash).style.transform = `rotate(${-28 * clamp(lid)}deg)`;
    const toast = $('#toast', s);
    const q = back(prog(t, 81.6, 82.1));
    toast.style.opacity = clamp(q) * (1 - prog(t, 87.6, 88.2));
    toast.style.transform = `translateX(-50%) translateY(${(1 - q) * 40}px)`;
  },
  privacy(t) {
    const s = $('#privacy');
    const rise = (el, at) => { const p = out(prog(t, at, at + 0.7)); el.style.opacity = p; el.style.transform = `translateY(${(1 - p) * 30}px)`; };
    rise($('h2', s), 88.4);
    $$('li', s).forEach((li, n) => rise(li, 89.0 + n * 0.5));
  },
  outro(t) {
    const s = $('#outro');
    const p = out(prog(t, 93.3, 94.5));
    $('.logo', s).style.opacity = p;
    $('.logo', s).style.transform = `scale(${0.85 + 0.15 * p})`;
    $('h1', s).style.backgroundPosition = `${100 - (t * 30) % 200}% 0`;
    $$('.chips span', s).forEach((c, i) => {
      const q = back(prog(t, 94.8 + i * 0.09, 95.3 + i * 0.09));
      c.style.opacity = clamp(q * 1.4); c.style.transform = `translateY(${(1 - q) * 40}px) scale(${0.6 + 0.4 * q})`;
    });
    for (const [sel, at] of [['h1', 93.8], ['.tagline', 94.4], ['.url', 95.8]]) {
      const q = out(prog(t, at, at + 0.8));
      $(sel, s).style.opacity = q; $(sel, s).style.transform = `translateY(${(1 - q) * 30}px)`;
    }
  },
};

function cutStyles(kind, p) {
  const e = ease(p);
  switch (kind) {
    case 'dive': return [
      { opacity: 1 - e, transform: `scale(${1 + 0.6 * e})`, filter: `blur(${12 * p}px)` },
      { opacity: e, transform: `scale(${1.15 - 0.15 * out(p)})`, origin: '960px 0' }];
    case 'whip': {
      const w = expo(p), blur = 60 * Math.sin(Math.PI * p);
      return [{ transform: `translateX(${-1920 * w}px)`, blur }, { transform: `translateX(${1920 * (1 - w)}px)`, blur }];
    }
    case 'sleep': return [
      { filter: `brightness(${1 - e})`, transform: `scale(${1 - 0.03 * e})` }, { opacity: clamp((p - 0.5) * 2) }];
    case 'focus': return [
      { opacity: 1 - ease(clamp((p - 0.3) / 0.7)), transform: `scale(${1 + 0.08 * e})`, filter: `blur(${30 * e}px)` },
      { opacity: ease(clamp(p / 0.7)), transform: `scale(${0.94 + 0.06 * out(p)})`, filter: `blur(${30 * (1 - e)}px)` }];
    case 'push': return [
      { opacity: 1 - e, transform: `translateY(${-60 * e}px) scale(${1 - 0.12 * e})`, filter: `blur(${10 * e}px)` },
      { opacity: e, transform: `translateY(${80 * (1 - out(p))}px)` }];
    default: return [{ opacity: 1 - e }, { opacity: e }];
  }
}

window.seek = (t) => {
  const names = Object.keys(SCENES);
  const style = Object.fromEntries(names.map((n) => [n, { opacity: t >= SCENES[n][0] && t < SCENES[n][1] ? 1 : 0 }]));
  let flash = 0;
  for (const [at, len, kind] of CUTS) {
    if (t < at - len / 2 || t >= at + len / 2) continue;
    const from = names.find((n) => SCENES[n][1] === at), to = names.find((n) => SCENES[n][0] === at);
    const p = prog(t, at - len / 2, at + len / 2);
    const [a, b] = cutStyles(kind, p);
    style[from] = { opacity: 1, ...a }; style[to] = { opacity: 1, ...b };
    if (kind === 'flash') flash = Math.sin(Math.PI * p);
  }
  for (const name of names) {
    const el = document.getElementById(name), st = style[name];
    el.style.opacity = st.opacity;
    el.style.visibility = st.opacity > 0 ? 'visible' : 'hidden';
    el.style.transform = st.transform || '';
    el.style.transformOrigin = st.origin || '50% 50%';
    let filter = st.filter || '';
    if (st.blur !== undefined) {
      const id = st.transform.includes('-') ? 'mb-out' : 'mb-in';
      document.querySelector(`#${id} feGaussianBlur`).setAttribute('stdDeviation', `${st.blur} 0`);
      filter = `url(#${id})`;
    }
    el.style.filter = filter;
    if (st.opacity > 0) draw[name](t);
  }
  $('#flash').style.opacity = 0.85 * flash;
  // The intro's notch drops in, then stands exactly where the desktop render's notch is.
  const pill = $('#pill');
  const drop = out(prog(t, 0.4, 1.1));
  pill.style.opacity = t < 7.2 ? clamp(drop * 2) : 0;
  pill.style.transform = `translateY(${(drop - 1) * 70}px)`;
  pill.style.boxShadow = `0 0 ${60 + 40 * Math.sin(t * 2)}px rgba(139, 92, 246, ${0.6 * (1 - prog(t, 5.6, 7))})`;
  drawCursor(t);
  drawCaption(t);
  drawChapter(t);
  drawSparks(t);
  const [c1, c2] = chapterColors(t);
  $('#caption').style.setProperty('--c1', c1); $('#caption').style.setProperty('--c2', c2);
  const drift = t / window.DURATION;
  $('.aurora .a1').style.transform = `translate(${300 * drift}px, ${120 * Math.sin(t / 7)}px)`;
  $('.aurora .a2').style.transform = `translate(${-260 * drift}px, ${-80 * Math.cos(t / 9)}px)`;
  $('.aurora .a3').style.transform = `translate(${160 * Math.sin(t / 11)}px, ${-200 * drift}px)`;
};

// Viewing in a browser: fit the stage to the window; a click starts picture and soundtrack together.
function fit() {
  const k = Math.min(innerWidth / 1920, innerHeight / 1080);
  $('#stage').style.transform = `scale(${k})`;
}
if (!params.has('record')) {
  addEventListener('resize', fit);
  fit();
  window.seek(0);
  $('#start').addEventListener('click', async () => {
    $('#start').remove();
    await window.ready;
    const ctx = new AudioContext();
    const buffer = await window.renderSoundtrack(ctx.sampleRate);
    const source = ctx.createBufferSource(); source.buffer = buffer; source.connect(ctx.destination);
    const t0 = ctx.currentTime + 0.1; source.start(t0);
    const loop = () => { const t = ctx.currentTime - t0; if (t < window.DURATION) { window.seek(Math.max(0, t)); requestAnimationFrame(loop); } };
    loop();
  }, { once: true });
} else {
  $('#start').remove();
  window.seek(0);
}
