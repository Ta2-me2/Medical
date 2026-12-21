import React from 'react';
import {OffthreadVideo, staticFile, useVideoConfig} from 'remotion';
import {type Beat} from '../beats';
import {CANVAS, CAPTION_STYLE, FRAME} from '../theme';

/**
 * One beat of the recording.
 *
 * The recording arrived already finished as a picture: it carries its own
 * backdrop and it zooms towards each click on its own. So there is no crop and
 * no camera here — the clip is simply drawn at the size the caption style
 * leaves for it, which is the whole canvas unless a band is wanted.
 *
 * The one judgement call is the shape. The recording is 2360x1326, which is
 * 1.7798 against the 1.7778 of 16:9 — two pixels in a thousand wider than the
 * canvas. Stretching to fit would be invisible and still wrong, and fitting
 * inside would put a hairline of backdrop along two edges that the eye finds
 * before it finds anything else. `objectFit: cover` instead takes 1.1 pixels
 * off each side at 1920 wide. Nothing lives out there: the recording's own
 * backdrop runs well past the window on every side.
 *
 * `trimBefore` counts frames of THIS composition, not of the 60fps source:
 * Remotion turns it into a timestamp with `trimBefore / fps` seconds. So a
 * second in the recording is simply `srcIn * fps`, whatever the source's own
 * frame rate happens to be.
 */
export const ScreenClip: React.FC<{beat: Beat}> = ({beat}) => {
  const {fps} = useVideoConfig();
  const banded = CAPTION_STYLE === 'band';

  const box: React.CSSProperties = banded
    ? {
        position: 'absolute',
        left: (CANVAS.width - FRAME.width) / 2,
        top: (CANVAS.height - FRAME.height) / 2 + FRAME.offsetY,
        width: FRAME.width,
        height: FRAME.height,
        borderRadius: FRAME.radius,
        overflow: 'hidden',
      }
    : {position: 'absolute', inset: 0, overflow: 'hidden'};

  return (
    <div style={box}>
      <OffthreadVideo
        src={staticFile('footage/raw.mp4')}
        trimBefore={Math.round(beat.srcIn * fps)}
        playbackRate={beat.speed}
        muted
        style={{
          width: '100%',
          height: '100%',
          display: 'block',
          objectFit: 'cover',
        }}
      />
    </div>
  );
};
