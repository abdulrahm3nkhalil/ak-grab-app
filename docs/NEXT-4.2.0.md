# 4.2.0: the eight he asked for, in his order

He answered the 4.2.0 list on 2 January with "build all eight". Two rules came with it, in his words:

- The point is to beat the competition, not match it. Anything that only brings us level with YTDLnis
  is not worth a week.
- Nothing ships before he has seen it.

Sequencing: each item goes into the first weekly release it is ready and proven for, rather than all
eight at once. The order below is his; the assessment under each is mine, written before any of it
starts so the estimate can be checked against what actually happens.

## 1. Auto-repair ladder

On failure, run the documented fixes itself before showing an error.

Buildable in a week. The pieces exist: the engine version probe (`App.logEngineVersion`), the
info-json guards on both the fetch and download paths, the failure row and its Retry button. What is
missing is the ladder itself - a fixed, ordered list of repairs (drop the stale info json, re-resolve
the engine, retry the extraction with the generic extractor, then the cached-cookie path) with each
step logged, and an error only when the list is exhausted. Proof: the missing-file fixture, plus a
deliberately corrupted info json, with the smoke asserting which rung answered.

## 2. Two engine slots with automatic rollback

Two-release job, and the reason is structural: the engine is not a file the app downloads today. It
arrives as pinned Gradle dependencies (`ytdlnis_packages.bash`, `ytdlnis_packages.python`,
`youtubedl-android`), unpacked from the APK at first run. "Two slots" therefore means building a
runtime engine update path that does not exist: fetch a second engine, verify it (which is exactly the
integrity work B4 just closed), unpack it beside the first, switch, and roll back on failure. That is
a release of its own, and it collides with the dependency verification story rather than sitting
beside it. The rollback half alone is a week; the update path is the second week.

## 3. Playability guarantee

Buildable in a week for the part that can be proven, with one honest limit. The first half is real and
testable: read the device's decoders through `MediaCodecList`, prefer H.264/AAC in the format
selection when the device cannot play what it would otherwise choose, and verify the finished file's
streams after the download (the smoke already probes streams; the app can do the same with its own
bundled ffprobe). The limit: "guaranteed to play" on hardware we do not have cannot be proven on an
emulator, so what ships is "verified on this device, and the app says so when it cannot verify".

## 4. A library that cannot lose files

Two-release job. It is a Room schema change (30 to 31), a journal of what was written where, a repair
pass on launch, and a re-grab path that needs the original link and the original format. Proving it
needs fault injection - killing the process mid-write and checking the journal recovers - which is a
new class of case for this suite. The schema and journal are one release; the repair and re-grab with
their fault cases are the next.

## 5. Grab just this part

Buildable in a week, and possibly less: `--download-sections` is already in the download command path
(the info-json guard even tests for it), so the cut is applied by the engine during the download
rather than after it. What is missing is the way in - the cut sheet exists, but the promise "trim
before download, not after" needs checking against the actual command line first, and then a case that
asserts the bytes fetched are the trimmed range rather than the whole file.

## 6. One-tap setup check

Buildable in a week and low risk: one screen that runs the checks the app already has (engine
unpacked, storage permission, destination folder writable, decoder support, battery optimisation) and
offers the fix for each. The work is presentation and the fix buttons, not new capability.

## 7. Trust card

Buildable in a week and small: signing fingerprint read from the running APK, SHA-256 of the installed
APK, the source repository, and the changelog for the installed version. All of it is local data the
app already has or can compute; the care is in saying exactly what is verified and what is only
reported.

## 8. Data honesty before the tap

Buildable in a week and mostly wiring: the size is already on the panel, the metered-network warning
already exists, and the time estimate is the missing number - which needs a rate, and a rate needs
either a probe or an honest range. The honest version ships first: size, a range for the time, and the
Wi-Fi rule stated before the press rather than after.

## 9. An empty update list means up to date

Added 2 January, from the release owner, and it belongs with the honesty items rather than on its own.
4.0.3's update check treats an empty release list as a network failure (`if (res.isEmpty())
Result.failure(network_error)`), so a repository that publishes nothing tells the person "cannot check
for updates" instead of "you are up to date" - and that is the message that hid 4.1.0 for a month,
because 4.0.x asks `ak-grab-app/releases`, which is empty. The fix is two lines: an empty list is up
to date, a failure is a failure. Proof: a case with an empty repository and a case with an unreachable
one, asserting the two different sentences.

## What I would do first

Two of the eight are two-release jobs (#2 and #4) and neither is the one that makes the app better
rather than equal. Of the six that fit a week, #1 and #3 are the ones a person feels on a bad network
with a file that will not play - they are also the two where the failure is visible today. #6, #7 and
#8 are small and make the app feel finished; #5 is small and is a feature people ask for by name.
