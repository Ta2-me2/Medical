import {BEATS, CARD_SECONDS, TRANSITION_SECONDS} from './beats';
import {FPS} from './theme';

export const secondsToFrames = (seconds: number) => Math.round(seconds * FPS);

/** Composition frames each beat occupies, after its speed-up. */
export const beatFrames = (index: number) => {
  const beat = BEATS[index];
  return secondsToFrames((beat.srcOut - beat.srcIn) / beat.speed);
};

export const TITLE_FRAMES = secondsToFrames(CARD_SECONDS.title);
export const END_FRAMES = secondsToFrames(CARD_SECONDS.end);
export const TRANSITION_FRAMES = secondsToFrames(TRANSITION_SECONDS);

/**
 * Where every beat lands on the finished timeline.
 *
 * A TransitionSeries overlaps the clips it joins, so each dissolve pulls
 * everything after it back by its own length. Walking the series the way
 * Remotion lays it out is the only way to know, from outside the series, how
 * long the whole thing actually is. Beats marked `cutIn` are reached by a hard
 * cut and overlap nothing.
 */
export const beatRanges = () => {
  const ranges: {from: number; to: number}[] = [];
  let cursor = TITLE_FRAMES;
  BEATS.forEach((beat, i) => {
    if (!beat.cutIn) {
      cursor -= TRANSITION_FRAMES;
    }
    ranges.push({from: cursor, to: cursor + beatFrames(i)});
    cursor += beatFrames(i);
  });
  return ranges;
};

/** Total length of the promo: the sum of the parts minus every overlap. */
export const totalFrames = () => {
  const last = beatRanges()[BEATS.length - 1];
  return last.to - TRANSITION_FRAMES + END_FRAMES;
};
