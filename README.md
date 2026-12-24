> **This is a modified fork of YTDLnis.**
>
> AK Grab is built on [YTDLnis](https://github.com/deniscerri/ytdlnis) by deniscerri,
> forked from tag `v1.9.1.1` (commit `2bec7edf`). The download engine, the UI structure
> and the feature set are upstream work. What this fork changes is the application
> identity: name, icon, colour scheme, typography, the package name, how files are saved,
> and how permissions are asked for.
>
> Upstream project: <https://github.com/deniscerri/ytdlnis>
>
> Both YTDLnis and this fork are licensed under the GNU General Public License v3.0.
> The full text is in [LICENSE](LICENSE) and the third-party credits are in
> [NOTICE](NOTICE). If you redistribute this app you must do so under GPL-3.0 and you
> must make the corresponding source available.

# AK Grab

An Android downloader for video and audio, with a pixel-art look. You share a link to it
from any app, pick a quality, and it saves the file to your phone.

- package name: `com.ak.grab`
- version: see `app/build.gradle`
- minimum Android: 7.0 (API 24), target API 36

## What this fork changes

- the app identity: name, icon, palette, typography, package name
- downloads are staged in app storage and published into MediaStore, so no storage
  permission is needed on Android 10 and up
- permissions are asked at the moment they are needed, not on a welcome screen
- the app asks for no all-files access and no media-read permission

Everything else is upstream behaviour.

## Build it yourself

Requirements:

- JDK 17
- Android SDK with build-tools 34.0.0 or newer, and platform 36
- no other setup; the Gradle wrapper is included

```bash
git clone https://github.com/abdulrahm3nkhalil/ak-grab-app.git
cd ak-grab-app
echo "sdk.dir=$ANDROID_SDK_ROOT" > local.properties
./gradlew assembleGithubRelease
```

The APK lands in `app/build/outputs/apk/github/release/`. Per-ABI splits are produced
as well; the arm64-v8a split is the one to publish.

Flavors: `github`, `izzy` and `foss`. They differ only in the download-engine package
they bundle and in update behaviour. Debug builds of all three are what the emulator
tests run against.

## Where the source lives

The source for every released APK is this repository, at the commit the release was
built from. Each release notes the commit. GPL-3.0 requires that the corresponding
source stays available for as long as the binaries are distributed.

## Known issues

- a download from YouTube can fail on a datacenter or VPN IP, because YouTube gates
  them. This affects the CI emulator, which is why the automated run proves the engine
  with a direct invocation and a plain HTTP file rather than a YouTube download
- a download interrupted by the app being killed stays in the queue until it is
  restarted by hand
- themed icons need Android 13 or newer and a launcher that supports them

## Personal use

AK Grab is for personal use. You are responsible for what you download and for the
rights involved.
