# Where the build stands

One page, kept current, so the Saturday verdict is a reading rather than a reconstruction. Every line
says what makes it true. If a line has no evidence behind it, it says so instead of standing.

## The 4.1.0 release, as it stands on 31 December

- **The asset is the two-ARM universal**, not a split and not the four-ABI universal. Built from
  8af48a47 (run 52927355875, `apk-only`, `release_abis=arm64-v8a,armeabi-v7a`, green): 112,432,764
  bytes signed, sha256 `ec8aa6c4d3a00672abc55cf614f0c0b1a910e48af644c2fdcda811f5762de603`, versionCode
  401000000, `native-code arm64-v8a armeabi-v7a`, certificate `11:CD:5C:1F:...:F0:DA` read out of the
  signed APK. The arm64 split (66,605,874 bytes, versionCode 401000004) is a fallback only: a release
  published from a split cannot be replaced by the universal without an uninstall.
- **The ABI filter is a build rule now**, not a manual trim. Before 8af48a47 the universal carried
  every ABI the native libraries had, 214 MB with x86 in it; the release variant drops the lib
  directories the build was not asked for and the universal comes out at 112 MB, which is what 4.0.3
  shipped.
- **The gates on 73837838 are the open question.** 73837838 is 8af48a47 plus one commit that touches
  only `scripts/`, no app code. Run 52935199879 (tag `gates-73837838`) runs `smoke`, `release-smoke`
  and `release-review`; until its own log lines say pass, the asset is not ready to publish.
- **The pictures**: 01-home-empty, 02-panel and 04-library are right. 03-downloading is still missing;
  a burst of screenshots cannot catch a download on this emulator because the 4K file lands between
  frames, so the frame has to come out of a recording.
- **The clip** has failed twice and both causes are now fixed, neither proven: run 52924682126 spent
  the whole recording on the first-run permission screen (fixed in 73837838 by granting notifications,
  battery and alarms before launch), and run 52930801104 reached the panel on a Vimeo link that yt-dlp
  could not extract, so the panel said "No results" (fixed in b59784f6 by using the YouTube link the
  picture job uses).
- **The animations**: two have moving pictures (the welcome mark typing itself in, and a 58-second
  walkthrough); eleven are still owed clips. `scripts/app-motion.sh` and the `anim-clips` job record
  several of them in one run - the onboarding dots, the tab flip, the panel's groups, a held queue
  row, a delete, a failure, a settings search - and have never been run.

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

- **The queue wedge: found, fixed, proven.** It was real, and it was in the guard at the top of
  DownloadWorker. WorkManager starts one worker per queued item; the guard counted RUNNING items
  tagged "download" and returned Failure when the count was over one, so two items queued together
  meant two workers, each counting the other, each failing - and nothing retries a failed worker, so
  the row stayed Active at its old percentage. That is the "start refused running=true stopped=false"
  in the gif runs. The guard is now an in-memory gate (AkDownloadGate): it cannot outlive the process
  that set it, so a record left RUNNING by a killed process no longer blocks a live download, and two
  workers in one process take turns. Proven by the smoke's two-downloads-at-once case: "second item
  queued while the first was still downloading (app pid 7437)", "start deferred: an item is already
  being processed; retrying", "both items of the pair landed in the same process (pid 7437)".
- **Multi-link paste has never actually been tested.** The case pressed a node whose label matched
  "paste", and the first such node is the empty state's line "PASTE A LINK TO START". It now presses
  the clipboard button by its id. First real result pending.
- **The DOWNLOAD button on a many-format link, in the release build: closed.** The button was never
  missing. It is in all thirteen panel dumps, enabled and on screen; the harness pressed its centre
  while the sheet was still rising, which is the gesture strip at the screen's bottom edge, and the
  system took the tap. The release smoke now waits for two identical dumps and presses the button's
  upper third, and it passes end to end: "DOWNLOAD sits at [16,618][304,640]; pressing its upper third
  at 160 625", then the file landed two polls later, then "release smoke: all assertions passed".
  The worst cases are measured from the button's own bounds on a many-format link: at 720x1280 its
  bottom is 1240 of 1280, and at 320x640 with 200% text its bottom is 620 of 640. Both inside the
  screen and pinned to the sheet's bottom edge, so nothing is scrolled to reach it.
- **Speed and retry** on a running row and on a failed row: unproven. Not passing, not failing.
- **The launcher's popup rows and icons**: launcher-only, needs his phone. The three shortcut intents
  themselves are proven cold and warm by starting them directly.
- **The 4.1.0 APK** predates the update-check fix and must be rebuilt from this branch and re-signed
  before anything is published.

## The gif was never broken

The gif case passed twice once it was actually reached: a real gif in Pictures/AK Grab, one video
stream, no audio, and the notification naming the same folder. What looked like a broken conversion -
the item Active for ever, ffmpeg and python restarting, two later items refused - was the queue guard
above, plus the harness force-stopping the app mid-download and leaving a RUNNING work record behind.

Two harness facts worth keeping. The smoke job's own timeout-minutes was 60 while the suite now needs
more, so everything after the button case - the gif, the paste, the button's worst case - had never
run; it is 150 now. And a dispatch takes `jobs`, a comma list, so a run that needs one case boots one
emulator instead of nineteen; four of the nineteen were failing early with whatever their first
assertion was.

## Corrections made today, so they are not repeated

- The engine was never missing. A file search printed "python binary path: <none>" while the same
  run's log showed libpython3.14.so executing out of the app's unpacked directory. The engine arrives
  as a Gradle dependency and the build log lists libpython.so and libpython.zip.so being packaged. The
  harness now grades three cases: engine answered, engine ran but returned nothing (an app failure),
  or no interpreter at all (a harness fault that stops the run).
- The More options row walk never ran for a whole run because the function that taps the rows was
  defined below the code that called it, and a "|| break" swallowed the "command not found". The
  harness now counts an unguarded failure as a failure with its line named.
