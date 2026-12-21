/**
 * The edit, as data.
 *
 * Change a number here and the video changes — nothing else needs touching.
 * `srcIn` and `srcOut` are seconds in public/footage/raw.mp4, the screen
 * recording as it was handed over: 2360x1326 at 60fps, already carrying its
 * own backdrop and its own zoom-on-click. Nothing in this project crops it,
 * frames it or moves the camera; that work is already in the picture.
 *
 * The beats are not in the order they were recorded. The recording wanders
 * the way a person demonstrating an app wanders; the video tells the story
 * the README tells — what needs attention, who you are, your history, the
 * paperwork, the cupboard, the handover. Each beat trims the recording on its
 * own, so the order here is free.
 *
 * `speed` above 1 compresses a stretch so the beat spends its time on the
 * thing worth seeing rather than on the mouse travelling there. Anything with
 * small type on screen stays at or near 1: this app is mostly text, and text
 * that goes past faster than it can be read is just texture.
 */

export type Beat = {
  id: string;
  /** Second the clip starts in the raw recording. */
  srcIn: number;
  /** Second the clip ends in the raw recording. */
  srcOut: number;
  /** 1 is real time. 2 plays the stretch twice as fast. */
  speed: number;
  /** At most six words — this sits over the picture. */
  caption: string;
  /**
   * Hard cut into this beat instead of a dissolve. Used only where the two
   * beats are next to each other in the recording as well as in the video, so
   * the cut reads as one continuous run rather than as a jump.
   */
  cutIn?: true;
};

export const BEATS: Beat[] = [
  {
    id: 'dashboard',
    // The first second of the recording is the window settling into place and
    // the second is the cursor already leaving. 10.2 is the next time the
    // dashboard is on screen whole and still.
    srcIn: 10.2,
    srcOut: 13.6,
    speed: 1.0,
    caption: 'What needs attention, first thing',
  },
  {
    id: 'profile',
    srcIn: 2.3,
    srcOut: 5.8,
    speed: 1.0,
    caption: 'Blood type, allergies, alerts',
  },
  {
    id: 'profile-edit',
    // Runs straight on from the beat above in the recording too, so a hard cut
    // keeps the sheet feeling like it opened rather than like a new scene.
    // Starts at 6.9: the sheet is still mid-zoom before that and the field
    // labels have not resolved.
    srcIn: 6.9,
    srcOut: 9.3,
    speed: 1.0,
    cutIn: true,
    caption: 'Everything a doctor asks first',
  },
  {
    id: 'search',
    // The field is clicked at 14.2 and the results for "Medi" land at 16.1.
    // Beginning before the typing is what makes the result list read as an
    // answer to something.
    srcIn: 14.2,
    srcOut: 18.0,
    speed: 1.0,
    caption: 'Search the whole archive',
  },
  {
    id: 'timeline',
    // The long one: the year rail is walked from 2026 down to 2004 and the
    // records change under it. Compressed, because the movement carries this
    // beat and the individual entries are read again later.
    srcIn: 30.7,
    srcOut: 38.8,
    speed: 1.3,
    caption: 'Twenty years on one timeline',
  },
  {
    id: 'inbox',
    // Follows the timeline in the recording as well, so it is a hard cut.
    // Not Processed, Used, Archived, All are each clicked inside this stretch.
    srcIn: 39.2,
    srcOut: 45.8,
    speed: 1.25,
    cutIn: true,
    caption: 'Import now, file at your pace',
  },
  {
    id: 'new-record',
    // Choosing the document, then the form behind it. Stops at 27.3, before
    // the sheet is dismissed: the video does not need to watch it close.
    srcIn: 21.4,
    srcOut: 27.3,
    speed: 1.25,
    caption: 'A document becomes a record',
  },
  {
    id: 'documents',
    srcIn: 48.7,
    srcOut: 54.2,
    speed: 1.2,
    caption: 'Every file, as a wall of pages',
  },
  {
    id: 'original',
    // The scan opened full height, with the list of records citing it down the
    // right. This is the claim the README makes about originals, and it is the
    // one beat where the picture argues it by itself.
    srcIn: 64.2,
    srcOut: 68.8,
    speed: 1.1,
    caption: 'Originals kept exactly as scanned',
  },
  {
    id: 'vaccinations',
    srcIn: 54.9,
    srcOut: 60.0,
    speed: 1.15,
    caption: 'Doses, batches, the next booster',
  },
  {
    id: 'first-aid',
    srcIn: 72.9,
    srcOut: 77.2,
    speed: 1.1,
    caption: 'What expired, what is missing',
  },
  {
    id: 'export',
    // Next to the First Aid Kit in the recording too. Carries through to the
    // save sheet, so the beat ends on a file rather than on a button.
    srcIn: 78.3,
    srcOut: 83.2,
    speed: 1.15,
    cutIn: true,
    caption: 'A report your doctor can read',
  },
  {
    id: 'appearance',
    // The light theme is on screen from 87.9 to 89.4 — the click that turns it
    // on and the click that turns it back are both inside this beat, so it
    // runs at real time or the switch stops reading as a switch.
    srcIn: 86.2,
    srcOut: 90.2,
    speed: 1.0,
    caption: 'Light, dark, or system',
  },
];

/** Title and end card, in seconds. */
export const CARD_SECONDS = {title: 3.5, end: 4.5} as const;

/** How long one beat dissolves into the next, in seconds. */
export const TRANSITION_SECONDS = 0.4;
