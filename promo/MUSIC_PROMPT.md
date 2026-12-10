# Music for the promo

The video ships with an original synthesized track (`audio.js`). To use music from a music AI (Suno, Udio, Stable
Audio and the like) instead, generate a track with the prompt below and render with it; the UI sounds (clicks,
whooshes, risers) stay on top and the mix is mastered to −14 LUFS:

```bash
cd promo && node render.mjs en 30 --music ~/Downloads/nova-theme.mp3 && node render.mjs tr 30 --music ~/Downloads/nova-theme.mp3
```

Check the service's licence allows commercial/public use of the generated track before publishing.

## Prompt (paste as-is)

```
Instrumental only, no vocals. 100 seconds. 120 BPM, 4/4, A minor / C major (Am – F – C – G, one bar each).
Upbeat, energetic modern tech launch track: four-on-the-floor kick, punchy claps on 2 and 4, open hi-hats on the
offbeats, pumping sidechained synth pads, bouncy offbeat bass, sparkling 16th-note synth arpeggio and a catchy,
memorable lead hook. Feel: confident, joyful, premium, made for a product reveal (think Apple / Spotify Wrapped /
Notion launch videos). Bright future-pop / melodic house. No EDM drop wobble, no dubstep, no rock guitars.

Structure (timestamps matter, the video is cut to them):
0:00–0:06.6  Intro: soft impact at 0:00.4, filtered arpeggio opening up, riser into the drop.
0:06.6       Drop: full groove starts (kick, clap, bass, arp).
0:07–0:21    Groove without the lead; a snare roll in the bar before 0:21.
0:21–0:55    The hook enters; full energy. Snare roll + riser into 0:55.
0:55         Big hit on the downbeat (whip-pan transition).
0:55–1:06    Brightest part of the song, hook again from 0:59.
1:06–1:15    Breakdown: kick out, pads and arpeggio only, calm and spacious.
1:15         Kick and hook back with an impact (after a snare roll).
1:15–1:28    Peak; a celebratory accent around 1:21.6.
1:28–1:33    Kick out, hats and arpeggio only.
1:33–1:40    Finale: a big hit at 1:33.2, final chord rings out, fade to silence by 1:40.

Mix: punchy and loud but leave room in the 2–6 kHz range for short UI click and whoosh effects on top.
```

## Timing map (for editing by hand)

| Time | On screen | Music |
| --- | --- | --- |
| 0:00–0:06.6 | Nova logo, notch drops in | Intro, filtered arp, riser |
| 0:06.6 | Dive into the desktop | Drop: full groove |
| 0:07–0:21 | Notch opens, music / AI / prayer / routines tabs | Groove, no lead |
| 0:21–0:31 | Files dragged to the shelf | Hook enters |
| 0:31–0:41 | AI agent asks for approval | Main theme |
| 0:41–0:55 | Smart home: lights on, color | Main theme, riser into 0:55 |
| 0:55 | Whip pan | Hit |
| 0:55–1:06 | Desktop widgets, theme switch | Brightest part |
| 1:06–1:15 | Mac sleeps, standby clock and prayer times | Breakdown, no kick |
| 1:15–1:28 | Uninstaller, files fly into the Trash | Peak, accent at 1:21.6 |
| 1:28–1:33 | Privacy | Lighter |
| 1:33–1:40 | Free & open source | Final hit, ring out |
