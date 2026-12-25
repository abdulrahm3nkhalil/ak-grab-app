# Build notes: things that are not defects

Recorded so they do not get reopened as bugs. Each entry names the evidence.

## The More options sheet's title field does not take an adb tap

The options audit types a title into the sheet's title field to prove the typed name reaches the
file. It never lands, and it is not the app.

Evidence, from the runs on 02f2931, 05e5a61 and b76869c:

- The field is on the sheet and the dump shows it: `com.ak.grab:id/title_textinput` with an
  `android.widget.EditText` inside it at `[26,1053][1054,1199]`.
- After the tap and `adb shell input text`, the same dump reports `focused="false"` and the field's
  hint (`text="Title"`) still in place, so no key ever reached the field.
- Typing works in the same run, in the same app, on another field: the folder dialog's
  `EditText` receives `Movies/AKGrabFolderTest` and the case passes, with the file landing in the
  typed folder (b76869c, 0651c72).
- A TAB-based focus fallback made it worse (focus left the sheet and OK and DOWNLOAD could no
  longer be found), so it was reverted in 0651c72.

The case therefore tries the tap and the typing three times, then reports that the field never took
focus and does not ask the file verdict. Do not reopen it as an app defect without a way to drive
that field that is not `adb shell input tap`.

## DownloadItem gained `useSponsorBlock` (Room 29 -> 30)

The More options render puts SponsorBlock on a per-download screen, and the app only had it as an
app-wide preference (`use_sponsorblock` plus its filters). A row on a per-download screen showing a
state it does not own would either lie or change every future download, so the item gets its own
column.

- `DownloadItem.useSponsorBlock: Boolean`, `@ColumnInfo(defaultValue = "0")`.
- Room `version = 30` with `AutoMigration(from = 29, to = 30)`; nothing else in the schema moves.
- A new item inherits the app-wide setting at creation (both construction sites in
  `DownloadViewModel`), so a download behaves exactly as it did before this screen existed unless
  the screen changes it. The app-wide preference stays the default, never a second source of truth.
- The request builder reads the item's flag in both places it used the global one
  (`--sponsorblock-remove` and `--sponsorblock-mark`).
