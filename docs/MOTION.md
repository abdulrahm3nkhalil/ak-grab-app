# AK Grab motion spec

One scale for the whole app. Every animation in the code cites a token from this file; there are no
durations written inline anywhere else. The tokens themselves live in
`app/src/main/java/com/ak/grab/util/AkMotion.kt`, so the spec and the code cannot drift apart: this
file explains and constrains them, the object holds the values.

## The rules

1. **Nothing on the path between a tap and its result.** The tap is instant. Motion happens after it
   or around it. If an animation delays the person using the app, it does not ship.
2. **Under 200ms for anything that moves a thing into place.** The only longer motion is the
   empty-library loop, which is continuous rather than a transition, and the ring, which is a
   progress indicator and stops when the download does.
3. **No bounce, no overshoot, no ripple.** Nothing passes its target and comes back. The pixel face
   is mechanical, not springy.
4. **One animation at a time, per element.** A new animation replaces the one in flight rather than
   stacking on it. A row that is already moving does not get a second motion on the same property.
5. **Motion says something real.** A bar moves because the number moved; a check stamps because the
   download finished. Nothing moves to look busy.
6. **Every animation is reversible or terminal.** It ends either back where it started (a press) or
   in a state that stays (a stamp), never in a half-way pose.

## The scale

| Token | Value | Curve | Used for |
| --- | --- | --- | --- |
| `SCREEN` | 180ms | `HARD` | a screen arriving or leaving |
| `SHEET` | 160ms | `HARD` | a sheet rising from the bottom |
| `PRESS` | 90ms | `STEP` | a button or card pressing in, whole view |
| `ROW_IN` | 140ms | `HARD` | a row arriving in the queue |
| `ROW_OUT` | 140ms | `HARD` | a row collapsing away |
| `STAMP` | 150ms | `HARD` | the completion check pressing onto a finished row |
| `SHAKE` | 180ms | `SHAKE_CURVE` | a failed row shaking once, then still |
| `ARMED` | 160ms | `HARD` | the download button flashing once when a link arms it |
| `TAB` | 150ms | `HARD` | the tab indicator sliding between tabs |
| `HEADER_SHRINK` | 160ms | `HARD` | the library header shrinking as the list scrolls |
| `SPLASH_BLOCK` | 70ms | `STEP` | one block of the launch logo being typed in |
| `EMPTY_LOOP` | 1400ms | `STEP` | the empty-library loop, the only continuous animation |
| `PROGRESS_STEPS` | 10 | - | how often a progress bar is allowed to move |

## The curves

- `HARD` - `DecelerateInterpolator(1.6f)`. Starts at speed, settles. Used for everything that moves
  a thing into place. Fast enough to read as a snap, not as a slide.
- `STEP` - `LinearInterpolator`. No easing at all, for the pixel-face moves and for anything that
  should land as a single step: the logo build, the button press, progress.
- `SHAKE_CURVE` - `DecelerateInterpolator(1.2f)`. One pass out and back for a failure.

## Distances and scales

- Press: the whole card moves, not just its label - scale 0.97, or 1dp of travel, never both.
- Stamp: the check arrives at 1.35 scale and presses to 1.0. It never goes below 1.0.
- Sheet and screen: translation only, full distance, no fade under 100ms.
- Progress: width only. The bar's height and colour do not change while it fills.

## What this covers

Screens and sheets, list and row entrance and exit, tab switching, button press and release, format
card selection, the queue row appearing and its bar advancing, the completion stamp, the header
ring, the logo build, the empty-library loop, and inline status changes. An interactive element with
no motion at all is a gap; one whose motion does not match a token here is a defect.

## Honest limits

- The recording the proof is taken from runs at 30fps and drops frames. Durations are measured from
  the device's own clock or from logcat timestamps, never from the video.
- `EMPTY_LOOP` is longer than 200ms by design. It is the only exception and it is not a transition.

## Where the tokens are used now

Every duration in the app comes from `AkMotion`; there are no inline millisecond values left in the
Kotlin sources. The ones that were over the 200ms rule were cut to it, not kept and excused:

| Where | Was | Is |
| --- | --- | --- |
| `MainActivity` hide/show of the bottom navigation and the rail (5 sites) | 300ms inline | `SCREEN` (180ms) |
| `LyricsBottomSheetDialog` row fade and scale | 250ms inline | `SCREEN` (180ms) |
| `ActiveQueuedDownloadsFragment` sheet fade-in | 180ms inline | `SCREEN` (180ms) |
| `QueuedDownloadsFragment` drag press (2 sites) | 100ms inline | `PRESS` (90ms) |
| `YoutubePlayerClientFragment` press (2 sites) | 100ms inline | `PRESS` (90ms) |
| `Extensions.popup()` scale on a tapped view | 300ms inline | `SCREEN` (180ms) |

The motion pass still owes the proof: one recording of the app running, frames at the key beats of
each animation, and a table of each animation against its token and its measured duration on the
device clock.

### Progress moves in steps

`AkMotion.steppedProgress` rounds a progress value down to the ten-step scale the bar is allowed to
show, and the three places that draw a download's progress set the bar to that step without the
indicator's own glide. A bar that moves on every engine tick is a glide, and the number beside it
moves in whole steps: now both do, and they agree.

### The mark is typed in, block by block

`AkBlockMark` draws `ak_mark` as the pixel grid it is: 14 by 10 blocks, painted left to right and
top to bottom, each block only where the mark has ink. The whole build is one `SCREEN` (180ms) - the
blocks are staggered inside that time, because 140 blocks at `SPLASH_BLOCK` each would be seven
seconds of somebody waiting for a logo. It runs once, ends in the finished mark and stays there.

The welcome intro's `ImageView` is replaced by it, at the same size and position, so the mark's
static frame is unchanged.

### The empty library walks a block of light through its mark

The empty state used to be the upstream sad face: an illustration of nothing to show. It is now the
app's own mark, `AkEmptyMark`, with one block of light travelling its inked cells once per
`EMPTY_LOOP` (1400ms). The mark's cells are read by `AkMarkGrid`, the same grid `AkBlockMark` types
in on the welcome screen, so the two cannot drift into two different shapes.

This is the app's only continuous animation, and the rule that comes with it is enforced in the
view, not by the screens that use it: the loop starts only when the mark is attached, `VISIBLE` and
in a `VISIBLE` window, and stops on `onDetachedFromWindow`, on a hidden window and on being hidden.
It logs `AKEMPTY on` and `AKEMPTY off` at those two edges, because "it looks animated" is not
something a test can read.

The empty state also says what to do there - "Paste a link, or share one from another app to start."
- on the Library and the Downloads tabs, where a person can act on it. On the screens that reuse
the same layout for a search that found nothing (cookies, logs, templates) the hint stays hidden,
because pasting a link is not the way out of those.

The smoke run photographs the Library tab on a fresh install and reads the pixels: the frame has to
contain the mark's dim ink and the walker's accent, which the upstream face did not, and the log has
to show the loop starting on that tab and stopping when the next tab is tapped.
