import React from 'react';
import {AbsoluteFill} from 'remotion';
import {COLORS} from '../theme';

/**
 * What the cards sit on, and what shows around the picture in 'band' mode.
 *
 * This is a redraw of the backdrop already inside the recording: a warm white
 * that picks up lavender at the top left, blue down the left edge and a little
 * mint at the bottom. Matching it is the point — the title card dissolving
 * into the first beat should look like the window arriving on a desk that was
 * already there, not like two different videos joined.
 */
export const Backdrop: React.FC<{children?: React.ReactNode}> = ({children}) => {
  return (
    <AbsoluteFill
      style={{
        background: `linear-gradient(118deg, ${COLORS.backdropFrom} 0%, ${COLORS.backdropMid} 38%, ${COLORS.backdropTo} 100%)`,
      }}
    >
      <AbsoluteFill
        style={{
          background: `radial-gradient(58% 54% at 2% 6%, ${COLORS.washPurple} 0%, rgba(0,0,0,0) 100%)`,
        }}
      />
      <AbsoluteFill
        style={{
          background: `radial-gradient(44% 46% at 0% 52%, ${COLORS.washBlue} 0%, rgba(0,0,0,0) 100%)`,
        }}
      />
      <AbsoluteFill
        style={{
          background: `radial-gradient(40% 42% at 6% 100%, ${COLORS.washMint} 0%, rgba(0,0,0,0) 100%)`,
        }}
      />
      {children}
    </AbsoluteFill>
  );
};
