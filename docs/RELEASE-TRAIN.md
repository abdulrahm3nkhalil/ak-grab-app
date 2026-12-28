# The release train

How a version gets from a branch to ak-grab's Releases page. These are the rules the weekly cycle
works to; they exist because each one was learned the hard way.

## Never leave a draft as the newest thing

A draft or prerelease must never be the newest entry on ak-grab. Komi Store indexes repositories,
not submissions: a project appears while it is public and its newest published release carries a
supported asset, and it drops out of sight when the newest thing is a draft. A paused week that ends
with an unpublished draft where a release should be is the one way this app disappears from a
storefront it never applied to.

Drafts are fine while a published release sits above them. 4.0.3 published with 4.1.0 drafted behind
it is the intended shape; 4.1.0 drafted with nothing published above it is not.

## The page follows the release, never the other way round

A README, a listing or a repository description that talks about a feature the published release
does not have is the same mistake as a version number on a banner. The order is fixed:

1. The release is published.
2. Then the listing, the README and this runbook go to the source branch, together, in one merge.

The 4.1.0 page is the worked example: its features card advertises tags written into the file, which
is a 4.1.0 feature, so the page cannot reach the source branch until 4.1.0 is the version people
download. Anything the page claims has to be checked against the tree rather than against the last
version of the page, and a claim that cannot be pointed at in the code comes off.

## One APK per release

One asset, named with its version: `AK-Grab-<version>-universal.apk`. Never a second asset, and never
a version-free copy of the same APK. Obtainium and the app's own update check both stop offering
silent updates when a release carries more than one APK.

## Only the user publishes

The agent builds, signs, verifies and prepares the draft. The draft is published only after the
user's go-ahead reaches the agent through the parent. A draft sitting ready is a finished piece of
work, not a stalled one.

## One release a week, on Sunday

The user set the cadence: a weekly slot on Sunday, and one release in it. That slot is the only time
a version goes out.

- Anything found or fixed during the week waits for the slot. A defect found on a Tuesday and fixed
  on a Tuesday is in Sunday's build, not in a Tuesday build, however small the fix.
- Nothing is published mid-week for a fix unless the user asks for it himself.
- Breaking the cadence is his decision alone. Something serious goes to him through the parent with
  the evidence and waits there: it is not published because it is serious, and it is not dropped
  because the slot is days away.

The practical consequence: a draft can sit for six days, and that is the normal state rather than a
stall. 4.1.0 is the first version built under this rule, drafted on the Sunday before its slot.

## What the APK must be

Built by CI from the branch head, not from a working copy. Then:

- the universal APK stripped to `lib/arm64-v8a` and `lib/armeabi-v7a` (CI's universal still carries
  x86 and x86_64 for the emulator),
- `zipalign -p -f 4`, then signed with the AK Grab release key, alias `akgrab`,
- checked before upload: `apksigner verify --print-certs` gives the release certificate,
  `zipalign -c -p 4` passes, `aapt2 dump badging` shows the expected versionName and a versionCode
  above the last release, and `unzip -l` shows only the two ABIs,
- the size and sha256 reported are read from the file that was uploaded, not from the build log.

## Notes

Both languages, English then Arabic. The hash block carries the sha256 and the certificate SHA-256 of
the asset that is actually attached. Every sentence has to be true of the build: a claim that a run
has not demonstrated is either proven first or left out, not softened.

## What has to be proven before a version ships

An audio-only download seen landing on a device on that branch, with the tag in the file, read back
out of the file rather than out of the app's state. The instrumented tags test and the tags smoke are
what prove it.

## The gate

The tags instrumented test gates builds. It stayed non-gating until it passed once on a device; it
passes now, so it blocks. A new test joins it only after it has gone green on a branch where a
failure costs nothing.
