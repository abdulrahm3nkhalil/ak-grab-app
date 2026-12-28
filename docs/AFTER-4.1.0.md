# Questions for 4.1.0 or later

Not defects. Each one is a product question the app raises by working as designed, recorded with the
evidence that raised it and the shapes it could take. None of them is decided here.

## With one download slot, what is queued behind the running item is invisible

Observed while running the emulator smoke on 52291918855. The app was downloading one large item
(a 402MB file and a 290MB temp file in `files/ytdlnis_cache/dl/1/`). Two later cases pressed
DOWNLOAD and nothing happened: the app logged `start refused running=true` and the new items sat in
`Queued` behind the running one.

Both behaviours are deliberate: downloads are serial, and an interrupted item is resumed on the next
launch (`AKRESUME` in the log). The question is what a person sees. From the outside, "a big item is
running" and "the app is stuck" look the same: the queue screen shows the running row, and the rows
behind it are not visible from where the person is looking.

Two shapes, not decided:

- **Show what is waiting.** Keep one slot, and make waiting read as waiting: the rows behind the
  running item are visible somewhere the person already is, with their own position in the line.
- **Allow a second concurrent download.** Two slots instead of one. Costs: two engine processes at
  once on a phone, the progress card has to hold two items, and the notification has to say which
  one it is about.

Recorded 2026-12-28. Nothing here is scheduled, and nothing here changes 4.1.0.
