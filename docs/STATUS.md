# Where the build stands

One page, kept current, so the Saturday verdict is a reading rather than a reconstruction. Every line
says what makes it true. If a line has no evidence behind it, it says so instead of standing.

## Proven today, from a run's own artifacts

- Cut and crop opens on a shared link and the app stays alive. Run 52713081290 logged "Cut and crop
  opened and the app is still running"; the frame shows the whole sheet, uncropped. The crash that
  killed the process was a zero-span slider thrown from Material's own draw.
- The notification card's two actions work at 200% text and with the app's process dead. The
  card-frames job says: "Open file at 200 opened a viewer", "Share at 200 opened a chooser", "with the
  app killed, the card's Open file still opened a viewer".
- The card is drawn in full at default and at 200% with its action row: "nothing to expand" in both
  cases.
- Storage end to end: the file is listed, the details dialog opens, the second confirmation names the
  file and its size, and the file is gone afterwards.

## Built, compiled, and not yet proven on a device

Each of these is in the code and the build is green on it. None has a run behind it yet.

- The More options row's chevron nudging 2dp under the finger.
- The storage total counting to its new value in 180ms, and the storage list closing the gap a deleted
  row leaves.
- A failed row blinking once in the accent, once per failure, not on every scroll past it.
- Library thumbnails fading in when the image lands.
- Settings search results arriving in a cascade that finishes inside one SCREEN.
- A pressed queue row lifting 1dp and settling.
- A finished queue row saying "Saved to <destination>" and then sliding out over its own width.
- The panel's video and audio groups opening and closing by moving their height.
- The notification's ring closing at 100: the arc full and the check drawn on it, which is also what
  the finished card shows. The first attempt to photograph it took sixteen frames of the quick
  settings tiles instead of the card; the case now checks that the card is on screen before shooting.
- The cut sheet waiting for the link's length, filling its times when the player knows it, and saying
  so in one line when the length cannot be read.

## Open, with the evidence that opened it

- **The queue may wedge: suspected, not reproduced.** Run 52722414487 shows one item Active from
  10:06:42 to at least 10:15:18 while two later items queued behind it and the scheduler answered
  "start refused running=true stopped=false" twice; that run had no heartbeat, so what the item was
  doing cannot be recovered. Run 52733732030, the first with the heartbeat, shows the opposite: every
  download that ran reported its progress moving (72% of 737.54KiB at 62.34KiB/s, twice, and a
  deliberate 404 failing in three seconds), and nothing held the queue. A wedge would now show as one
  progress number and one engine line repeating every ten seconds. It is the same shape as the speed
  and retry failures, which stay unproven.
- **Multi-link paste has never actually been tested.** The case pressed a node whose label matched
  "paste", and the first such node is the empty state's line "PASTE A LINK TO START". It now presses
  the clipboard button by its id. First real result pending.
- **The DOWNLOAD button on a many-format link, in the release build.** release-smoke fails with "the
  release build never offered DOWNLOAD for a direct media link", and its ten dumps carry every format,
  the audio group and More options, with no DOWNLOAD node. Either the button is absent from the
  release build - a shipping blocker - or it is below the fold, which is the complaint he reopened.
  The artifact kept no frames, so it could not be decided; it keeps one per poll now, and the smoke
  measures the button's own bounds against the screen on the smallest screen this emulator can be set
  to and at 200% text, because the default profile passing proves nothing.
- **Speed and retry** on a running row and on a failed row: unproven. Not passing, not failing.
- **The launcher's popup rows and icons**: launcher-only, needs his phone. The three shortcut intents
  themselves are proven cold and warm by starting them directly.
- **The 4.1.0 APK** predates the update-check fix and must be rebuilt from this branch and re-signed
  before anything is published.

## Corrections made today, so they are not repeated

- The engine was never missing. A file search printed "python binary path: <none>" while the same
  run's log showed libpython3.14.so executing out of the app's unpacked directory. The engine arrives
  as a Gradle dependency and the build log lists libpython.so and libpython.zip.so being packaged. The
  harness now grades three cases: engine answered, engine ran but returned nothing (an app failure),
  or no interpreter at all (a harness fault that stops the run).
- The More options row walk never ran for a whole run because the function that taps the rows was
  defined below the code that called it, and a "|| break" swallowed the "command not found". The
  harness now counts an unguarded failure as a failure with its line named.
