import React from 'react';
import {Audio, interpolate, staticFile, useCurrentFrame, useVideoConfig} from 'remotion';
import {MUSIC_FADE, MUSIC_FILE, MUSIC_GAIN, MUSIC_START} from '../music';

/**
 * The music bed: faded in under the title card and out under the end card,
 * and otherwise left alone. The recording has no sound of its own, so there is
 * nothing to duck for — see src/music.ts.
 */
export const Music: React.FC = () => {
  const frame = useCurrentFrame();
  const {fps, durationInFrames} = useVideoConfig();

  if (!MUSIC_FILE) {
    return null;
  }

  const fadeIn = MUSIC_FADE.in * fps;
  const fadeOut = MUSIC_FADE.out * fps;
  const envelope = interpolate(
    frame,
    [0, fadeIn, durationInFrames - fadeOut, durationInFrames],
    [0, 1, 1, 0],
    {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'},
  );

  return (
    <Audio
      src={staticFile(MUSIC_FILE)}
      trimBefore={Math.round(MUSIC_START * fps)}
      volume={MUSIC_GAIN * envelope}
    />
  );
};
