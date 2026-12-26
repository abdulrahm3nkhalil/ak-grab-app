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

## The notification card, measured off the renders

The three notification renders are one card in three states: preparing, downloading, done. The card
is a RemoteViews, because the shade draws the row and the only way to put the ring, the app's name,
the title, one line of numbers and the percentage on it is to hand the shade a layout.

Measured off the renders at 2px per dp (824 x 336 px canvas, card from x=16dp to x=396dp):

| what | render | where it comes from |
| --- | --- | --- |
| card | 380 x 74dp, corner 22dp, fill #1A2033 | the shade draws this, not the app |
| ring | 44dp outer, stroke 4dp, centred 37.5dp from the card's left edge, 37dp from its top | `NotificationCardArt` |
| ring, done | 46dp outer, stroke 7dp | `NotificationCardArt` |
| plate behind the mark | 22dp square, corner 7dp, fill #0B0E17 (`ak_bg`) | `NotificationCardArt` |
| AK mark | 18 x 13dp, the shipped `ak_mark` lettering | `NotificationCardArt` |
| check badge | 14.5dp across, centred 23.3dp from the ring's centre on the 45 degree line | `NotificationCardArt` |
| label | cap top 16dp down, 10sp, `ak_dim`, letterSpacing 0.11 | `notification_download_card.xml` |
| title | cap top 30.5dp down, 13sp, `ak_ink` | same |
| detail | cap top 49dp down, 11sp, `ak_dim` | same |
| percentage | digits 10.5dp tall, right edge 20dp in from the card's right edge, pixel face, `ak_yellow` | same |

The arc is drawn from the number the worker reported: preparing 100 degrees (there is no percentage
yet), downloading `percent * 3.6` degrees clockwise from the top, done a closed circle. The number
on the right is printed from the same value, so the two cannot disagree. There is no animation on
the card: a RemoteViews has no thread of its own, and the update rate is whatever
`shouldUpdateNotification` already allows.

### Chosen, not specified

- The card's fill colour and corner radius are the shade's, not the app's. The render's #1A2033 at
  22dp is what the mock drew; a custom content view supplies what goes inside the row, and the row
  itself is drawn by the system. The interior is matched to the render; the row's own paint is not
  ours to set.
- Preparing shows a fixed 100 degree slice and three dots. There is no percentage to draw, and
  stepping an arc on a RemoteViews would be a free-running animation with nothing behind it.
- The finished notification no longer prints the downloaded file's path as text: the render's card
  has the title and "Saved to ...", and the Open and Share actions still sit under it.
- The detail line's numbers are the engine's own: the total and the speed are read off its progress
  line and the downloaded size is the percentage applied to that total, so "12.4 MB of 29.6 MB"
  matches the arc's 42%. `MiB` is shown as `MB`, the unit the render uses.

## The notification permission is asked where it is explained, not from onCreate

The app requests POST_NOTIFICATIONS in three places: the welcome permissions page's Notifications
row (which shows its reason first), the first download (`DownloadWorker` queues the ask and
`MainActivity.onResume` flushes it through `PermissionPrompts.askNotifications`, reason dialog
first), and - until now - `MainActivity.onCreate` on a first launch.

That last one was wrong. On a fresh install the welcome flow is not complete, so
`askPermissions(includeOptional = !welcomeCompleted)` was true and the app fired the system dialog
from `onCreate`, before any screen had said what the permission was for: a new user met a bare OS
prompt with no reason attached. The welcome page already asks it properly, and the download worker
already asks again at the first download, so the first-launch ask is gone
(`askPermissions(includeOptional = false)`).

A refusal still costs nothing but the notification: `BaseActivity.onRequestPermissionsResult`
skips POST_NOTIFICATIONS, so no blocking dialog runs for it, and the download finishes either way.

## The running card was rendering as a collapsed group header

On 8e69398 the shade showed "AK | Downloading - now" with an expand chevron and none of the card.
dumpsys notification on the same frame says why: the app's running notification carried
`flags=0x262`, and 0x200 is `FLAG_GROUP_SUMMARY`, so SystemUI drew it as a group's header rather
than as a card.

The builders in `NotificationUtil` are shared per channel. `createDownloadFinished` builds the
finished group's summary with `setGroupSummary(true)` on the builder it gets back for its channel,
and that flag stays on that builder for every notification built from it afterwards. The running
cards now set `setGroupSummary(false)` explicitly, so no card inherits a summary flag from an
earlier build.

## The card paints its own fill, and the app-name header is the shade's

The frame on 6f0a5de was the first one with the card in it, and it showed the card in the shade's
light theme: near-white row, and the title in `ak_ink` (#E9EDF9) almost invisible against it. The
renders' card is dark in every state, so the card now carries its own fill - `#1A2033` at a 22dp
radius, the render's own numbers - instead of borrowing whatever the row is painted with.

One deviation that comes with this, and it is the shade's to decide: `DecoratedCustomViewStyle` is
what makes Android honour a custom content view at all, and that style draws the app's name and time
above the content. The render has "AK GRAB" inside the card, so the header now sits above the card
rather than inside it. Keeping our own copy as well would print the app's name twice in one card.

## The arc's start and the dots, measured rather than described

On the first frame with the card in it, the preparing arc read as if it sat on the upper left. It
does not: sampled pixel by pixel, the frame's arc starts at 1 degree and sweeps 98 degrees clockwise
from the top, and the preparing render's starts at 1 degree and sweeps 98 degrees. The start angle
was already right.

The dots were not. On the frame they measured 8.8dp wide and 1.1dp tall, three dots of 1.14dp; the
render has 11.0dp by 1.5dp. They were being drawn at the percentage's 14sp, so the preparing state
now sets its own text size (17.5sp) while the number keeps 14sp.

## The card is narrower than the render, and that is the style's doing (chosen, not specified)

The render's card is 380dp wide inside a 412dp canvas. Ours measures 311.2dp inside the shade's
376.4dp row. Measured on the frame, the gaps are 50.7dp on the left and 14.5dp on the right, and the
asymmetry is the answer: our layout adds no horizontal margin at all (its only horizontal values are
paddings inside the card), so the 50.7dp is the decorated template reserving the icon column - the
same column the app's icon occupies in the header row - and the 14.5dp is that template's end
padding.

The style is not optional. Android 12 and up draws its own standard template for an app that targets
S+ unless the notification declares a style that carries a custom view, and the only such style is
DecoratedCustomViewStyle, which draws the app name, the time and the icon column itself. Without it
the custom view is ignored outright: that is exactly what the frames on e5b5ed8 and 49a31b6 showed,
a standard template with no card in it.

So the card cannot reach the render's x positions while it stays a custom view, and moving its edges
with negative margins would only put our fill under the icon column and print the app's name twice.
Everything inside the card is matched instead: 73.9dp against the render's 74dp tall, ring and badge
46.5dp against 46dp, the arc and the number drawn from one progress value. The design's "AK GRAB"
line still appears, as the shade's header rather than inside the card.

The alternative - the standard template with the ring as the large icon - gives the full row width
and loses the percentage, the arc-number agreement and the render's layout. It was offered and
declined; this note exists so it is not reopened as a layout bug.

## Every line on the card says something true right now

The downloading card's detail line has two honest forms and no third. While bytes move it prints
"12.4 MB of 29.6 MB - 3.1 MB/s", read off the engine's own progress line with the downloaded size
computed from the reported percentage, so the line and the arc are the same number. Once the bytes
stop, it prints "Saving to Movies / AK Grab" - the real destination, in the breadcrumb form the rest
of the app uses - for the stages that move, mux, fix or publish the file, and "Finishing up" for a
stage that cannot be named honestly.

It never prints the engine's own words at that point. Those are stage banners and storage paths
("Adding metadata to "/storage/emulated/0/...""), which tell a user nothing and, on the card's width,
arrive truncated. It never holds the last real numbers on screen after they stopped being true
either: a percentage that has not moved in ten seconds is a lie the user cannot see through.

## The card's width cannot be forced (measured, three attempts)

The decorated style indents the content view, so the card measures 311.2dp inside the shade's
376.4dp row where the render has 380dp inside 412. Two ways to beat it were tried and measured:

1. `RemoteViews.setViewLayoutWidth` on the card's root, asking for the row's own width (API 31+):
   the card still measured 311.2dp, x from 68.2dp to 379.0dp - unchanged to a tenth of a dp.
2. Asking for the render's own 380dp and translating the root left by the 50.7dp icon column:
   identical frame, identical 311.2dp, identical edges.

So the container the decorated style provides decides the content's width and neither an explicit
width nor a translation moves it. Both attempts are reverted rather than left in as dead code. The
alternative that would give the full width - the standard template with the ring as the large icon -
loses the percentage, the arc-number agreement and the render's layout, and was declined.

## The stage line has three forms, not two

A real mid-download frame (68%, arc at 68%) showed "Finishing up" under the title while bytes were
still moving: the engine's line at that moment carried no size, so it fell through to the stage line.
That was false. The line now says what is true at the progress it is at:

- 1-99% with sizes in the engine's line: "12.4 MB of 29.6 MB - 3.1 MB/s";
- 1-99% without sizes: "Downloading to Movies / AK Grab" - where the bytes are going;
- after the last byte: "Saving to Movies / AK Grab" for the move, mux, fix and publish stages, and
  "Finishing up" only where no stage can be named.

The card's title also stops printing a link. An item that has not been resolved carries its URL as a
title, and a URL is not a name: the last path segment without its extension is shown instead, the
same rule the file name screen's preview uses.

## The custom card stays, and its width is the accepted cost (decided)

The card and the standard template were put side by side on the same device, in night mode, on the
same file, and the user chose the card. So:

- the custom card stays, with the ring, the live percentage and the line that says what is true now;
- its 311.2dp width inside the shade's 376.4dp row is the accepted cost of that choice, measured and
  recorded above rather than treated as a bug to keep chasing;
- the reason is that the ring and the number beside it are the notification's whole point: they are
  drawn from one progress value, so they cannot disagree, and that is the thing this notification is
  for.

The alternative that was rejected, and why: the standard template with the ring as its large icon. It
gets the full row width, but it has no percentage of ours, no arc drawn from the same number, and its
text is laid out by the system rather than by the design. It was rejected because it trades the one
thing the notification exists to say for a wider card.

The debug-only setting that produced the comparison (`ak_notif_card`) has been removed; it was never
in a release build, and it is gone from the tree now that the decision is made.

## The video group is labelled VIDEO, not VIDEO ONLY (a deliberate deviation from the render)

The render calls the first group "VIDEO ONLY". The user asked for "VIDEO" instead, because the
tiles under that heading do not produce a silent file: a VIDEO tile asks the engine for
`<video>+<audio>` (or `<video>+ba`), and the merged result has sound. A heading that says the
opposite of the behaviour is the defect, not the deviation. AUDIO ONLY keeps its label, because
there the word is true: that path downloads the audio stream alone.

- One string, `ak_group_video`, in `values/strings.xml`. No other locale carries it, so nothing
  else needed translating. It is used twice, both by the same key: the section header in
  `download_bottom_sheet.xml` and the header drawn by `DownloadFace.sectionHeader`.
- Do not "restore" it to match the mock. If the render is ever re-cut, the render is what changes.

The one path where a VIDEO tile really does land silent, and why the label is still right:

- A gif has no audio track to carry, so a gif download is the one silent file the app produces. It
  is asked for by the container, explicitly, and it is the only thing that asks for it: see "Video
  always has sound, and a gif is the only silent download" below. With remove-audio gone there is no
  flag left that makes a VIDEO tile land silent, so the heading's claim is true for every tile under
  it.

## Video always has sound, and a gif is the only silent download (decided)

His decision, and it replaces the warning line that was the previous plan: there is no setting, chip
or path that removes audio from a video download. A permanent switch that silently makes every later
download silent is a trap - the person who turned it on months ago is not thinking about it when
they tap a tile - and a gif, which has no audio by nature, is the honest way to ask for a silent
file.

What was removed, worked out rather than deleted blindly:

- the global preference (`processing_preferences.xml`, key `remove_audio`), the per-download chip in
  the adjust sheet, the switch in the audio dialog, and the field itself (`VideoPreferences`); it was
  persisted as Gson JSON, so dropping it needs no database migration and old rows ignore the key;
- every reader of the flag: the format expression, the format card's size line, the two size
  summaries, and the gif container that used to set it as a side effect;
- `no_audio` ("Video with no audio") stays, and neither use of it can make a download silent: it is
  the content description of the crop and cut players' mute button, which silences the preview and
  nothing else, and it is one of the format-sorting criteria ("prefer a format without audio"),
  which only changes which stream is chosen - the format expression adds audio back either way.

What replaced it, so the behaviour does not depend on a flag that no longer exists:

- the format expression asks for video with audio in every container except gif, with no blank-audio
  branch left to reach: `$videoF+ba/` and its preferred-language and DRC variants;
- gif is its own path: the container asks for the video stream alone (`$videoF/bv/b`) and adds
  `--recode-video gif` by itself, instead of relying on the flag the container dropdown happens to
  set - without that, a "gif" download stayed an mp4 under a .gif name.

Proof, in `scripts/emulator-smoke.sh`, because no frame can show a stream: the same link is
downloaded twice, once in the default container and once as a gif, the files are pulled, and
`ffprobe` is required to find an audio stream in the first and none in the second. The settings
screen is photographed too, and the run fails if "Remove audio" is on it.

## A gif lands in Pictures, and everything that names the folder says Pictures (chosen, not specified)

A gif is an image, and Android will not publish an image under the video folder: MediaStore throws
`Primary directory Movies not allowed for content://media/external/images/media; allowed directories
are [DCIM, Pictures]`. That is why a gif used to be converted, moved into the app's staging folder,
and then left there for ever - the insert threw inside a `runCatching`, and the staged path came
back as if it were the final one.

So a gif is published to `Pictures/<folder>` instead. Everything that names the destination reads
that from one place, `FileUtil.effectiveDestination`, so they cannot drift apart:

- the notification's "Downloading to ..." and "Saving to ..." lines (the container travels with the
  progress call into `stageLine`);
- the publish step itself, which no longer guesses from the mime type alone;
- the More options Folder row still shows the folder that was chosen, and it is right to: that is
  where downloads go, and it must not rewrite itself because one container goes elsewhere. The
  notification is the place that answers "where did my gif go", which is why it has to be right.

The smoke run presses a gif download, finds where the file landed, and fails unless a notification
line names that same folder - and fails if it still names Movies while the file is in Pictures.

## The two sound effects are 8-bit chiptune, and nothing else (decided)

His rule, recorded now so it is not lost before the item comes up: both sound effects are **8-bit
chiptune** - square and triangle waves, the palette of the machine the pixel face is drawn for -
short and dry, with no reverb, no recorded audio and no modern synth patch. They have to sound like
the app looks.

Not built yet on purpose: the panel's button and the motion pass come first.

## The panel's scrolling list is bounded, and the sheet stays the design's height (decided)

The button is pinned under the scrolling content, so a sheet taller than the screen used to put the
one action the panel exists for below the screen edge: 6.1dp of it was visible on the multi-format
link's frame. Six attempts at capping the sheet - at 94% of the window, at the sheet's own height, at
the window's height, at the tallest it had ever been - all left the button where it was, and the
reason is that they were all measuring the wrong thing: the scroll's height is what has to be
decided, so measuring the panel's height against itself never converged.

What is bounded is the **scrolling list**, by the height of its own rows: the room it may take is
94% of the screen minus the chrome (everything that is not the list - the handle, the mark and the
title, the section headers, the button and its margins), and it only takes a fixed height when its
rows are taller than that. The sheet stays `wrap_content`, which is what the design asks for: the
render's sheet is 469.2dp and the device lays it out at 470.5dp.

The log line `AKSheet: cap= sheet= content= rows= scroll= chrome= button=` is read immediately
before the shutter by the smoke run, so the frame and the numbers describe the same moment.

## The panel's button is still cut off, and the state is recorded (open, comes back at the end)

The eighth attempt bounded the scroll by the room below the sheet's own top edge, measured with
`sheet.getLocationOnScreen`. On the multi-format HLS link it logged

    AKSheet: cap=1857 sheet=1416 content=1416 rows=1234 scroll=1234 chrome=182 button=1234-1363

and the frame taken at that same moment, `15b-share-panel-night-multi.png`, shows the button's rows
at 1904-1919: 16px, 6.1dp of a 48.8dp button, on a 1920px screen. The sheet's top edge is at
725.3dp of a 731.4dp screen, so the sheet is still taller than the screen and the cap never applies:
1416px of sheet cannot fit in the 195px that is left below its own top edge, and bounding a child by
a number smaller than itself does not move its parent.

That is where it stops for now, by his instruction: the button comes back at the end of the build
rather than taking a ninth run. What the next attempt has to do is structural, not arithmetic - the
button has to sit outside the scrolling content by construction, so no measurement can put it below
the screen edge - and the sheet's own height has to stop being `wrap_content` above the screen.

Everything else in the panel is done and proven: the rows arrive, the format list scrolls, the
button presses, and a press on the multi-format link downloads the file.

## More options, measured against its render (built, and now held to numbers)

The screen was already built with its six rows; what was missing was the render's own numbers, which
`more_options.png` carries and which are now asserted on every run:

| What | Render | Was | Is |
| --- | --- | --- | --- |
| row pitch | 65.0dp | 58dp | 64dp rows on hairline dividers |
| card width | 378.5dp | 380dp (16dp margins, not measured) | 380dp, held to the render by assertion |
| card height | 388.8dp | 353dp (six 58dp rows, computed) | 386dp (six 64dp rows, computed) |
| divider | 0.4dp hairline | 1dp | 1px |
| button | 51.2dp tall, 24dp off the bottom, radius ~14dp | 60dp, 16dp, 16dp | 51dp, 24dp, 14dp |
| title's left edge | 65.8dp | 70.9dp | 65.9dp (icon margin 9dp) |

The accent chevron. The render draws exactly one chevron in the accent colour - Cut and crop, the row
that has a section set on it - and every other one dim. That is read here as: the accent marks a row
this **download** has changed, as opposed to one following the app. So Subtitles, SponsorBlock, Cut
and crop, File name and Extra commands go accent when the item carries its own value, and Folder
never does, because the folder is app-wide even though the row always shows a path.

`scripts/assert_more_options.py` reads the dump and fails the run if a row is missing, if the pitch
drifts more than 6px from 65dp, or if the button is not wholly on the screen;
`scripts/assert_card_frame.py` measures the card in the frame against the render's size.

## The file name screen already matches its render (measured, not assumed)

`file_name_screen.png` gives a card of 370.0 x 271.5dp; the frame from the 439c684 run measures
368.8 x 272.0dp, with the rows at 69.3/21.3/62.1/58.7/61.7dp against the render's
69.0/19.0/61.5/61.5/61.5. The two numbers are now asserted, so a later change cannot quietly move
it.

## The notification card cannot be the render's width on the test device (platform, not code)

The three notification renders draw a 380dp card inside a 412dp shade, with the app's own label
inside it and the percentage in the status bar. On the emulator the card measures 310dp:

- the card is drawn inside `DecoratedCustomViewStyle`, which is what makes the shade honour a custom
  view at all from Android 12 up. The decorator reserves the app-icon column, so the content column
  is 310dp of the 380dp the render has. Removing the style does not widen the card, it loses it: the
  platform falls back to its own template. Setting the root's width and translating it were both
  measured and changed nothing (recorded earlier in this file).
- the percentage in the status bar is a promoted ongoing notification, which needs API 36
  (`canPostPromotedNotifications`). The emulator matrix runs **API 34**, so that path is dead code
  there and cannot be photographed.

So the notification item is blocked on the test device, not on the app. Both remaining pieces - the
380dp card and the status-bar chip - need an Android 16 emulator to prove. The app already carries
the API-36 progress path (`Notification.ProgressStyle`, promoted ongoing) behind that guard.

## The welcome mark is drawn as itself, in its own two colours (measured against the render)

`welcome_intro.png` draws the mark in the logo's own palette - a yellow face (#F5C518) with an
orange shadow (#E8722C) - and the frame from the 439c684 run drew it **white**: `AkBlockMark` filled
each revealed cell with one colour (`ak_ink`), which is a silhouette of the mark, not the mark. The
build is now a clip: the cells that are due form a path, and `ak_mark` itself is drawn through it,
so the block-by-block reveal keeps the yellow and the orange. `AkMarkGrid` still decides which cells
carry ink, so the shape is unchanged.

One difference this pass cannot settle by itself: the intro render shows **three** page dots and the
app has **four** pages (intro, permissions, share, updates), each built and styled. The updates page
is real - switches for app and engine updates, the release-channel picker - so it is not a leftover
to delete. Either the render predates that page or the design dropped it; that is a product decision,
not a measurement.

## The welcome flow is the design's three pages, in the design's order (changed)

Both welcome renders settle a question the code had answered differently. `welcome_intro.png` draws
three page dots with the first one long, and `welcome_permissions.png` draws three with the **middle**
one long - so the design is three pages with permissions second. The app had four, in the order
intro, share, permissions, updates, which put permissions third and added a page the renders do not
draw.

The approved screen list is intro, permissions, share, so the flow is now those three in that order
and `WelcomeUpdatesFragment` is gone with its layout. What it carried - the app-update and
engine-update switches and the release-channel picker - still exists in Settings, so no capability
was removed, only a page that the design does not have.

The smoke run now records each onboarding page by its own title and fails unless it sees exactly
"Welcome to AK Grab", "A few things first", "Share it to AK Grab" in that order.

## 200% text is checked by whether it still fits, not by whether it scales

The accessibility item is proved at the end of the smoke run: `font_scale 2.0`, the app restarted,
the library photographed and dumped, and every label in the dump required to be inside the screen
with a box of its own (`scripts/assert_large_text.py`). The panel is photographed and dumped too,
but its check is a note rather than a failure, because the panel's button is the parked defect and a
second run should not go red on the same known thing.

The font scale is put back to 1.0 and the app force-stopped afterwards, so nothing later in the run
inherits the doubled type.

## A measurement that cannot run must not read as a wrong screen (harness)

On 528e333 the run went red on two screens that were correct. `scripts/assert_card_frame.py`
imported numpy for its pixel scan, the CI runner does not have numpy, and the traceback became "the
More options card is not the render's size" and "the file name screen's card is not the render's
size". The screens were fine: the same run's dump assertion passed with a **64.4dp** row pitch
against the render's 65.0dp and a **51.0dp** button **24.0dp** off the bottom edge.

Two changes, so it cannot happen twice: the script is standard library only (zlib and struct, the
same way `assert_indicator.py` reads a frame), and `assert_card` in the smoke script separates exit
code 2 - the frame is missing or unreadable, so nothing was measured, a note - from exit code 1 - the
card really is the wrong size, a failure.

## Auto cleanup: a day-old staged file is swept on launch (feature)

A download is written into the app's own staging folder and published into MediaStore from there,
and the staged copy is deleted on success. When a publish refuses the file - a gif asked for the
video folder, an image refused under Movies - the staged copy stays behind, and nothing ever removed
it. Those are the app's largest hidden cost: a few failed downloads can be gigabytes in a folder
nobody can see without root.

`AkCleanup.sweep` runs at the start of `App.onCreate`, before the engine is initialised, and deletes
files in `staging/video`, `staging/audio` and `staging/other` that have not been touched for a day.
Age is the rule because it needs no bookkeeping: a staged file untouched for a day cannot belong to a
download that is still running. A download that genuinely ran for more than a day would be swept and
re-fetched, which is a cheaper failure than a phone with no space left.

It logs `AKCLEAN removed=<files> bytes=<bytes>` every launch, including the zero, so a run can tell
"nothing to sweep" from "never ran". The smoke run plants a 2020-dated file in `staging/video` before
the app is first launched, and fails if it is still there afterwards or if the sweep logged nothing.

## The nav bar is drawn in blocks, like the logo (decided by him)

His words: "make them look more pixel". The three nav glyphs were smooth vector outlines sitting
next to a mark drawn on a 14x10 grid, which read as two languages on one screen. Home, Library and
More are now drawn on a 12x12 grid, one square per cell, the same way `ak_mark` is drawn - an arrow
into a tray, an open book with a spine, and the three lines two cells thick.

Only the glyphs change. Each drawable still fills the same 24dp box the vectors used, so the nav's
height, its underline, its selected and unselected colours and the tab labels are untouched; the
nav's own tint still colours the glyphs, which is why the paths are a single flat fill.

He was offered a version with Home left as it was, and chose all three.

## The duplicate warning, the size and the quality were already there - now they are checked

Three items on the feature list turned out to be built already, so the work is proof rather than
code, and each now has a check that will notice if it goes away:

- **duplicate warning**: `DownloadsAlreadyExistDialog` with its own strings ("Download already
  exists", "Do you still want to download?"). The smoke run now opens the same link a second time
  after it has been downloaded, presses DOWNLOAD, and fails unless the dialog's title is on screen.
- **size and quality preview**: `UiUtil.populateFormatCard` already prints the container, the
  quality note, the codec, the bitrate and the file size, marks an approximate size with `~` and
  tints it, and sums the chosen audio tracks' sizes into a video row. Nothing to build.
- **settings search**: proven earlier - a search of every settings screen for "Remove audio"
  returns no such entry.

## The API 36 job boots, and its first failure was the wait, not the promotion

First real run of `notifications-api36` (job 160283454035): the Android 16 image **booted in 35.5
seconds**, the APK built, installed and launched, and the script reached its assertion in about two
minutes. So the image is not the slow or flaky part - the whole job is about seven minutes including
the build.

It failed with "the dump names neither a promoted notification nor a short critical text", and the
shade frame had no card in it at all. That is a wait, not a verdict: the script pressed DOWNLOAD and
slept a fixed 25 seconds, then expanded the shade and photographed it. The script now waits for the
app's own notification to exist (polling `dumpsys notification` for up to 90 seconds) before it
touches the shade, and it fails with "no notification appeared within 90s of the press" when that is
the truth, which is a different failure from "posted but not promoted".

The job's upload step also found no files, so the next run prints its working directory and the
output folder before and after the shots, and the artifact path is absolute.

## The nav glyphs, second pass: thinner strokes, separable parts (his note)

At 24dp the first block glyphs were too heavy and too solid: the book read as a block, and Home's
tray was as thick as its arrow's shaft so the two merged into one shape. All three are redrawn on the
same 12x12 grid in the same 24dp box, with one-cell strokes wherever the glyph allows:

- **Home**: a two-cell shaft, a wider arrowhead, and a tray whose sides are one cell and open at the
  top, so the arrow separates from the tray it lands in.
- **Library**: the pages are outlined rather than filled, with a two-cell spine between them, and one
  line under both joins them into a book instead of two boxes. Outlined pages on their own still read
  as two rectangles at real size - that was checked by rendering the glyph at 24dp before shipping.
- **More**: the three lines drop from two cells to one, with a cell of air between them.

Nothing else moved: same 24dp box, same tint, same labels, same height, same underline.

## What's new: the first launch after an update says so, once (feature)

A person who updates has no way to know what changed: the changelog is three taps inside Settings and
nobody goes looking. `AkWhatsNew` stores the version code it has seen on every launch and answers
"was the stored one older?" - a first install stores the current code and answers no, because a new
install has nothing to catch up on and a dialog on the very first screen is noise.

When it answers yes, `MainActivity` shows one dialog with the version name, a "See what's new"
button and a "Later". The button opens the changelog screen inside Settings through a small
`open=changelog` extra, so the launch itself never touches the network: the changelog is fetched
only when someone asks for it.

The smoke run proves it without a second build: it pulls the app's own preferences file, rewinds
`last_seen_version_code` to 1, pushes it back and relaunches. It then requires the dialog on that
launch and requires that the *next* launch does not show it again.

## The nav glyphs are glass, and the bar is not (his pick)

He picked the first drawing: dark page, dark bar, glass in the glyphs only. Each glyph is now three
paths - a body at high opacity, a thin band of light along the top of every block, a band of shadow
along its bottom - in two states, selected (yellow) and unselected (ink).

The bands are a fifth of a cell, not a third: a third left too little body on a one-cell stroke and
the stroke read as a dotted line at 24dp, which is the size he judges them at.

The nav's icon tint is off (`app:itemIconTint="@null"`), because a tint flattens the three layers
into one colour. The two states come from a selector per item instead, so the colour still changes
with selection. The bar itself keeps its own dark colour - a translucent bar was drawn and shown, and
the unselected labels and the thin parts of Home and More washed out against a bright page.

**The switch is `AkNavStyle.GLASS`**, one constant in `ui/widget/AkNavStyle.kt`. False puts the plain
block glyphs back and restores the tint, which is the whole change.

## The tab underline travels in four steps (decided, 220ms)

The yellow bar under the selected tab used to glide: one 150ms translation with a decelerate curve.
It now moves in whole steps - four steps of 55ms, 220ms in all - which is the same language as the
ten-step progress bars and the typed-in mark: the line moves to a place, then to the next place.

Any travel in flight is cancelled before a new one starts, so a second tap mid-travel begins from
where the line actually is rather than fighting the first animation. The thickness, the width and the
yellow are untouched; the bar still lands 8dp above the bar's visible bottom.

## The card is posted on every Android version, and Android 16 is asked to promote it

The API 36 run settled what the extra branch was doing. On Android 16 the app took the
`Notification.ProgressStyle` path, which is the platform's own progress layout - not the render's
card - and the run photographed a shade with no card in it at all and a dump with no promotion in
it. So on the one version where the status bar chip exists, the design disappeared and the chip did
not appear either.

Now the card is built once and posted everywhere. On Android 16 the same card goes out through the
platform builder with `setRequestPromotedOngoing(true)` and `setShortCriticalText("42%")`, which is
what puts the percentage in the status bar; below 36 the compat builder posts the same card. One
card, two builders, and the promoted path no longer replaces the design.

## The update check names the repo 4.0 is released from, and the identity links name him

`UpdateUtil.getGithubReleases()` reads `api.github.com/repos/abdulrahm3nkhalil/ak-grab-app/releases`.
It never pointed at upstream - there is a comment there from the port saying so - but it pointed at
**ak-grab**, the repo where 3.0.71 lives, and that is the repo the 708 installed users' updaters read.
Two outcomes, both wrong: publish 4.0 there and those users are offered it and fail the signature
check; leave the line alone and 4.0 users compare themselves against 3.0.71 for ever and are never
offered a 4.0.x update. Each generation now updates inside itself.

The Settings "source code" and "license" links and the lyrics lookup's `User-Agent` named the
upstream project; all three now name `ak-grab-app` and AK Grab.

## Open decision at release time: which binaries ship, and who supplies them

The engine itself (yt-dlp) comes from yt-dlp's own releases, and the helper packages - ffmpeg,
aria2c, python, node, deno - are downloaded from **`deniscerri/ytdlnis-packages`**, the upstream
author's repo (`core/packages/*.kt`, `PackageBase.url`). That is the one path where a third party
supplies code that runs on his users' phones. Nothing changes tonight; it is a decision to make when
the release is cut, together with which packages the APK carries.

## Two harness faults that made the app look wrong

**Auto cleanup was never tested where the app looks.** The sweep deletes from
`FileUtil.getDefaultApplicationPath()/staging/<type>`, and that path is the app's *external* files
dir - `/sdcard/Android/data/<pkg>/files/AK Grab/staging/video` - not its private `files/` dir. Two
runs planted a 2020-dated file in the private folder, where nothing looks, and reported the app as
not sweeping. The plant now goes to the real path, and its 2020 timestamp is checked before the
result is trusted.

**The welcome intro was never photographed.** The onboarding loop taps first and shoots afterwards,
so the intro page - the one that is on screen at launch - never appeared in the recorded list and the
page-order assertion called a correct flow wrong. The page on screen before the first tap is now
recorded first.

## The promotion calls are made by name, because the SDK stubs do not have them

`setRequestPromotedOngoing` is unresolved against compileSdk 36 in this project's stubs - cb3a428
broke the build on it, which the Android CI caught in three minutes. The two promotion calls are now
made reflectively, inside `runCatching`: on a platform that has them the chip appears, on one that
does not the card is posted exactly as before. A build that does not compile is a worse outcome than
a chip that might not appear, and this is the only place in the app where a platform API is called by
name.

## The API 36 shade had no AK Grab row because the app was never allowed to post

The API 36 frame was the answer: the shade opened, the platform's own "Android System" row was there,
and the app's row was not - while `dumpsys notification` still listed it and the run's own poll found
it within five seconds. The dump also said why: `AppSettings: com.ak.grab importance=NONE`. A denied
`POST_NOTIFICATIONS` puts the app's channel at importance NONE, and a notification nobody may see is
not a notification.

That is correct behaviour for the app and a mistake in this job: the API 34 smoke run grants nothing
on purpose, to prove the app works with every permission denied, but the API 36 job exists to
photograph a card. It now grants `POST_NOTIFICATIONS` before launching and records the channel's
importance, so the next run tests promotion instead of testing the permission.

## The glass, second pass: solid body, lighter unselected ink (his pick)

Body alpha 0.92 -> 1.0 and the unselected ink #9AA3C4 -> #B9C2DE, with the light band at 0.34 and the
shadow at 0.38, so the bands read at 24dp instead of the body reading as mid grey. The bar stays
opaque: the translucent bar was drawn and shown, and it washed the unselected labels out.

## The last row of a list can be scrolled clear of the nav bar (defect, from the 200% frame)

The 200% frame showed a queue card running under the bottom bar with no gap, which means the last row
of any of those lists can sit under the nav and be unreachable. The three scrollable tab screens - the
downloads list, the library list and the More screen - now carry a 72dp bottom padding with
`clipToPadding="false"`, so the list scrolls its last row clear of the bar instead of under it. 72dp
is the nav's 64dp plus 8dp of air; the number is tied to the nav's height in `activity_main.xml` and
is commented there. Proven at 200% text, where the rows are tallest.

## One recording of the motion, in the order it is worth watching (his ask)

`scripts/motion-clip.sh` records the emulator's screen and drives the app through four beats in this
order: the AK mark typing itself in on the welcome intro, the tab underline travelling between tabs,
a download whose progress bar steps with its number, and the empty library's loop running and then
stopping when the tab is left.

It installs fresh on purpose - the intro only exists on a first launch, and a run that inherits an
installed app has nothing to record there. It is a `motion-clip` job of its own, `continue-on-error`,
so a recording that goes wrong cannot hold up the assertions. The recording is started before the
launch and stopped after the last beat; the cutting happens outside the runner, because the beats do
not land on a fixed clock.

## "It feels heavy" is answered with frame timings, not with an opinion

He watched the first clip and said the motion felt slightly heavy. A recording is not evidence about
the app: the first one was captured at 540x960 and 2 Mbps, which is a quarter of the emulator's own
resolution and a bitrate that smears every moving edge, so a slow-looking recording and a slow
animation look the same on it. Both had to be separated before anything was "fixed".

The app now reports its own frames. `AkTrace` writes one `AKMOTION` line per animation frame -
`<beat> step=<i> t=<uptimeMillis>` - for the three beats that were questioned: the tab underline's
travel, the progress bar's steps and the AK mark being typed in. It is off unless the launch intent
carries `ak.trace=true`, which only the motion-clip job passes, so a normal launch logs nothing. The
same job resets and reads `dumpsys gfxinfo` around each beat, because the app can only report the
frames it was given: the platform is the one that knows how many it threw away. `scripts/motion-timing.py`
turns the log into the interval per step and the dropped-frame count, and runs in the job so the
numbers are in the log and not only in an artifact.

The recording is now 720x1280 at 16 Mbps, so the next clip is judged on motion and not on compression.

## The mobile data warning asks once per session, before anything is queued

A download on a phone plan spends money the person did not agree to spend, and the queue is built to
keep going once it starts, so the moment to ask is before the first item is queued, not while it is
already pulling data. `AkNetwork.confirmOnMobileData` is called at the top of
`DownloadQueueUtil.enqueue`, which is the one place every download path in the app goes through -
the share panel, the home screen, the history's redownload, the retry from a failed row.

It answers true for everything except a metered connection that has not already been allowed in this
session. "Download anyway" is remembered until the app closes; "Wait for Wi-Fi" is not, so the next
attempt asks again. A warning that appears on every download stops being a warning and becomes a tax
on using the app, which is why the yes is remembered and the no is not.

The dialog needs an activity, and the queue is often started from an application context, so `App`
keeps the resumed activity in a weak reference for it. With no activity to ask from - a retry from a
worker, a share handled in the background - it does not block: nobody can answer a dialog about a
download they cannot see, and the session's own state is the best evidence available.

The emulator has no phone plan, so the smoke run forces the metered path with `ak.metered=true` and
proves the two answers in order: "Wait for Wi-Fi" stops the flow before the duplicate check, and
"Download anyway" carries it through to the duplicate dialog behind it.

## The glass ink was written into the drawables and the bar drew something else

The second pass put the unselected ink at #B9C2DE in the glyph drawables, and the frame from the next
run measured the bar at #8791B4 for the labels and #CAC4D0 for the glyphs. Neither is the ink that was
asked for. Two separate reasons, and both are the same mistake in different clothes: the value was
changed somewhere that is not what the device draws.

The labels take their colour from `@color/nav_item_tint`, whose unselected entry pointed at `ak_dim`
(#8791B4) - a colour every secondary label in the app uses, so the nav could not have moved it alone
anyway. There is now an `ak_ink` colour of its own for the bar.

The glyphs were being tinted by the platform. `app:itemIconTint="@null"` in the layout did not stop it:
the unselected glyphs came out #CAC4D0, which is Material's default `onSurfaceVariant` and appears
nowhere in this project's resources. A tint flattens the body, the highlight and the shadow into one
colour, which is exactly what the glass is not. `applyNavGlyphStyle` now clears the tint list at
runtime when the glass is on, and logs the resolved value next to the label ink.

`scripts/assert_nav_ink.py` reads the bar's strip off the frame and fails when the ink colour is not
there or the old one still is. Run against the frame that shipped, it reports 0 px of #B9C2DE and 1078
px of #8791B4. That is the defect in numbers, and it is now part of the smoke run.

## The build is a gate, not a sibling

Three runs died tonight on three small mistakes: a promoted-notification stub, a colour name defined
twice, and `NetworkCapabilities.transports()`, which does not exist under this project's compile SDK.
Each one was a two-line fix. Each one cost a whole run, because every emulator job built its own APK:
when the build was red there was no APK, so all seven emulator jobs failed too, and the frames and
timings that run existed for were lost with them.

The build is now a job of its own, and every emulator job needs it. If it is red they do not start at
all: one red tick and three minutes, instead of seven red jobs and twenty. If it is green they all
install the same binary from one artifact, which also stops seven identical Gradle builds running at
once on the same runner image.

The other half is not mechanised, because it cannot be here: there is no Android SDK, Gradle or Kotlin
compiler on the machine this code is written on, so a framework API name is only checked when CI
compiles it. Every framework call in a diff is now checked against the platform reference before the
push, not recalled. That is slower per commit and cheaper than a night.

## Why no download landed a file, and what the answer turned out to be

This section first said the cause was "there is no Python in the engine", on the strength of the run's
engine dump (`python binary path: <none>`). That was wrong, and the APK says so: the x86_64 debug build
bundles `lib/x86_64/libpython.zip.so` (25.5 MB) and `libffmpeg.zip.so`, and the app's own engine probe
answers `AKGRAB_ENGINE_VERSION=2026.12.12`. yt-dlp runs. The dump's file search is a hint about where a
separate binary would sit, not a verdict, and the probe - the app's own - is the verdict.

The real cause was two defects stacked, both in the app:

1. Opening the app while a download ran made `AkResume` requeue that download's own row. The worker
   restarted, `destroyProcessById` killed the engine mid-run, and the log read `read interrupted` a
   second later. The helper this project calls `isRunning` returns true only when **more than one** work
   is RUNNING, so with one download in flight it answered false. `AkResume` now queries
   `getWorkInfosByTag("download")` and checks `.any { it.state == RUNNING }` (88ec914).
2. `FileUtil.moveFile` could not create `Movies/AK Grab` under scoped storage, fell through to
   `DocumentsContract` with a filesystem path, threw `Unknown authority`, and the worker died before
   publishing. It now leaves the files staged and returns their paths so `publishToMediaStore` publishes
   them (ed03e4e).

With both fixed, run 51899201611 on ed03e4e lands a file on all three attempts:

    attempt 1: 71s, link_on_panel=1, file=NA - bipbop_16x9_variant.mp4, size=402079271
    attempt 2: 71s, link_on_panel=1, file=NA - bipbop_16x9_variant.mp4, size=402079271
    attempt 3: 71s, link_on_panel=1, file=NA - bipbop_16x9_variant.mp4, size=402079271

402,079,271 bytes, 71 seconds from the press, every time. The `NA - ` prefix is the title coming back
empty from the extractor on that URL; the file itself is complete.

Three smoke assertions still failed on that run, and none of them was a download: the mobile data case
assumed the emulator's network is metered (it is not, on this device), the resume case assumed `AkResume`
must be the one to pick a killed download up (WorkManager can restart the worker itself, and then the
file lands with no `AKRESUME` line), and the sweep reported `removed=0` without saying which directories
it looked at. All three are assertions about the harness, not the app, and are fixed in 157e2c7.

Where the Python and ffmpeg binaries come from at release time is still the third-party package download
(`deniscerri/ytdlnis-packages`), which is the user's decision and is not changed here.

## A row the queue is holding at launch is started, not only an Active one

The resume case kills the app four seconds into a download and checks that the next launch picks it up.
Run 51903021516 answered `AKRESUME: stale=0 requeued=0 started=false` and no file ever landed: the kill
had left the row at Queued rather than Active (the worker never reached it, or WorkManager cancelled it on
the way out), and the recovery only looked at Active rows. A Queued row nobody starts is the same corpse:
the worker runs when a person presses something, so it sits in the queue forever.

`AkResume` now reads every row the queue is holding in Active, Queued or QueuedPaused, sets them Queued
and starts the worker, and logs `stale=<active> queued=<n> requeued=<n> started=<bool>`. A Scheduled row
is left alone: the person asked for it to run later, and starting it at launch would run a download at the
wrong time.

## The launch recovery covers every state a kill can leave a row in

Run 51906934267 answered `AKRESUME: stale=0 queued=0 requeued=0 started=false` after a kill four seconds
into a download. The row was not Active and not Queued: the press inserts it at Processing while the
formats are fetched, and the queue's own list does not carry Processing rows. `AkResume` reads its own
query now (`getRecoverableDownloads`: Active, Queued, QueuedPaused, Processing) so the queue screen's list
keeps its meaning, and the resume case records what the queue held at the kill
(`resume-before-kill.txt`) so the next `stale=0` can be told apart from a press that queued nothing.

The stale-file case reports the same kind of gap: `run-as com.ak.grab ls` on the planted folder answers
`Permission denied` and the app logs `parentExists=false`, so the file the shell planted is not a staged
file the app ever had. The case now checks the app's own uid first and reports the limitation instead of
failing on a file the app cannot see.

The notification frames had the wrong test: a running card's `android.title` is "Downloading" and the
finished card's title is the file name, so waiting for a title called "Downloaded" never matched. The
section tests for "Downloading" now, and the expanded-card tap matches the finished row's own text
("Saved to", "Open file") as well as the app name.

## The queue frame and the resume kill were both racing a download that finishes in seconds

The emit line settled it: `statuses= table=6:Active,1:Error` and, four tenths of a second later, no row
6 at all. A successful download deletes its row (`dao.delete` on the way out), so on this runner the 30MB
file is gone from the queue almost immediately and the queue frame was photographed on an empty home
screen. The same thing made the resume case impossible to test: `press_download` waits for the panel to
close and can take twenty seconds, by which time the 30MB file had finished and its row was deleted, so
the kill landed after the download rather than four seconds into it. Both cases use the long HLS now,
which keeps a row in the queue for about a minute, and the worker logs
`AKGRAB_WORK: done id=<id> files=<n> paths=<...>` before it deletes the row, because a deleted row is the
only trace a finished download leaves in the queue.

## Feedback goes through the system chooser

The About section has a "Send feedback" row. It opens the system chooser with the app version, the Android
version and the phone already in the message and an empty "What happened:" line, and nothing leaves the
app until the person picks a destination. No address is invented for it: a made-up inbox would collect
messages nobody reads, which is worse than a chooser.

**Approved by the user** (relayed 26 December, 10:17am): he is fine with the chooser and no fixed address,
and asked for it kept exactly as built. This is his decision, not a gap filled by the build.

## A green run whose frame proved nothing

Run 51914659768 passed every job, and the expanded notification frame it produced shows only the Android
System rows: the section tapped the app's card, the card carries a content intent, and the tap opened the
app and cancelled the notification. The log said "tapped the app's notification row", the frame showed the
shade, and nothing failed. The row is dragged down now instead of tapped, and the case asserts that the
expanded frame carries the app's own text before it can pass.

## Two gigabytes of test video trips the emulator's own data warning

Run 51918451761 failed the duplicate case and the expanded card frame for one reason that has nothing to
do with the app: the shade carried "Data warning - You've used 2.08 GB of data", Android's own notification
about the emulator's mobile data cap. It sat above the app's card, so the drag reached the wrong row, and
later in the run it left the duplicate case's first download without a history entry to duplicate. The run
now disables mobile data and keeps Wi-Fi on, and the mobile data case forces the app's own metered flag
instead of depending on the network.

The card evidence is also the right frame now: the collapsed row is what a person sees, and that frame does
carry the app's card (`Big_Buck_Bunny_1080_10s_30MB`, `Saved to Movies/AK Grab`, `Open file`, `Share`). The
expanded picture is a second shot of the same card and is noted as covered when a system notification sits
above it, instead of failing on something the run cannot move.

## The card's width: what the platform gives, measured

The render's card is 377dp wide inside a 412dp screen. On the device, in a row that is 379.4dp wide, the
card fills 271.2dp: the decorated template keeps a column at the left it draws nothing in (52.2dp of row
background) and leaves 56dp at the right. The card cannot reach the row's edges from inside the content
container the template gives it.

Two levers are tried, both API 31+ and both measured on frames afterwards: the card asks for 377dp of
width, and it pulls itself 52dp to the left with a negative start margin. If the platform clamps either,
the frame says so and the number it clamps to is the answer.

The card also carries its own "AK GRAB" line again. It was left out while the decorated template was
expected to draw the app's name above the card; the frames show it draws nothing there, and the render has
that line inside the card, 16dp down from its top edge.

## The first download of a run failed because the harness had cut the network

Run 51927583490 left row 1 at Error with yt-dlp's own traceback in `queue-empty.txt`:

    FileNotFoundError: [Errno 2] No such file or directory:
    .../ytdlnis_cache/infojsons/d7e9a2c11798277567238video.info.json

The info json was never written because the fetch never got a network, and the run had already said its
traffic was on Wi-Fi: the check looked at a connectivity status flag, not at whether a packet comes back.
The ping result in the same artifact has no reply in it. The run now waits for a ping to come back before
the first download and fails the run if it does not.

## The card is drawn before it is built

`scripts/card-mockup.py` draws the card at 311.2dp with the real strings at the real size, at the device's
own 2.625 px/dp, inside the 379.4dp row the shade gives it, at 100% and at 200% text. It is a drawing tool,
not app code. The four decisions it encodes, and what each gives up:

1. The ring is 40dp instead of the render's 48dp, and the 8dp goes to the text column.
2. The percentage sits on the app-label line instead of owning a column at the card's right edge; that
   column was costing the title its width, and with it gone the file name fits whole at 100%.
3. The save path cuts at its start (`... AK Grab`), because a path says where it is going at its end.
4. The card's height follows the text with 74dp as the floor, so at 200% it grows to 99.4dp instead of
   clipping; the ring stays 40dp because it is a drawing, not type.

Nothing of this is in the app: it waits until the drawing has been seen.

## The card built for 311.2dp

The drawn card is the built card: ring 40dp, the label and the percentage on one line, the title cut at
its end, the path cut at its start, the height following the text with 74dp as the floor. The ring art is
still drawn in a 48dp box and the view scales it to 40dp; the difference is a 3.33dp stroke instead of the
drawn 3dp, which no frame will show.

At 200% text the path is not drawn at all (the parent's change, approved by the user): half a path says
nothing, and at that size the path belongs to the expanded card. The switch is `fontScale >= 1.5`, read
when the card is built, so a text-size change is picked up on the next progress update.

The percentage moved onto the label line, which is the change that buys the file name its whole width: at
311.2dp `Big_Buck_Bunny_1080_10s_30MB` fits uncut, where the old layout cut it.

The smoke run photographs the card at 200% (`12d-notif-large-text.png`) and asserts both halves: the label
and the file name are there, the path is not.

## API 36 gets the platform's progress notification, because the card cannot exist there

Two API 36 frames settled it: with promotion on the shade shows the app name and the URL, with promotion
off it shows the app name and "Downloading", and neither draws the card. The rule behind it is the target
SDK: with `targetSdk 36`, Android 16 replaces a fully custom notification with its standard template, and a
promoted Live Update may only be Standard, BigText, Call, Progress or Metric. A custom view can never be
promoted.

So API 36 builds `Notification.ProgressStyle` instead of the card, from the same numbers: the file name is
the title, the save path is the text, the percentage is the tracker with the app's yellow as its segment
colour and the AK ring as the tracker icon, and the short critical text is the number for the chip.
Everything below 36 keeps the card. What ProgressStyle cannot carry: the label line, the two-tone ink of
the card, the ring's own drawing as the layout's left column (it is a tracker icon, not a column), and the
path at full weight - it is one text line under the title.

## The run that had no network

One run failed six assertions and the first one was the truth: the ping never came back. Turning mobile
data off to keep Android's data warning out of the shade took the whole network down on that runner, so
the queue frame, the gif, the resume and the 200% card all failed on a machine with no network - each of
them reported as its own failure, which is the pattern that has wasted the most time tonight. The run
leaves the network alone now and fails outright when the ping does not come back, the duplicate case
downloads its own link first instead of relying on an earlier section, and both card cases wait for a real
percentage before the shutter instead of photographing the preparing state.

## The info json the app chose and the engine could not find

One smoke run failed its queue section with yt-dlp's own traceback:

    FileNotFoundError: [Errno 2] No such file or directory:
    .../ytdlnis_cache/infojsons/d7e9a2c11798285945405video.info.json

The app had just written that file for a request and then passed its path to the engine with
`--load-info-json`. A request that writes an info json and comes back with no formats deletes its own file,
so a second request that had picked the same file in its walk could be handed a path that no longer exists.
The load now requires `exists()` as well as the age check, and falls back to writing a fresh info json.

The network probe in the harness is `dumpsys connectivity` looking for VALIDATED, not a ping: this image
answers 8.8.8.8 with 100% packet loss while every download in the same run succeeds.

## A stale file the app can actually delete, a disk that looks full, and a sound that starts a stream

The cleanup case could never pass because the file it planted belonged to the shell user: the app's delete
was refused, and the run read a permission problem as a broken sweep. The app now writes that file itself
(`ak.plant-stale`), dated two days back, and the next launch's sweep is a real test.

The full disk case does not fill a disk: `ak.free-mb` tells the app how much room it has, which is the same
path StatFs feeds, and the assertion is the app's own line `AKSPACE freeMb=10 action=refused` plus nothing
queued. `ak.free-reset` puts the real disk back.

The two sounds cannot be heard by a run, but the audio system can be made to answer: SoundPool returns 0
when a stream does not start, and the app logs the id it got back - `AKSOUND key stream=<id>`. A non-zero
id on the press and on the finish is the strongest evidence a machine can give that they play.

The size and quality preview is implemented (the panel reads yt-dlp's `filesize`/`filesize_approx` and shows
`?` when neither is there), but the smoke run's test links report neither, so the frame shows `?` on every
format. That is not proof, and it is not a defect in the panel: it needs a link that carries sizes.


## The APK he installs is signed with a key that stays, and the key is not in the repo

Both repositories are **public** (`ak-grab-app` and `ak-grab`, checked with the API, not assumed), and the
release is meant to be public because the app is GPL. A signing key in that history would be a key anyone
can read, for ever, so it is not in git and never was: it lives outside the tree, `.gitignore` carries
`/signing/`, and the build reads it from a repository secret.

The workflow writes `signing/ak-release.jks` and `keystore.properties` from four secrets
(`AK_KEYSTORE_B64`, `AK_KEYSTORE_PASSWORD`, `AK_KEY_ALIAS`, `AK_KEY_PASSWORD`), builds, prints the
certificate that actually signed the APK with `apksigner verify --print-certs`, and deletes both files in
an `always()` step. With no secret the build still runs and signs with the runner's own debug key - an APK
that installs but cannot update over the last one - and the certificate step says so in the log, so a run
can never quietly ship the fallback.

The vault cannot help the build: it belongs to this agent, and a GitHub runner has no way to read it. The
four values have to reach the repository once, and that is a paste in the GitHub UI.

## The review's severity-1 findings, fixed

1. **A publish that wrote nothing deleted the download.** `publishToMediaStore` treated a null stream
   and a short copy as success, marked the row not-pending and deleted the staged original, leaving a
   0-byte item in Movies and no other copy. The bytes that arrive are now compared with the file's own
   length; a short or empty write deletes the MediaStore row and falls through to the folder path.
2. **Android 7 to 9 downloads never reached the gallery.** `publishToMediaStore` returns the staged path
   below Android 10, and `WRITE_EXTERNAL_STORAGE` was declared with `maxSdkVersion 28` but never asked
   for. `BaseActivity.askPermissions` asks for it on API 28 and below, and `ShareActivity` asks too
   because a share never passes through MainActivity. **Not provable on the emulator**: the harness runs
   API 34 and 36, where the permission does not exist and the MediaStore path is the only path.
3. **A download he never asked for started at launch.** `AkResume` requeued `Processing` rows, which is
   the state of a card whose formats are still being fetched - open a link, close the app before choosing
   a quality, and it downloaded at the default format. Those rows are deleted on recovery now.
4. **A paused queue resumed itself at launch.** `QueuedPaused` is out of the recoverable set; the app
   already has exactly one thing that resumes a paused row and launching the app is not it.
5. **The two new guards refused in silence.** The mobile-data question and the disk-space check return
   their reason in `Result.message`, and every caller threw it away. `queueDownloads` - the one place
   every download passes through - shows it, so the sheet, history, saved, errored and queued entry
   points all say why nothing started.
6. **Two sounds for every finished download.** The finished channel was IMPORTANCE_HIGH with the system
   sound while the app also played its own stamp. The channel has `setSound(null, null)` and a new id
   (`3b`), because a channel's sound is fixed at creation and an existing install would keep the noisy one.
