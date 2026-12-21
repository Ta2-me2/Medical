import React from 'react';
import {Composition, Still} from 'remotion';
import {CANVAS, FPS} from './theme';
import {Promo} from './Promo';
import {Thumbnail} from './Thumbnail';
import {totalFrames} from './timeline';

export const Root: React.FC = () => {
  return (
    <>
      <Composition
        id="Promo"
        component={Promo}
        durationInFrames={totalFrames()}
        fps={FPS}
        width={CANVAS.width}
        height={CANVAS.height}
      />
      <Still id="Thumbnail" component={Thumbnail} width={1000} height={750} />
    </>
  );
};
