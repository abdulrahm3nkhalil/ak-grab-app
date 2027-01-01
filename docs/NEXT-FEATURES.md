# The two items after 4.1.0

**State, 2 January.** Item 1 is built and CI is green on it in all four jobs (ebd6f895); its proof
in the smoke is the next run, because the case had been passing on the placeholder row rather than on
a real one. Item 2 is half done: lrclib and lrc.red are wired and lrc.red is proven by unit tests
against the live shapes, YouTube Music is not wired at all because its endpoint has not been verified
against the live service and a guess in that slot would answer with the wrong song.

Both were asked for on 31 December, after the 4.1.0 asset was already cut and signed. The rule that
governs them: anything green before Saturday night goes into the release, anything else goes to the
next week, and the release is never delayed for either.

## 1. Audio only, from a direct mp4 link

What happens today: a direct media link (`https://.../video.mp4`) is extracted by yt-dlp's generic
extractor and comes back as **one** format. `DownloadBottomSheetDialog` decides whether the panel is
audio-only with `formats.none { !it.format_note.contains("audio") }`, which is false for that single
video format, so the panel offers a video row and nothing else. There is no way to keep the sound and
throw the picture away, which is the whole point of pasting a direct link for a lot of people.

The download side already knows how to do it: `YTDLPUtil` adds `-x` whenever the chosen format is an
audio one (`YTDLPUtil.kt:1334` onward), and the container decides the extension. Nothing new is
needed in the worker.

The change is therefore in the panel, and it has to be small:

1. When the result has exactly one format and that format is a direct media file - an http(s) URL
   that is not a page, with a video codec and an audio codec both present - add one synthetic row
   beside it: `format_id = "ak-audio"`, `format_note = "audio"`, `ext = "m4a"`, `vcodec = "none"`,
   `acodec` copied from the source, and the same filesize where the extractor gave one.
2. Choosing it must make the download run with `-x` and no `-f` that only matches a video stream:
   `-f bestaudio/best` is the shape that works for a single-file source, because there is no
   separate audio stream to select and `best` is the file itself.
3. Everything else stays: the panel's groups, the DOWNLOAD button, the queue row and the
   notification are untouched.

How it will be proven, in the smoke, with the fixture server that is already there: paste a direct
mp4, open the panel, confirm the audio row is on it, choose it, and assert that the file that lands
is audio-only - one stream, `aac`, no video stream, in the app's audio folder - which is the same
ffprobe shape the gif case already uses.

## 2. More lyrics providers, with closer matching

What happens today: `LrcLibUtil` is the only provider (`https://lrclib.net/api`), it searches by
title and artist, and it accepts a match within five seconds of the track's length. When lrclib has
nothing, the lyrics screen has nothing, however well known the song is.

What it becomes: a small provider list behind the same `Lyrics` shape the screen already consumes, so
the screen does not change:

1. lrclib first, as today - it is the one with synced lyrics and the one that already works.
2. lrc.red second, for the tracks lrclib misses.
3. YouTube Music last, matched by the track's own metadata and its duration, because it is the
   provider most likely to have a song at all and the least likely to be exactly right.

Matching gets stricter rather than looser: the existing five-second tolerance stays for a synced
result, a plain-text result has to agree on the artist as well as the title, and the provider that
answered is recorded on the `Lyrics` object so the screen can say where a lyric came from instead of
presenting all three as one source.

Both providers are plain HTTP with no key, which is what makes this a code change rather than an
account: lrc.red serves `https://lrc.red/api/search?q=`, YouTube Music is read through the same
endpoint the web player uses.

How it will be proven: a smoke case for each provider with a track lrclib does not have, asserting
that lyrics arrive and that the screen names the provider; plus the existing lrclib case staying
green, because the point is more coverage, not different behaviour for the tracks that already work.
