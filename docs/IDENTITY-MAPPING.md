# AK Grab identity mapping

What has to change to make this fork look like AK Grab, named file by file, with the
values taken from the shipped AK Grab 3.0.71 rather than invented.

Source of truth for the look: the recovered AK Grab front end,
`assets/www/style.css` (CSS variables) and `res/mipmap-*` (launcher), plus
`res/values/colors.xml` (`ak_bg`, `ak_yellow`).

---

## 1. Palette

AK Grab's own variables, exactly as shipped:

| AK Grab variable | Hex | Role |
| --- | --- | --- |
| `--bg` | `#0B0E17` | app background, also `ak_bg` in the APK |
| `--bg2` | `#0F1424` | raised background |
| `--panel` | `#171D31` | card / panel surface |
| `--panel2` | `#1F2740` | nested surface, inputs |
| `--ink` | `#E9EDF9` | primary text |
| `--dim` | `#8791B4` | secondary text, hints |
| `--yellow` | `#FFD23F` | accent, also `ak_yellow` in the APK |
| `--yellow-d` | `#B98A00` | pressed / darkened accent |
| `--green` | `#43E07A` | success, progress |
| `--red` | `#FF5F56` | error, destructive |
| `--line` | `#2C3557` | dividers, outlines |

Mapping onto the Material 3 roles this app actually uses (it is Material 3 XML themes,
not Compose):

| Material role | AK Grab value |
| --- | --- |
| `colorPrimary` | `#FFD23F` |
| `colorOnPrimary` | `#0B0E17` |
| `colorPrimaryContainer` | `#B98A00` |
| `colorOnPrimaryContainer` | `#0B0E17` |
| `colorSecondary` | `#43E07A` |
| `colorOnSecondary` | `#0B0E17` |
| `colorSurface` / `android:windowBackground` | `#0B0E17` |
| `colorSurfaceVariant` | `#171D31` |
| `colorSurfaceContainerHigh` | `#1F2740` |
| `colorOnSurface` | `#E9EDF9` |
| `colorOnSurfaceVariant` | `#8791B4` |
| `colorOutline` / `colorOutlineVariant` | `#2C3557` |
| `colorError` | `#FF5F56` |
| `colorOnError` | `#0B0E17` |

### Files

- `app/src/main/res/values/colors.xml` - holds the `*_md_theme_light_*` and
  `*_md_theme_dark_*` sets for each colour family. Add an `ak_md_theme_light_*` and
  `ak_md_theme_dark_*` set with the values above. Also change `icon_bg` / `icon_fg`
  (currently `#FFFFFF` / `#db2e2e`) to the AK values.
- `app/src/main/res/values/themes.xml` - defines seven families:
  `Theme.Blue`, `Theme.Green`, `Theme.Monochrome`, `Theme.Orange`, `Theme.Purple`,
  `Theme.Red`, `Theme.Yellow`, all parented on `BaseTheme`
  (`Theme.Material3.Light.NoActionBar`). Add `Theme.AK` following the same shape, and
  set it as the default in the theme preference so a fresh install lands on it. Keeping
  the other families is deliberate: the app ships a theme picker and removing them is a
  feature removal, not a restyle.
- `app/src/main/res/values/styles.xml` - check for hardcoded colours in dialogs, snackbars
  and preference rows that would fight the palette.

### One trap, worth knowing before it bites

`app/src/main/java/com/deniscerri/ytdl/util/ThemeUtil.kt` line ~102 calls
`DynamicColors.applyToActivityIfAvailable(activity)`. On Android 12 and later that
replaces the palette with the wallpaper-derived one, so the AK Grab colours would simply
not appear on most modern phones. Either gate it behind a setting that defaults to off,
or skip the call when the AK theme is selected. This is the single change most likely to
make the restyle look like it did nothing.

---

## 2. Typography

AK Grab ships three typefaces, recovered from the APK at `assets/www/fonts/`:

| File | Size | Use |
| --- | --- | --- |
| `AKPixel-Regular.ttf` | 12 KB | UI body in the original |
| `AKPixel-Bold.ttf` | 11 KB | headings, numbers, buttons |
| `NotoKufiArabic.ttf` | 434 KB | Arabic text |
| `PressStart2P-Regular.ttf` | 118 KB | present in the original, heavier pixel face |

Plan:

1. Copy the `.ttf` files into `app/src/main/res/font/` (that directory does not exist yet;
   creating it is all that is needed). Android resource names must be lowercase with
   underscores: `akpixel_regular.ttf`, `akpixel_bold.ttf`, `noto_kufi_arabic.ttf`.
2. `app/src/main/res/values/themes.xml` - set `android:fontFamily` and the Material 3
   `textAppearance*` attributes to the pixel face for headings, and keep a readable face
   for body text.
3. Legibility caution, said plainly: AKPixel and PressStart2P are pixel fonts designed for
   short labels at small sizes. Used for paragraphs of settings text they cost real
   readability, especially in Arabic. Recommendation: pixel face for headings, numbers,
   buttons and the download row; a normal face for body copy and anything long.

---

## 3. Launcher icon

31 files. AK Grab's launcher is an adaptive icon: background `@color/ak_bg`, foreground
`@mipmap/ic_launcher_fg`, monochrome `@mipmap/ic_launcher_mono`, with PNGs at five
densities. The fork's equivalents:

Adaptive definitions in `app/src/main/res/mipmap-anydpi-v26/` (11 files):
`ic_launcher.xml`, `ic_launcher_dark.xml`, `ic_launcher_light.xml`,
`ic_launcher_themed.xml`, `ic_launcher_themed_dark.xml`, `ic_launcher_blue.xml`,
`ic_launcher_green.xml`, and the six `ic_launcher_round*` equivalents.

Vector layers in `app/src/main/res/drawable/` (7 files):
`ic_launcher_background.xml`, `ic_launcher_background_dark.xml`,
`ic_launcher_background_light.xml`, `ic_launcher_foreground.xml`,
`ic_launcher_foreground_large.xml`, `ic_launcher_foreground_blue.xml`,
`ic_launcher_foreground_green.xml`.

Raster fallbacks at five densities (10 files): `mipmap-mdpi|hdpi|xhdpi|xxhdpi|xxxhdpi`
each holding `ic_launcher.png` and `ic_launcher_round.png`.

Approach: put AK Grab's foreground and monochrome art into the `*_foreground*.xml` and
`*_background*.xml` layers (vector, so it scales), point every adaptive variant at the
same AK layers with `@color/ak_bg` as the background, and replace the ten raster PNGs
with renders at 48/72/96/144/192 px. The blue/green/light/dark variants can collapse to
the AK art; they exist for the colour-themed launcher on Android 13+, and leaving them
pointing at upstream art is how a fork ends up with two identities on the home screen.

---

## 4. Name and labels

- `app/src/main/AndroidManifest.xml` line 51: `android:label="YTDLnis"` -> `"AK Grab"`.
  It is a literal there, not a string resource.
- The activity labels `@string/terminal` and `@string/quick_download` are feature names,
  leave them.
- `fastlane/metadata/android/en-US/images/icon.png` is the store listing icon and is also
  the image the upstream README shows at the top; replace it or the README still shows
  YTDLnis.

---

## 4b. Footer credit (he asked for this explicitly, do not drop it)

The old app carried a developer credit in its footer, and it was fed to the WebView from
`Bridge.java` lines 41-42 of the recovered source:

    public static final String DEV_NAME = "Abdulrahman Khalil";
    public static final String DEV_URL  = "https://www.facebook.com/share/196MSWHufz/";

and surfaced in `status()` at lines 909-910 as `devName` / `devUrl`, which the front end
rendered as **"MADE BY ABDULRAHMAN KHALIL"** with the name linking to `DEV_URL`.

Where it goes in the fork:

- `app/src/main/res/values/strings.xml`: add `dev_credit` = `MADE BY ABDULRAHMAN KHALIL`
  and `dev_url` = `https://www.facebook.com/share/196MSWHufz/`.
- `app/src/main/res/xml/root_preferences.xml`: the About category starts at line 61
  (`<PreferenceCategory android:title="@string/about">`). Add a `Preference` there with
  `android:title="@string/dev_credit"` and `android:summary="@string/dev_url"`.
- `app/src/main/java/com/deniscerri/ytdl/ui/more/settings/MainSettingsFragment.kt`: the
  about section starts around line 138. Wire the new preference to
  `startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(getString(R.string.dev_url))))`.
- Keep the credit visible without hunting: the About category is the natural place, and
  the old app showed it in the main footer, so a second placement on the home screen
  footer is closer to the original.

One risk worth flagging: `facebook.com/share/...` links are share links and can rot or
land on a login wall. It is the exact URL he asked for, so it ships as given, but if it
ever stops resolving the fix is one string, not a code change.

---

## 5. Package rename, as its own commit

`com.deniscerri.ytdl` appears in 261 source files plus these non-code places:

- `app/build.gradle`: `namespace` and `applicationId`.
- `AndroidManifest.xml`: component names, the FileProvider authority, and any
  `<data android:scheme>` deep links.
- `res/xml/*_paths.xml` (FileProvider paths) and anything referencing the authority.
- The Room database name and the SharedPreferences file name, if they are hardcoded.
- Any `BroadcastReceiver` action strings prefixed with the package.

Do this as a separate commit after the visual identity is in and building, so that a
failure is unambiguous. Sequence: rename, build, install, confirm the app opens, confirm
downloads still write to the same folder. Note that a new applicationId means a fresh
install, not an upgrade, and any data in the old app is not carried over.

---

## 6. What to look at once it builds

1. Launcher: icon on the home screen, long-press menu, themed icon on Android 13+.
2. First launch: background `#0B0E17`, accent `#FFD23F`, no wallpaper-derived colours.
3. Settings: the theme picker still works and the AK theme is the default.
4. A download row: progress bar in `#43E07A`, error state in `#FF5F56`.
5. Arabic: switch the device language and confirm NotoKufiArabic is used and nothing clips.
