# The Medical promo

A 58-second video cut from one screen recording, assembled in
[Remotion](https://remotion.dev) so the edit is source code rather than a
project file. Made for an Upwork portfolio entry, which caps a project video at
**60 seconds and 100 MB**.

```bash
npm install
node node_modules/ffmpeg-static/install.js   # npm blocks its postinstall
npm run build                                # render, master, thumbnail, check
```

Individual steps: `npm run studio` opens a live preview with a timeline,
`npm run render` writes `out/promo-raw.mp4`, `npm run finish` masters it to
`out/medical-promo.mp4`, `npm run verify` checks it against the limits.

The recording itself is not in git — see **The recording** below.

## What goes where

| | |
|---|---|
| `src/beats.ts` | **the edit.** Which seconds of the recording are used, in what order, how fast they play, and what the caption says |
| `src/Promo.tsx` | strings the beats together with dissolves |
| `src/components/ScreenClip.tsx` | draws one beat of the recording |
| `src/components/Caption.tsx` | the line along the bottom, and the scrim under it |
| `src/components/Cards.tsx` | the opening and closing cards |
| `src/components/Music.tsx` | the music bed |
| `src/components/Backdrop.tsx` | the light wash the cards sit on |
| `src/theme.ts` | colours, sizes, where the caption lives |
| `src/music.ts` | the track and where it starts |
| `tools/` | `finish.sh` masters; `verify.sh` checks; `ff.sh` holds the two ffmpeg paths |
| `public/footage/raw.mp4` | the recording (not in git) |

## The recording

`public/footage/raw.mp4` is the screen recording as it was handed over:
2360x1326 at 60fps, 94 seconds, already finished as a picture. It has its own
backdrop and it zooms towards each click on its own.

**So this project does not crop it, frame it, or move a camera over it.** Each
beat is a reduction to 1920x1080 and nothing else.

One detail is worth knowing. 2360x1326 is 1.7798 against the 1.7778 of 16:9 —
two pixels in a thousand wider than the canvas. Stretching to fit would be
invisible and still wrong; fitting inside would leave a hairline of backdrop
along two edges, which the eye finds before it finds anything else. The clip is
drawn with `objectFit: cover` instead, which takes 1.1 pixels off each side at
1920 wide. Nothing lives out there — the recording's backdrop runs well past
the window on every side.

To rebuild from a new recording, drop it in at that path and re-measure the
beats.

## Changing the edit

Everything is in `src/beats.ts`. A beat is:

```ts
{
  id: 'timeline',
  srcIn: 30.7,        // second in the raw recording
  srcOut: 38.8,
  speed: 1.3,         // 1 is real time
  caption: 'Twenty years on one timeline',
}
```

One optional field: `cutIn: true` reaches the beat with a hard cut instead of a
dissolve, which is what keeps a pair of shots feeling like one continuous run.
It is used only where the two beats are neighbours in the recording as well as
in the video.

**The beats are not in the order they were recorded.** The recording wanders
the way a person demonstrating an app wanders; the video follows the story the
project README tells. Each beat trims the recording on its own, so reordering
this array is free — the only constraint is that a `cutIn` beat has to stay
next to the beat it continues.

Run `npm run studio` while editing: the preview updates as the file is saved.

## Two things that are easy to get wrong

**`trimBefore` counts frames of the composition, not of the source.** The
recording is 60fps and the composition is 30fps, but Remotion turns
`trimBefore` into a timestamp with `trimBefore / fps`, so a second of the
recording is `srcIn * 30`. Using the source frame rate here would double every
cut point.

**A caption must not outlive its own beat.** A dissolve has both clips on
screen at once, so a caption that lingers into one lands on top of the next
caption and the two smear together. `Caption.tsx` arrives after the incoming
dissolve and leaves before the outgoing one, which is what the
`TRANSITION_FRAMES` offsets in it are for.

## Where the captions sit

The recording carries no empty margin of its own to put a line in — the window
runs nearly to the bottom of it. `CAPTION_STYLE` in `src/theme.ts` picks
between the two ways out:

- `'band'` — the picture is held back to `FRAME` and the line sits in the strip
  underneath, in ink rather than white, touching nothing. This is what the
  video uses. Medical is a text-dense app and its window is dark, so a scrim
  across the bottom would have covered the thing the beat was showing; the
  light strip also happens to match the recording's own backdrop, which makes
  the frame read as one composition rather than as a caption laid on top.
- `'overlay'` — the picture fills the canvas and the line sits over its bottom
  edge on a scrim, in white. Thirteen per cent more picture, at the cost of the
  bottom two rows of whatever is on screen.

## Colour

The palette is lifted off the recording rather than invented: its backdrop runs
lavender to blue to mint down the left and fades to a warm white on the right,
and the app's own selection blue is `#34a7fc`. `Backdrop.tsx` redraws that, so
the title card dissolving into the first beat reads as the window arriving on a
desk that was already there. That is the whole difference from the sister
project next door, where the app was cinema and the video was dark to match.

## Sound

The recording is digitally silent — `volumedetect` across the whole file
reports a mean and a peak of -91 dB, because Medical makes no sound and nothing
else was playing. So the music is the entire soundtrack and there is nothing to
duck under. Source and terms are in `MUSIC-LICENSE.txt`.

## Output

| | |
|---|---|
| `out/medical-promo.mp4` | the video: 1920x1080, H.264 + AAC, -16 LUFS, moov at the front |
| `out/thumbnail.png` | 1000x750, the 4:3 shape Upwork wants for a project image |
