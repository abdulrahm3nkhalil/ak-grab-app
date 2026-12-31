# Releasing AK Grab

This is the whole path from a branch to a published APK, written so that it can be done by someone
who has never seen this project and without anything but a terminal, a browser and the key. It is the
path that was actually walked for 4.0.0 through 4.0.3; if a step here is wrong, the step is what is
wrong, not the release.

Two rules sit above everything else in this file:

1. **One release a week, on Sunday.** The cadence is the user's, and breaking it is his decision.
2. **The APK that ships is signed with the app's own key, and the certificate is read out of the APK
   before it goes anywhere.** A CI artifact is never published, however green the run is. If the
   certificate is not the one in `docs/RELEASE-SIGNING.md`, that is a stop, not a warning.

## 1. The toolchain

| What | Version | Where it comes from |
| --- | --- | --- |
| JDK | 17 | `actions/setup-java@v4`, `temurin` |
| Android SDK | platform 34, build-tools as installed on the runner | preinstalled on the GitHub runner image |
| Gradle | the wrapper in the repo (`./gradlew`) | Gradle 8.13 |
| Python engine | bundled into the APK by the build, version pinned in the dependency list | unpacked on first launch by the app |
| Runner | `ubuntu-24.04` | GitHub-hosted |

Nothing else is needed. The app's downloader is a Python build of yt-dlp shipped as a dependency; a
release does not install or update it by hand.

## 2. Bump the version

`app/build.gradle`, first lines:

```groovy
def versionMajor = 4
def versionMinor = 1
def versionPatch = 0
def versionBuild = 0   // bump for dogfood builds, public betas
```

`versionCode` is derived from those four numbers, so it only ever goes up. `versionBuild > 0` appends
`.N` to the name and is for dogfood builds, not for a public release. The APK is named
`AK-Grab-<versionName>-<abi>-<variant>.apk` by the build.

Commit the bump on its own, so the commit a release is cut from is the commit that carries the number.

## 3. Build the APK that ships

Two ABIs, not four. The universal build with x86 in it is roughly 287 MB; the shipping set is:

```bash
./gradlew --no-daemon assembleGithubRelease -PakAbis="arm64-v8a,armeabi-v7a"
```

The APK lands in `app/build/outputs/apk/github/release/`. In CI the same build runs in the `apk` job of
`.github/workflows/emulator.yml`, and a dispatch takes the ABI list as the `release_abis` input:

```bash
gh workflow run emulator.yml --ref <branch> \
  -f release_abis="arm64-v8a,armeabi-v7a" \
  -f jobs="apk-only"
```

`jobs` takes a comma-separated list of job names, or `all`. A dispatch that names only the jobs it
needs boots only those emulators; nineteen at once starve the runners and the ones that lose the race
fail with whatever their first assertion happened to be.

**The asset is the universal APK, and it must be the two-ARM one.** The build makes three files: the
arm64 split, the armeabi-v7a split, and the universal. Publish the universal. It is 112 MB with the
two ARM sets and it is the file 4.0.3 shipped, so an update installs over it. The splits carry a
higher versionCode than the universal (401000004 against 401000000 for 4.1.0, because Gradle adds an
ABI number to each split), and Android will not install a lower versionCode over a higher one: a
release published from a split cannot be replaced by the universal without an uninstall. One APK per
release, and it is the universal.

Until 8af48a47 the `release_abis` input only decided which split APKs were built; the universal took
every ABI the native libraries carried and came out at 214 MB with x86 and x86_64 inside. The release
variant now drops the lib directories that are not in the requested set, so the universal comes out at
112 MB. Debug keeps all four, because the emulator runs x86_64.

## 4. Sign it with the app's key

The build signs with `keystore.properties` if that file exists in the repository root:

```
signingConfig.storeFile=<path to ak-release.jks>
signingConfig.storePassword=<password>
signingConfig.keyAlias=akgrab
signingConfig.keyPassword=<password>
```

Without it the release APK comes out **unsigned** and the build says so. CI then signs it with a
throwaway debug key only so the emulator can install it — that APK cannot be published, because a
debug-signed APK cannot install over a release-signed one and a follower would see "package conflicts
with an existing package".

So sign the artifact yourself, from the file that ships:

```bash
zipalign -f -p 4 AK-Grab-<version>-arm64-v8a-release-github.apk aligned.apk
apksigner sign --ks ak-release.jks --ks-pass pass:<password> --ks-key-alias akgrab \
  --out AK-Grab-<version>-universal.apk aligned.apk
apksigner verify --print-certs AK-Grab-<version>-universal.apk
```

The last command prints the certificate. Its SHA-256 must be the fingerprint in
`docs/RELEASE-SIGNING.md`. Anything else stops the release.

Where the key lives, and where its copies are:

- The keystore file `ak-release.jks` (PKCS12, alias `akgrab`) and its base64 twin.
- A copy in the owner's Google Drive, in the folder **AK Grab signing**, not shared.
- The password is in the owner's vault, and in the repository's CI secrets, never in the repo.

No secret value, and no hash of one, belongs in this repository. If a keystore, a password, a token
or a base64 of either ever appears in a commit, that commit must not be pushed.

## 5. The gates

Nothing is published until all of these are green on the exact commit being released:

1. **Android CI** (`.github/workflows/android.yml`): the app builds for every flavour, the unit tests
   pass.
2. **The emulator smoke** (`.github/workflows/emulator.yml`, job `smoke`): the whole behavioural
   suite against the debug build — the panel, the queue, the notification card, storage, the cut
   sheet, the settings, the shortcut intents. It is long; its own `timeout-minutes` is what stops it,
   so if it ends "cancelled" rather than "failure", the suite outgrew its ceiling and no case after
   that point ran.
3. **The release smoke** (job `release-smoke`): the same install-and-download path on the *release*
   build, because R8 is the only thing that can break a name the app reaches at runtime.
4. **The release dex check**: the release build must not carry the `ak.*` harness switches. The `apk`
   job asserts it.
5. **The signature check from section 4**, on the signed file.

A red gate is a stop. A skipped gate is not a pass, and neither is a cancelled one: `cancelled` on
these jobs almost always means the job's own `timeout-minutes` ran out, so the cases after that point
never ran. `release-review` in particular reaches its verdict line and then can sit until something cancels it,
because something it started is still holding the step open; if its log contains
"release error review: no fatal exception in any step" before the cancellation, the verdict is what it
says and the cancellation is the harness, not the app. That step now has its own 20-minute cap
(`timeout-minutes` on the step, inside a 30-minute job), so it ends and the report and upload steps
still run instead of the job sitting on the ceiling: on 31 December it burned four 60-minute ceilings
in a day for verdicts it had already printed within six minutes.

## 6. Publish

The release lives on `abdulrahm3nkhalil/ak-grab`, not on the app repository:

1. Create a draft release, tag `v<versionName>`.
2. Attach exactly one APK: `AK-Grab-<versionName>-universal.apk`. One APK per release, always — never
   a second asset, and never a version-free copy alongside it, because two files that differ only in
   name are two different answers to "which one do I install".
3. Notes: what changed, in the user's words, and the install-over note if the signature changed (it
   must not).
4. Publish on Sunday, on schedule, without waiting for the owner's reply. The weekly updates do not
   stop and do not wait: he said so on 31 December, that the weekly work on the updates never pauses.
   He is shown the notes and the build; the release still goes out. The one exception is a release he
   has explicitly asked to see first, and only that one waits for his word.

Then check the update path from inside the app: the app reads `ak-grab`'s releases for its version
check, so a published release is what makes "there is a new version" appear on a phone.

## 7. After a release

- Move the shipped commits to `main` in the weekly cycle; do not merge documentation branches to
  `identity` outside it.
- Keep `docs/STATUS.md` current, because it is the one page a future release starts from.
- The next Sunday's release starts at section 2.

## 8. When something is wrong

- **The certificate is not the release certificate**: stop. Do not publish, do not "fix it later".
  Report it, with the certificate the APK actually carries.
- **A gate fails on a commit that is otherwise ready**: fix the commit, or drop the change. Do not
  publish a build with a known red gate and a note.
- **The keystore is missing**: nothing can be published. A build signed with another key cannot
  install over the last release. Find the copy in the Drive folder before anything else.
