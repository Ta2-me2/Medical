import React from 'react';
import {interpolate, spring, useCurrentFrame, useVideoConfig} from 'remotion';
import {COLORS, STACK} from '../theme';

const Wordmark: React.FC<{fontFamily: string; size: number; progress: number}> = ({
  fontFamily,
  size,
  progress,
}) => (
  <span
    style={{
      fontFamily,
      fontSize: size,
      fontWeight: 700,
      letterSpacing: -size * 0.035,
      color: COLORS.ink,
      transform: `translateY(${(1 - progress) * 18}px)`,
      opacity: progress,
    }}
  >
    Medical
  </span>
);

const Line: React.FC<{
  fontFamily: string;
  children: React.ReactNode;
  size: number;
  colour: string;
  progress: number;
  weight?: number;
  tracking?: number;
}> = ({fontFamily, children, size, colour, progress, weight = 500, tracking = 0}) => (
  <span
    style={{
      fontFamily,
      fontSize: size,
      fontWeight: weight,
      letterSpacing: tracking,
      color: colour,
      transform: `translateY(${(1 - progress) * 14}px)`,
      opacity: progress,
    }}
  >
    {children}
  </span>
);

/** Opening card: the name, what it is, and what it was built with. */
export const TitleCard: React.FC<{fontFamily: string}> = ({fontFamily}) => {
  const frame = useCurrentFrame();
  const {fps, durationInFrames} = useVideoConfig();

  const step = (delay: number) =>
    spring({frame: frame - delay, fps, config: {damping: 200}, durationInFrames: 20});
  const fadeOut = interpolate(frame, [durationInFrames - 12, durationInFrames], [1, 0], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
  });

  return (
    <div
      style={{
        position: 'absolute',
        inset: 0,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 26,
        opacity: fadeOut,
      }}
    >
      <Wordmark fontFamily={fontFamily} size={148} progress={step(0)} />
      <Line fontFamily={fontFamily} size={40} colour={COLORS.inkDim} progress={step(6)}>
        Your medical history. In your hands.
      </Line>
      <Line
        fontFamily={fontFamily}
        size={24}
        colour={COLORS.accent}
        progress={step(14)}
        weight={600}
        tracking={3.4}
      >
        {STACK.toUpperCase()}
      </Line>
    </div>
  );
};

/** Closing card. No links and no contact details: Upwork does not allow them. */
export const EndCard: React.FC<{fontFamily: string}> = ({fontFamily}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();

  const step = (delay: number) =>
    spring({frame: frame - delay, fps, config: {damping: 200}, durationInFrames: 22});

  return (
    <div
      style={{
        position: 'absolute',
        inset: 0,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 26,
      }}
    >
      <Wordmark fontFamily={fontFamily} size={128} progress={step(0)} />
      <Line fontFamily={fontFamily} size={34} colour={COLORS.inkDim} progress={step(8)}>
        No account, no cloud. A folder of files you own.
      </Line>
      <Line
        fontFamily={fontFamily}
        size={24}
        colour={COLORS.accent}
        progress={step(16)}
        weight={600}
        tracking={3.4}
      >
        {STACK.toUpperCase()}
      </Line>
    </div>
  );
};
