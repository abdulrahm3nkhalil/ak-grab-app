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

## The tab indicator, measured from the bottom edge (not from the label)

Both columns come from pixels, not from the log: the band is found by scanning every row for a run
of the accent colour at least 20dp wide, and the strip's bottom is the last row drawn in the
navigation bar's background colour. Scale: frame 2.625 px/dp (1080x1920), render 2.6 px/dp
(1071x2379).

| | render home-aa5b9ab8 | frame 07-home-queued (02f2931) |
|---|---|---|
| indicator top | 904.6 dp | 720.8 dp |
| indicator bottom | 906.9 dp | 723.0 dp |
| indicator height | 2.7 dp | 2.7 dp |
| indicator width (widest run) | 33.1 dp | 32.8 dp |
| navigation strip top | 850.4 dp | 651.4 dp |
| navigation strip bottom | 914.6 dp | 731.0 dp |
| **strip height** | **64.6 dp** | **80.0 dp** |
| **indicator bottom to strip bottom** | **7.7 dp** | **8.0 dp** |

So the indicator's own offset is right: it sits 8.0dp above the bottom edge of the strip in the
frame and 7.7dp in the render, it is 2.7dp tall in both, and its width is within 0.3dp. Nothing
overlaps it: the rows 3dp above and below it are the strip's own background colour (15,20,36).

What is NOT right is the bar it sits in: the navigation strip is 80.0dp tall in the app and 64.6dp
in the render, so the label, the indicator and the bar's top edge all sit 15.4dp lower than the
render has them. That is the bar's height to fix, not the indicator's offset - the offset is
already the render's.

## The notification renders' "AK 42%" status-bar chip is not built (chosen, not specified)

All three notification renders show a small "AK 42%" at the top right of the status bar. Android
does not let an app draw its own text in the status bar: an app's only presence there is the small
icon it supplies with its notification, and drawing text there would need a system overlay
(`SYSTEM_ALERT_WINDOW`), which this app does not ask for and should not.

So the chip is left out on purpose. What the user actually reads is the notification itself: its
small icon in the status bar, and the arc plus the percentage in the shade. That is the honest
equivalent of the render's chip, and it is where the number lives.
