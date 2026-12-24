# YTDLnis fork - build notes (build box)

Fork source: deniscerri/ytdlnis, tag v1.9.1.1, commit 2bec7edf34801c4a633223023a229c2ad591776d
(published 2026-10-19). Clean clone, no submodules.

## Toolchain that works
- JDK 17 (Temurin), Gradle 8.13 via the project wrapper, AGP 8.13.2, Kotlin 2.3.0.
- SDK: platforms;android-36, build-tools;36.0.0 (hand-installed from dl.google.com, with
  generated package.xml so AGP accepts them; sdkmanager's download path is unusably slow here).
- local.properties with sdk.dir is required by this project's build script.

## Environment tuning applied to gradle.properties
- Upstream asks for -Xmx4096M and a 2048M Kotlin daemon. On this box (2 GB RAM, 1 vCPU) that
  guarantees a killed daemon.
- Current setting: -Xmx700m, MaxMetaspaceSize 384m, SerialGC, Kotlin in-process,
  parallel=false, workers.max=1, caching=true, configureondemand=true, jetifier=false.
- android.enableJetifier was on upstream; turned off (AGP 8 does not need it here).

## Measured outcome (the important part)
- The build configures, resolves all dependencies, and passes manifest, resources, data
  binding, KSP and locale generation.
- It stops at :app:compileFossDebugKotlin. All 259 Kotlin/Compose files of the app are in that
  one module; :common, :library and :ffmpeg contain no Kotlin, so the compile cannot be split.
- Measurements, single build JVM:
  - -Xmx512m, in-process: survives, peak RSS ~648 MB, compile does not finish in a ~110 s window.
  - -Xmx700m, in-process: survives, same outcome, no OOM.
  - -Xmx900m / -Xmx1200m, in-process: "Gradle build daemon disappeared unexpectedly" at 8-100 s
    (box free memory dropped to 100-190 MB with load average 2.4 on one vCPU).
  - Kotlin daemon strategy (two JVMs, 700m + 900m): Gradle daemon killed within ~70 s.
- No incremental state is written: app/build/tmp/kotlin-classes stays at 0 .class files after
  every window, so each attempt restarts the cold compile from zero.
- There is a hard per-call ceiling of about two minutes here and detached processes are blocked,
  so a cold compile that needs more than one window cannot finish.

## What would unblock it
- A single uninterrupted run of roughly 10-15 minutes, or a box with 4 GB RAM and more than one
  vCPU. The project itself asks for 4 GB of heap, which is the clearest signal of its appetite.

## Identity work, when the build is green
- App name: strings/locale config; launcher: 14 adaptive icon variants (light, dark, themed,
  blue, green, round) under res/mipmap-anydpi-v26 plus the density PNG/WebP sets.
- Palette and type: ThemeUtil.kt plus the Compose theme files.
- Package rename com.deniscerri.ytdl -> com.ak.grab: 261 source files reference it, plus the
  manifest, FileProvider authorities, database name and preference keys. Do it as its own
  commit, after the visual identity, so a build failure is never ambiguous.
- Licence: keep LICENSE, keep upstream copyright headers, add NOTICE-style credits, rewrite
  README to state it is a modified fork of YTDLnis with a link upstream, publish the source.
  13 translated READMEs also name YTDLnis and need the same treatment or removal.

Nothing was published, no keystore was created, and the upstream repo was not touched.

## Running a build on the local box (tuning kept out of the repo)

`gradle.properties` is left at upstream values so CI behaves normally. The local box needs
these overrides, passed on the command line rather than committed:

    ./gradlew -Dorg.gradle.jvmargs="-Xmx1000m -XX:MaxMetaspaceSize=384m -XX:+UseSerialGC -Djava.security.egd=file:/dev/./urandom" \
              -Pkotlin.compiler.execution.strategy=in-process \
              -Porg.gradle.parallel=false -Porg.gradle.workers.max=1 \
              assembleFossDebug

The cold compile still needs three to four minutes of uninterrupted time, which this box
cannot provide in one call. A GitHub runner does it in one go; that is what
`.github/workflows/android.yml` is for.

## Deliverables in this fork, ready to commit

- `NOTICE` - fork attribution plus third-party credits (YTDLnis, youtubedl-android,
  yt-dlp, Python, ffmpeg, AndroidX).
- `README.md` - attribution block at the top: modified fork of YTDLnis, upstream link,
  GPL-3.0, source published.
- `LICENSE` - upstream GPL-3.0, untouched.
- `docs/IDENTITY-MAPPING.md` - the restyle, file by file, with the real hex values.
- `.github/workflows/android.yml` - replaced upstream's; builds all three flavours
  (github, foss, izzy), uploads per-flavour APK artifacts and mapping files, signs only
  when the signing secrets exist.
