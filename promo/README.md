# Nova promo video

A 100-second tour rendered from a web page. `index.html` draws every frame from a time value (`window.seek(t)`), so the
video is reproducible; open it in a browser (`index.html?lang=tr` for Turkish) and click to play it with sound.

The cursor, clicks, file drags and the notch growing out of the camera are animated over the app's real renders;
`geometry.js` (from `node measure.mjs`) says where each panel, tab bar and close button sit. The soundtrack is an
original upbeat 120 BPM piece synthesized in `audio.js` with Web Audio — no samples or third-party music — plus UI sounds on the
clicks, drops and whooshes listed in `window.PROMO_EVENTS`.

Cinematic finish: each cut has its own move (dive through the notch, whip pan with motion blur, display sleep,
focus pull, push back, light flash), the camera dollies in while a panel is open, chapter titles rise letter by
letter in their own colours, clicks throw sparks, captions arrive word by word, and a light grain and vignette sit on
top. Audio is mastered to −14 LUFS. To score it with music from another tool, see [MUSIC_PROMPT.md](MUSIC_PROMPT.md)
(`node render.mjs en 30 --music track.mp3`).

## Regenerate

1. Render the app's offscreen gallery in each language (fixture data only, nothing from your Mac):

   ```bash
   make build
   APP=build/DerivedData.noindex/Build/Products/Debug/Nova.app/Contents/MacOS/Nova
   $APP --render-gallery /tmp/nova-en --gallery-language en
   $APP --render-gallery /tmp/nova-en-settings --settings-only --gallery-language en
   $APP --render-gallery /tmp/nova-tr
   $APP --render-gallery /tmp/nova-tr-settings --settings-only
   ```

2. Turn them into the README and promo images (`docs/media/<lang>/`):

   ```bash
   promo/prepare_media.sh /tmp/nova-en /tmp/nova-en-settings en
   promo/prepare_media.sh /tmp/nova-tr /tmp/nova-tr-settings tr
   ```

3. Measure the renders, then render the videos (needs Node, ffmpeg and Google Chrome; `playwright-core` downloads no browser):

   ```bash
   cd promo && npm install && node measure.mjs && npm run render
   ```

   This writes `docs/media/nova-promo-en.mp4` and `docs/media/nova-promo-tr.mp4`. `CHROME_PATH` points at another Chrome.

4. README previews (short GIFs):

   ```bash
   ffmpeg -ss 7.4 -t 13 -i docs/media/nova-promo-en.mp4 -vf "fps=12,scale=820:-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse" docs/media/promo-preview-en.gif
   ```

## Scenes

Intro · the notch opens and the cursor walks through its tabs · files dragged onto the notch shelf · an AI agent
waiting for approval · smart home (lights on, color) · desktop widgets switching light, dark and matte · standby ·
an app and its leftovers flying into the Trash · privacy · free and open source. Captions live in `promo.js`
(`TEXT.en`, `TEXT.tr`), timings in `PANELS`, `CURSOR`, `CLICKS`, `CAPTIONS` and `SCENES`.
