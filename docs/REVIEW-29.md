# The 29-finding review, recovered

The Dec 26 2026 code review wrote 29 findings in five groups. This file recovers their titles from
the review's own transcript so they stop living only in a chat log. The status column is filled in
only where today's work proved something; everything else says what it is, not what I hope it is.

| id | finding | status |
| --- | --- | --- |
| A1 | A publish that writes nothing still deletes the download | fixed in 4646d8be: the staged copy is removed only after a publish that wrote every byte, a short write drops the row and falls back, and a run the media library took nothing from goes to Error instead of being deleted under a finished card. Checked by AkPublishTest, which runs on every build |
| A2 | On Android 7 to 9 a download never leaves the app's private folder | fixed today: before Android 10, with the storage permission granted, the file is copied into the chosen folder and scanned, so the gallery lists it; without the permission it stays in the app folder as before. Not proven on a pre-Android-10 device - our emulator is newer - so this is a fix with reasoning behind it, not a photographed one |
| A3 | A download he never asked for starts by itself at launch | fixed and proven: AkResume deletes rows left at Processing (a card that was never confirmed) instead of starting them, and the smoke asserts it - run 53194653440, "a card that was never confirmed was dropped, not downloaded" |
| A4 | A paused queue resumes itself at launch | fixed and proven: AkResume leaves QueuedPaused rows alone, and the smoke asserts it - run 53194653440, "a paused download was still paused after a launch", with no requeue line in the same log |
| A5 | The two new guards refuse in silence | half fixed, and the halves are different things: the deferral guard is not a refusal, it waits and retries, and run 53155991134 shows it working ("start deferred", then both files landing); the stop guard used to return Failure and write one log line, leaving its row Active for ever, and now moves the row to Error with a plain sentence, cancels the card and posts the errored notification (3dcd3b19) |
| A6 | Two sounds for every finished download | fixed: the finished channel's own sound is null, the app plays its stamp |
| B1 | Release builds are signed with the public debug key | open: CI only debug-signs; the release key is his to set |
| B2 | The keystore the workflow writes is not gitignored | fixed: .gitignore ignores /keystore.properties, *.jks and *.keystore, and `git ls-files` carries no .jks or keystore file at all |
| B3 | Test hooks are live in release builds on exported components | fixed: the hooks live in app/src/debug only |
| B4 | The engine and its Python/ffmpeg come from upstream with no integrity check | to verify |
| C1 | The engine rollback can never fire, twice over | to verify |
| C2 | The info-json guard was added to the fetch path but not the download path | fixed: the download path tests exists() as well as age (YTDLPUtil.kt:1277-1289, and the comment there names the incident it was fixed from), so a file the engine cannot open is never handed to --load-info-json; the fetch path keeps its own copy of both tests |
| C3 | Resume runs in the activity's lifecycleScope | fixed: it runs in App.appScope() on IO, started from MainActivity.onCreate (MainActivity.kt:137-139), and AkResume's own header says why it is not the activity's scope and not App.onCreate either - the first version ran before the engine was unpacked and one resumed download blocked every later one |
| C4 | Two definitions of "a download is running" | fixed: two functions with two names and two meanings (WorkManagerExtensions.kt:18-35) - isDownloadRunning is "any worker is running", isOtherDownloadRunning is "more than one" - and the comment records the incident the split came from, where one shared function made AkResume requeue the row of the download that was running |
| C5 | The sweep and the resume disagree about part files | fixed: the sweep keeps a .part file for 7 days and everything else for 24 hours (AkCleanup.kt:30, 38, 77), which is the file a resume continues from; a one-day rule would have deleted the half-finished download a day before the resume would use it |
| C6 | An ongoing notification survives a kill | fixed, not device-proven: the download notification is posted per row by its own id (DownloadWorker.kt:246-247), separately from the worker's foreground-service notification, and nothing removed it when the process died. AkResume now cancels the notifications of the rows it recovers or drops, which are exactly the rows whose notifications the dead worker had posted. The foreground-service notification was never the problem - the system removes that one itself |
| C7 | A folder picked with the system picker is silently replaced | partly checked: all six places that open the tree picker take a persistable URI permission (DownloadMultipleBottomSheetDialog:1128, MainSettingsFragment:284 and 305, DownloadSettingsModule:95, TerminalFragment:381, WelcomePermissionsFragment:83), so the grant outlives the screen. Whether the stored path can still be replaced by something else is not established by reading those sites, and no run covers it |
| C8 | SponsorBlock is off for items created outside two code paths | fixed on 25 December by 7fe18705: DownloadItem carries its own `useSponsorBlock` (default true) with a Room 30 auto-migration, both DownloadItem creation paths in DownloadViewModel read `use_sponsorblock` from preferences at creation, and both request-builder sites in YTDLPUtil read the item's flag instead of the global one. Checked again on 1 January against the code, not against this line. What is still missing is not a bug: there is no preview of what would be cut, which is the 4.2.0 sheet |
| D1 | FolderSettingsModule.changePath and the four *_PATH_CODE constants are unreachable | obsolete: neither name exists in FolderSettingsModule any more, so there is nothing unreachable to keep |
| D2 | WelcomeActivity.setNextEnabled is empty, and callers still call it | obsolete: no setNextEnabled anywhere in WelcomeActivity or its callers |
| D3 | DownloadCardViewModel is a 44-line stub with about twenty unused imports | obsolete: it is 21 lines now, holding a result item and a download item with their setters, and every import in it is used |
| D4 | (title not recovered yet) | to recover |
| D5 | (title not recovered yet) | to recover |
| D6 | (title not recovered yet) | to recover |
| D7 | The manifest asks for android.permission.ACTION_OPEN_DOCUMENT, which is an action | fixed: the string is not in app/src/main/AndroidManifest.xml any more |
| E1 | NOTICE's measured change set does not match the tree | to verify |
| E2 | NOTICE points at app/schemas/com.ak.grab.database but version 30 has no 30.json | fixed: 30.json is there, under app/schemas/com.ak.grab.database.DBManager/, and NOTICE now names that path - it was the path that was wrong, not the file |
| E3 | fastlane full_description.txt still opens with "YTDLnis lets you download..." | fixed: it opens "AK Grab downloads audio and video from the sites yt-dlp supports" |
| E4 | The eleven translated READMEs are upstream's, still titled YTDLnis | fixed in 6ff69a6f (documents that still called this YTDLnis) |

Source: chat agent-01MAS77B019X72ATT6MH6D6GX3, "AK Grab 4.0 code review", 26 Dec 2026.
