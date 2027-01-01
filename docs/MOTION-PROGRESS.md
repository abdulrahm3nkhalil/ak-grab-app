# The fifteen animations: where each one stands

The list is the one he approved on 30 December, in the order he approved it: the twelve that fit
comfortably first, then the three that carry risk. Each line says what is in the code today and what
is still owed, and the owed part is always the same thing: a recorded clip from a run, because motion
is judged by watching it, not by reading a still.

A token that exists in `AkMotion` but is referenced nowhere is not an animation. That is how the "not
built" lines below were established: a search of `app/src/main` for each token, not an impression.

| # | Animation | Token | In the code today | Owed |
| --- | --- | --- | --- | --- |
| 1 | The ring settles on completion | `STAMP` | built: the notification's ring is the one he meant, and at 100 the arc closes and the check is drawn on it (`NotificationCardArt.progress` returns the finished ring at 100, so the last progress frame already says done; the finished card's large icon gets the same check through `ak_check_accent`). The movement is the worker's ten-percent steps, which is the most a RemoteViews can do | frames of the steps and the finished card, from the new smoke case that photographs the ring across a slow download |
| 2 | The storage row collapses on delete | `ROW_OUT` | built today (`StorageFragment` gives the list a `DefaultItemAnimator` with `ROW_OUT` for a removal and `ROW_IN` for the rows moving up, so the gap closes instead of the row blinking out) | a clip of a delete |
| 3 | The tab icon flips like a pixel block | `TAB` | built (`MainActivity.kt:683-685`, `TAB_STEPS` with `TAB_STEP_MS`) | a clip |
| 4 | A failure blinks once in yellow | `SHAKE` | built today (`AkMotion.blinkStrokeOnce`, called from `GenericDownloadAdapter` the first time a failed row is drawn; the ids that have already blinked are kept, so scrolling past a failure does not make it flash again) | a clip of a failed row arriving |
| 5 | The ring's spin stops as the first format row lands | - | built (`DownloadBottomSheetDialog.kt:1000-1010`; `AkSpinRing.setSpinning`) | a clip |
| 6 | The notification percentage ticks in whole steps | `PROGRESS_STEPS` | built (`WorkerEventBus.kt:18`, `AkMotion.steppedProgress`, and the three bars that draw progress) | a clip |
| 7 | The storage total counts up in 180ms | `SCREEN` | built today (`StorageFragment.countTotalTo`, a `ValueAnimator` over `SCREEN` with `STEP`, from the number on screen to the new one; the first value is written without motion) | a clip of a delete making the total move |
| 8 | A pressed queue row lifts 1dp and settles | `PRESS` | built today (`AkMotion.liftOnPress`, on the queue row's own content view so the click and the long press stay where they were; the row moves, not its label) | a clip of a held row |
| 9 | Library thumbnails fade in as they arrive | `SCREEN` | built today (`Extensions.loadThumbnail` and its blurry twin: the image starts invisible and comes in over `SCREEN` when Picasso reports the bytes are there; a failed load is simply opaque) | a clip of a library row whose thumbnail lands late |
| 10 | The More list row's arrow nudges 2dp on press | `PRESS` | built today (`AkMotion.nudgeOnPress`, wired into both sheets that draw that row - More options and File name; the row itself does not move and the click still belongs to the row) | a clip of a held row |
| 11 | The onboarding dots travel between pages | `TAB` | built (`ui/welcome/AkDots.kt:60-61`, pill centre interpolated over `TAB` with `HARD`) | a clip |
| 12 | Settings search results stagger in | `ROW_IN` | built today (`SettingsSearchAdapter.staggerIn`: each visible row rises 4dp into place a step after the one above it, and the steps share the gap between `ROW_IN` and `SCREEN` so the whole cascade finishes inside one `SCREEN`) | a clip of a search being typed |
| 13 | The queue row snaps full then slides out with its "Saved to" line (at risk) | `ROW_OUT` | built today (`HomeFragment`: at 100 the check stamps as before, the row's meta line becomes "Saved to <the destination the footer names>", and after the hold the row slides out over its own width in `ROW_OUT` before the list closes the gap) | a clip, and a run proving the removal path still agrees with the worker |
| 14 | The optimistic row at zero percent (at risk) | `ROW_IN` | built (`ui/home/AkPendingRow.kt` holds the press's item before any database row exists, and `HomeFragment.renderPendingRow` draws it at zero percent with "Starting" under the title and `ROW_IN` as it arrives; it goes the moment a real row with the same link lands, the moment the queue refuses the link, and at `LIFETIME_MS` as a backstop, so it can never outlive what it claims) | a clip of both halves: the row one second after the press, and the row gone after a refusal |
| 15 | The panel's video and audio groups open with a height animation (at risk) | `SHEET` | built today (`DownloadBottomSheetDialog`: a second tap on the group that is already open closes it, a tap on a closed one opens it and makes it active, and the height moves over `SHEET` in both directions instead of the formats appearing under the finger) | a clip of opening and closing a group, and proof the sheet's drag still behaves |

## What exists beyond the fifteen

Two animations are built and were not on his list: the welcome mark typing itself in block by block
(`widget/AkBlockMark.kt`, one `SCREEN` for the whole build) and the empty-library loop
(`widget/AkEmptyMark.kt`, the app's only continuous motion, `EMPTY_LOOP`). They are named here so the
count is not confused: fifteen asked for, two extra that were already there.

## The order the work goes in

The twelve that fit first, then the three at risk in the order he was told: the queue row's exit,
the optimistic row, the panel's height animation. If Saturday afternoon comes up short, the ones that
drop are named from that end of the list rather than thinning every one of them.

## What a clip has to show

A recording of the emulator while the case runs, trimmed to the animation, with the device clock
visible in the run's own log so the duration can be read from logcat rather than from the video
frames, which drop. A clip that shows the finished state without the movement proves nothing.

## The optimistic row

It was the last of the fifteen and it waited behind the queue question, because a row that shows a
download the worker then refuses is exactly the lie the refusal case exists to prevent, and the queue
is where refusals are decided.

How it is built: the panel's DOWNLOAD press publishes the item it is about to queue to
`ui/home/AkPendingRow.kt` before the database row exists, and the home queue draws one provisional row
from it at zero percent, marked as starting. The provisional row is taken down the moment a real row
with the same URL arrives, when the queue refuses the link (a message or a duplicate comes back), and
when the engine is not ready to start it at all. If none of those arrive inside the window it is taken
down too, so the row never outlives the truth it was standing in for.

How it will be proven, both halves: one frame a second after the press showing the row at zero, and
one after the refusal showing the row gone and the queue honest about it. A clip of the happy path
alone is not proof of this animation; the refusal is the part he asked for.
