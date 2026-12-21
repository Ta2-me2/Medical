import React from 'react';
import {AbsoluteFill} from 'remotion';
import {FONT} from './font';
import {COLORS, STACK} from './theme';
import {Backdrop} from './components/Backdrop';

/**
 * The still that goes beside the video on Upwork. Their portfolio images want
 * 4:3 at 1000x750, which is a different shape from the video, so it is laid
 * out on its own rather than grabbed from a frame.
 */
export const Thumbnail: React.FC = () => {
  return (
    <AbsoluteFill>
      <Backdrop />
      <AbsoluteFill
        style={{
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          justifyContent: 'center',
          gap: 18,
        }}
      >
        <span
          style={{
            fontFamily: FONT,
            fontSize: 92,
            fontWeight: 700,
            letterSpacing: -3.2,
            color: COLORS.ink,
          }}
        >
          Medical
        </span>
        <span
          style={{
            fontFamily: FONT,
            fontSize: 27,
            fontWeight: 500,
            color: COLORS.inkDim,
            textAlign: 'center',
            maxWidth: 820,
            lineHeight: 1.35,
          }}
        >
          Your medical history. In your hands.
        </span>
        <span
          style={{
            fontFamily: FONT,
            fontSize: 15,
            fontWeight: 600,
            letterSpacing: 2.4,
            color: COLORS.accent,
            marginTop: 10,
          }}
        >
          {STACK.toUpperCase()}
        </span>
      </AbsoluteFill>
    </AbsoluteFill>
  );
};
