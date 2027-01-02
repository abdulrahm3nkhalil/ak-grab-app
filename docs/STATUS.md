# Where the build stands

One page, kept current, so the Saturday verdict is a reading rather than a reconstruction. Every line
says what makes it true. If a line has no evidence behind it, it says so instead of standing.

## After 4.1.0: what is in the tree and what is proven

- **Label matching in the harness is exact-first.** A tap matcher that takes the first label containing
  the words pressed "Video with audio, best available" when it was asked for "Audio", downloaded the
  whole file, and the case reported the audio row working. `tap_text` and the per-script matchers in
  emulator-smoke, motion-clip, notification-api36, options-audit, app-motion, app-movie and app-shots
  now prefer an exact label and fall back to a containing one only when nothing exact exists, printing
  a NOTE that names both so a near-miss is visible in the log. `scripts/ui-match.py` is the same rule
  as a file for scripts that call it directly. Still contains-matched and not yet converted, all
  capture scripts rather than gates: legacy-frames, promo-footage, first-launch-press, features-three,
  metadata-smoke and first-impression.

- **The SponsorBlock dialog says what each category would cut.** It reads the public service the
  skipping already uses and puts the count and length into each line; when the service does not answer
  the plain names stay, because a preview that could not be read must not look like nothing will be
  cut. The endpoint needs the first four hex characters of the id's SHA-256 and answers every video
  sharing that prefix, so picking this video's segments out is the client's job - verified against the
  live service before the code was written. Unit tests cover the prefix, the filter, the totals and the
  video-id reading; Android CI is green on e351e877 (unit tests and all three release builds).
- **Where the list is reachable:** run 53217969635 found that the More options row for SponsorBlock is
  a switch that opens nothing, and the list hung off the card's chip, which the new card keeps off its
  face - so the preview existed with no way in. More options now has a second row under the switch,
  "SponsorBlock categories", that opens the same list; the switch keeps turning the one download's
  skipping on and off, and the row says how many categories that download cuts.
- **Proven on a device:** run 53235837893, "SMOKE: all assertions passed", with the case's own lines -
  "the switch and the row under it are both in More options", "the categories row opens the list of
  categories", "and it shows the plain names, because this link has no video id to preview".
- **What no case asserts about it, and why:** the counts themselves. They need a real video id, and a
  case that asserted them would depend on a third party answering. The case asserts the fallback the
  fixture takes - the row opens the list, the categories are named, and no counts are shown for a link
  with no video id to preview.

- **Lyrics fall back to a second source.** lrclib first, then lrc.red, both endpoints checked against
  the live service before the code was written (`/search.json?q=` and `/s/<ISRC>.ttml`). Matching is
  stricter than lrclib's on purpose: artist, title and duration all have to agree, because the live
  service answered "Amr Diab - Tamally Maak" with a different track of his of the same length. The
  provider is recorded on the Lyrics object and the screen names it. Commit d0bc9281.
- **Proven:** Android CI on d0bc9281 - unit tests green, all three release builds green - and emulator
  smoke run 53194653440 "SMOKE: all assertions passed" at 21:24:30, with the audio, optimistic-row and
  both launch cases green in the same run.
- **Not proven, and why:** no case asserts the lyrics screen itself. A deterministic case would need a
  track lrclib does not have and lrc.red does, which is a third party answering, and a case that
  depends on somebody else's catalogue is not a gate. The pure parts are covered by `LrcRedUtilTest`
  (matching and TTML parsing, no network); the screen's provider line is a screenshot, not a gate.
- **A stopped download now says so** (3dcd3b19): the row moves to Error with a plain sentence, its card
  is cancelled and the errored notification goes up, so it keeps the Retry. Proven in the same smoke
  run by the two launch cases around it.

- **4.1.0 is published.** https://github.com/abdulrahm3nkhalil/ak-grab/releases/tag/v4.1.0, tag v4.1.0,
  normal release. One asset: AK-Grab-4.1.0-universal-arm-signed.apk, 112,436,860 bytes, sha256
  `4032ffd97a6b765d1202deac1a6c9fcc798293c8ffa34b7365797d6961ba4011`, signed from 78e86920 with
  ak-release.jks, certificate 11:CD:5C:...:F0:DA read out of the file. Verified without a token: the
  page answers 200, the asset downloads at 200 with that size and that digest, and the downloaded file
  reads versionCode 401000000, versionName 4.1.0, ABIs arm64-v8a + armeabi-v7a. The 27 December asset
  was removed from the draft first, so the release carries exactly one APK: the one the user tested.

- **Both gates are green on 78e86920.** smoke, run 53155991134: "the audio group had its format row by
  wait 1", "the audio row is the selected one (attempt 1)", "the audio-only download has no video
  stream", "the press published the row before the queue had it", "the home queue drew it", "and it
  went the moment the real row arrived", "SMOKE: all assertions passed" at 16:05:46. release-smoke,
  run 53133636762 (tag gate-2eaffced, identical app content to 78e86920 which changes only the smoke
  script): "release smoke: all assertions passed" at 12:50:37, with
  `big_buck_bunny_360_10s.mp4` at 299,803 bytes. 78e86920 is the commit to cut from.
- **The optimistic row has device proof, not just a claim**: the app's own log in run 53147176265 says
  "AKGRAB_PENDING: published" at 14:48:46.002, "drawn" at 14:48:46.007, "cleared reason=replaced" at
  14:48:46.688 - the press, the row on the home queue five milliseconds later, and the row going the
  moment the real one arrived.
- **What the gate cost, and what it taught**: every red between 09:52 and 18:05 was the harness, not
  the app - a download left Active holding every worker behind it, a fixture server whose log path was
  resolved after a `cd`, an audio row tapped while the group still showed its loading placeholder, and
  a share intent that cold-started the app so the home screen had nothing to draw the provisional row
  on. Each one is fixed where it happened, and the case that failed now fails on the thing it was
  measuring rather than on the app.

- **What is proven on a device, with the run that proves it.** The audio-only row from a direct media
  link: run 53059009854 (tag `feat-audio-7c8b599a`) says "the audio row is the selected one" and "the
  audio-only download has no video stream", and run 53092248766 says the same again on a later commit.
  Resume after the app is killed: run 53050751546 (tag `feat-audio-3a62d7cb`) says "stale=1 queued=0
  requeued=1 started=true error=none" and "the download that was killed came back and finished", so the
  earlier red was the harness pressing a link the app had already downloaded, not a defect.
- **What is in the build and NOT yet proven on a device**: the notification's content intent (its case
  could not run until it made its own notification, which it now does), the caption rule (unit tests
  only, `AkCaptionTest`), the pixel scene under the link, and the paste path's timing. Each has a case
  in `scripts/emulator-smoke.sh`; none has a green run behind it yet.
- **The gates**: `smoke` and `release-smoke` now run in that order inside one dispatch, because two
  emulators in one run starve each other until the Pixel Launcher ANRs (run 53087742611's frames are
  that dialog over the welcome screen). The release gate also serves its own fixture instead of
  downloading from test-videos.co.uk, so the gate does not depend on somebody else's site.
- **The asset held**: signed from 7c8b599a, 112,432,764 bytes, sha256
  `9ded38f84d7ded1dfd1896e8d83fe61dfb79857e80deb195dab690e3fac3ceb2`, versionCode 401000000,
  `native-code arm64-v8a armeabi-v7a`, certificate read out of the signed file. Every commit after it
  supersedes it, so it is a fallback and not the cut.
- **The draft** "AK Grab 4.1.0" (release 499701520) still carries the 27 December APK and the old body.
  It is replaced only from a green commit, and the body in `/workspace/release-4.1.0-body.md` already
  drops the gif claim (the gif was never broken) and names what this build actually does.
- **The animations**: all fifteen are in the app as of 1 January; what is owed is the recorded clip
  for each. The fifteenth, the optimistic row at zero percent, was built today (`ui/home/AkPendingRow.kt`
  and `HomeFragment.renderPendingRow`), and the smoke run proves both halves: the row on screen a second
  after the press, and no row standing over a link the queue refused as a duplicate.
  `docs/MOTION-PROGRESS.md` is the per-animation table.
- **What today's runs cost, and what it was**: run 53109436103 went red on both gates and neither red
  was the app. The smoke red was one download left Active, which holds every worker behind it
  ("start deferred: an item is already being processed" for eleven minutes), so the audio and gif cases
  pressed DOWNLOAD into a queue that could not move; both cases drain first now. The release red was
  the gate's own fixture server never starting, because its log redirect was resolved after a `cd` into
  the fixture directory; the path is absolute now.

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
