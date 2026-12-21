import {loadFont} from '@remotion/google-fonts/Inter';

/**
 * Only the three weights and the one subset this video actually uses. Loading
 * all of Inter costs over a hundred network requests per render tab.
 */
const {fontFamily} = loadFont('normal', {
  weights: ['500', '600', '700'],
  subsets: ['latin'],
});

export const FONT = fontFamily;
