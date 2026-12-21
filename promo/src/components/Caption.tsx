import React from 'react';
import {interpolate, spring, useCurrentFrame, useVideoConfig} from 'remotion';
import {TRANSITION_FRAMES} from '../timeline';
import {CANVAS, CAPTION, CAPTION_STYLE, COLORS, SCRIM_HEIGHT} from '../theme';

/**
 * One short line along the bottom of the picture.
 *
 * What is under the line changes from beat to beat: the app window is dark,
 * the backdrop around it is nearly white, and one beat turns the whole window
 * light halfway through. So an 'overlay' caption brings its own darkness with
 * it — a scrim deep enough to hold white text over any of that, and shallow
 * enough that it only touches the bottom edge of the window. A 'band' caption
 * sits below the picture instead, on the backdrop, in ink rather than white;
 * see CAPTION_STYLE in src/theme.ts.
 */
export const Caption: React.FC<{text: string; fontFamily: string}> = ({text, fontFamily}) => {
  const frame = useCurrentFrame();
  const {fps, durationInFrames} = useVideoConfig();

  if (!text) {
    return null;
  }

  // Keep the caption inside its own beat. A dissolve has both clips on screen
  // at once, so a caption that lingers into one lands on top of the next
  // caption and the two smear together. Arriving after the incoming dissolve
  // and leaving before the outgoing one keeps each line to itself.
  const enter = spring({
    frame: frame - TRANSITION_FRAMES,
    fps,
    config: {damping: 200},
    durationInFrames: 16,
  });
  const exit = interpolate(
    frame,
    [durationInFrames - TRANSITION_FRAMES * 2, durationInFrames - TRANSITION_FRAMES],
    [1, 0],
    {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'},
  );
  const opacity = enter * exit;

  const overlay = CAPTION_STYLE === 'overlay';

  return (
    <>
      {overlay ? (
        <div
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: 0,
            height: SCRIM_HEIGHT,
            background: `linear-gradient(to top, ${COLORS.scrim} 0%, rgba(8,10,16,0.58) 46%, rgba(8,10,16,0) 100%)`,
            opacity,
          }}
        />
      ) : null}
      <div
        style={{
          position: 'absolute',
          left: CAPTION.left,
          bottom: CAPTION.bottom,
          width: CANVAS.width - CAPTION.left * 2,
          display: 'flex',
          alignItems: 'center',
          gap: 22,
          opacity,
          transform: `translateY(${(1 - enter) * 14}px)`,
        }}
      >
        <div
          style={{
            width: 10,
            height: 10,
            borderRadius: 5,
            backgroundColor: overlay ? COLORS.accentOnFilm : COLORS.accent,
            flexShrink: 0,
          }}
        />
        <span
          style={{
            fontFamily,
            fontSize: CAPTION.size,
            fontWeight: 600,
            letterSpacing: -0.6,
            color: overlay ? COLORS.text : COLORS.ink,
            whiteSpace: 'nowrap',
          }}
        >
          {text}
        </span>
      </div>
    </>
  );
};
