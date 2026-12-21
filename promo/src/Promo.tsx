import React from 'react';
import {AbsoluteFill} from 'remotion';
import {linearTiming, TransitionSeries} from '@remotion/transitions';
import {fade} from '@remotion/transitions/fade';
import {BEATS} from './beats';
import {FONT} from './font';
import {Backdrop} from './components/Backdrop';
import {Caption} from './components/Caption';
import {EndCard, TitleCard} from './components/Cards';
import {Music} from './components/Music';
import {ScreenClip} from './components/ScreenClip';
import {beatFrames, END_FRAMES, TITLE_FRAMES, TRANSITION_FRAMES} from './timeline';

const dissolve = (
  <TransitionSeries.Transition
    presentation={fade()}
    timing={linearTiming({durationInFrames: TRANSITION_FRAMES})}
  />
);

export const Promo: React.FC = () => {
  const children: React.ReactNode[] = [];

  children.push(
    <TransitionSeries.Sequence key="title" durationInFrames={TITLE_FRAMES}>
      <TitleCard fontFamily={FONT} />
    </TransitionSeries.Sequence>,
  );

  BEATS.forEach((beat, i) => {
    // A hard cut where the beats run on from each other in the recording too.
    if (!beat.cutIn) {
      children.push(React.cloneElement(dissolve, {key: `t-${beat.id}`}));
    }
    children.push(
      <TransitionSeries.Sequence key={beat.id} durationInFrames={beatFrames(i)}>
        <ScreenClip beat={beat} />
        <Caption text={beat.caption} fontFamily={FONT} />
      </TransitionSeries.Sequence>,
    );
  });

  children.push(React.cloneElement(dissolve, {key: 't-end'}));
  children.push(
    <TransitionSeries.Sequence key="end" durationInFrames={END_FRAMES}>
      <EndCard fontFamily={FONT} />
    </TransitionSeries.Sequence>,
  );

  return (
    <AbsoluteFill>
      <Backdrop />
      <TransitionSeries>{children}</TransitionSeries>
      <Music />
    </AbsoluteFill>
  );
};
