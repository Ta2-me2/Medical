/**
 * The background track.
 *
 * "Documentary Ambient" by AvelineMusic, from Pixabay — commercial use
 * allowed, no attribution required. See MUSIC-LICENSE.txt.
 *
 * The track runs 2:48 and opens on its own fade-up from silence: -49 dB at
 * zero, climbing to -21 dB by 3.0s, and then the full arrangement lands in one
 * 8 dB step at exactly 4.0s. Starting half a second in puts that landing on
 * frame 105 — the frame the title card hands over to the app — so the opening
 * card rides the build and the first beat arrives on the drop. Everything
 * after that is the track's steady middle, which runs well past the end of the
 * video.
 *
 * The recording is digitally silent — `volumedetect` across the whole file
 * reports a mean and a peak of -91 dB, because Medical makes no sound and
 * nothing else was playing. So unlike the sister project next door there is
 * nothing here to duck under and no second source to balance against: the
 * music is the entire soundtrack, and it runs at one level throughout.
 *
 * Set MUSIC_FILE to null to render silent.
 */
export const MUSIC_FILE: string | null = 'music/documentary-ambient.mp3';

/** Seconds to skip at the head of the track. */
export const MUSIC_START = 0.5;

/**
 * Seconds of fade at each end. The fade in is short because the track already
 * arrives from silence — this is only here to stop the first sample clicking.
 */
export const MUSIC_FADE = {in: 0.3, out: 2.0} as const;

/** Before the final loudness pass; the mastering happens in tools/finish.sh. */
export const MUSIC_GAIN = 0.62;
