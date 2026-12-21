/**
 * One place for every colour, size and duration the promo uses.
 *
 * The palette is taken from the recording itself. Its backdrop runs from
 * lavender through blue to mint down the left side and fades to a warm white
 * on the right (#8f73af, #4b7797, #fcfaf9 sampled off frame 11.5s), and the
 * app's own selection blue is #34a7fc. The cards reuse all of it, so a card
 * dissolving into the picture reads as the same room rather than a cut to
 * somewhere else. That is the whole reason this file is light where the
 * sister project next door is dark: there the app was cinema, here it is a
 * bright Mac window on a bright desk.
 */

export const FPS = 30;

export const CANVAS = {width: 1920, height: 1080} as const;

/**
 * Where the caption lives.
 *
 *   'band'    — the recording is held back from the bottom of the canvas and
 *               the line sits in the empty strip underneath, in ink, touching
 *               nothing. This is what the video uses: Medical is text-dense
 *               and its window is dark, so a scrim would have covered the very
 *               thing the beat was showing.
 *   'overlay' — the recording fills the canvas and the line sits over its
 *               bottom edge, on a scrim that darkens just enough to read on.
 *
 * The recording already carries its own backdrop and its own zoom-on-click, so
 * nothing in this project crops or moves it; this is the only choice that
 * changes its geometry.
 */
export const CAPTION_STYLE: 'overlay' | 'band' = 'band';

/**
 * The rectangle the recording is drawn into when CAPTION_STYLE is 'band'.
 * Exactly 16:9, so the picture is reduced and never stretched.
 */
export const FRAME = {
  width: 1664,
  height: 936,
  /** Pixels the recording is nudged up from the canvas centre. */
  offsetY: -58,
  radius: 16,
} as const;

/** Height of the scrim that carries an 'overlay' caption. */
export const SCRIM_HEIGHT = 290;

/** Where a caption sits, measured from the left and bottom of the canvas. */
export const CAPTION = {
  left: 112,
  /** Distance from the canvas bottom to the middle of the line. */
  bottom: 70,
  size: 44,
} as const;

export const COLORS = {
  /** The card background, in the order the recording's own backdrop runs. */
  backdropFrom: '#f7f3fb',
  backdropMid: '#eef3fb',
  backdropTo: '#fcfaf9',
  /** The lavender-to-mint wash that hangs down the left of every frame. */
  washPurple: 'rgba(143, 115, 175, 0.30)',
  washBlue: 'rgba(75, 119, 151, 0.22)',
  washMint: 'rgba(96, 199, 190, 0.20)',
  accent: '#1478e6',
  /** Text on a card: near-black with a trace of the backdrop's blue in it. */
  ink: '#14161f',
  inkDim: 'rgba(20, 22, 31, 0.56)',
  /** Text on the picture, which is mostly a dark app window. */
  text: '#ffffff',
  textDim: 'rgba(255, 255, 255, 0.60)',
  /** Caption accent on the picture — lighter, to hold up over the scrim. */
  accentOnFilm: '#5cb4ff',
  scrim: 'rgba(8, 10, 16, 0.86)',
} as const;

export const STACK = 'SwiftUI · Swift 6 · macOS 26';
