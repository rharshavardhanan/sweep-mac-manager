# Sweep

A native macOS storage, cleanup and security utility, written in Swift and SwiftUI. It finds caches, leftovers,
large and duplicate files, checks what runs at login, scans for known malware, and shows where your disk went. It
runs entirely on your Mac: no account, no analytics, and no network unless you turn a feature on.

> **Status: early release.** Downloads are signed but not yet notarized by Apple (see Install). Sweep asks for Full
> Disk Access, so read the safety model below before you grant it. Real removals are off until you turn off **Dry run** in Settings, and a Debug build never changes your
> files at all.

## Features

- **Smart Care**: one scan across the other pages, with a single review before anything is touched.
- **Cleanup**: caches, logs and developer leftovers, matched by declarative rules (`cleanup-rules.json`), never by guesswork.
- **My Clutter**: large and old files, duplicates (APFS clone-aware), similar photos, and old Downloads.
- **Space Lens**: a treemap and sunburst of any folder.
- **Applications**: a full uninstaller with leftovers, orphaned leftovers, updates via Homebrew and app casts, and extensions.
- **Protection**: YARA-based malware scanning, background items and launch agents with flags explained, Gatekeeper and FileVault status, and browser privacy data.
- **Performance**: login items, a live monitor, and maintenance jobs, run by a small privileged helper.
- **History**: every action journaled, with Restore and Reveal in Finder.
- **Menu bar**: free space, memory, CPU, Trash, network and battery at a glance.

## Install

You need macOS 26 or later on an Apple silicon Mac. Nothing else: no Xcode, no Terminal, no account.

1. Download **`Sweep-<version>.dmg`** from [Releases](../../releases/latest) and open it.
2. Drag **Sweep** onto **Applications**.
3. Open Sweep from Applications. The first time, macOS stops it, because Sweep is signed but not yet notarized by
   Apple. That is expected. Click **Done**:

   <img src="docs/images/install-1-not-opened.svg" width="640" alt="macOS says “Sweep.app” Not Opened. Click Done.">

4. Open **System Settings › Privacy & Security** and scroll down to **Security**. Next to “Sweep.app” was blocked,
   click **Open Anyway**, then confirm with Touch ID or your password:

   <img src="docs/images/install-2-open-anyway.svg" width="640" alt="Privacy & Security, Security section: click Open Anyway next to “Sweep.app” was blocked to protect your Mac.">

   You do this once. After that Sweep opens like any other app, and its own updates never ask again.
5. Sweep's welcome takes about a minute: a look at the app, your disk, what Sweep promises never to do, and one
   switch (Full Disk Access) that the welcome opens for you.

To clean, open **Smart Care**, let it scan, and press **Clean**. You see the full list first, and everything goes to
the Trash, so you can put it back. Sweep starts in **Dry run**, which only shows what it would do; turn that off in
**Settings › Safety** when you're ready.

The pictures above are drawings of the macOS screens, so they may differ slightly from your version of macOS.

## Updates

Sweep can keep itself up to date, but it never checks unless you say so: turn on **Check for new versions of Sweep**
in the welcome's last step or in Settings › Network, or choose **Sweep › Check for Updates…** for a single check.

- A check downloads one small public file (`appcast.xml`) from this repository's latest release. Nothing about your
  Mac is sent beyond what any download sends (the app's name and version in the user agent).
- Every update is signed with the project's EdDSA key, and Sweep refuses any download whose signature doesn't
  match the key built into it. Updates are made with [Sparkle](https://sparkle-project.org).
- Sweep installs an update itself, so the Open Anyway step is not needed again. A file Sweep downloads on its own
  is not marked as downloaded from the internet the way a browser download is.
- Builds made from source have no update feed, so they never check.

## Build it yourself

You don't need anything in this section to use Sweep; it is for building from source.

### Requirements

- macOS 26 or later, Apple silicon
- Xcode 27 or later
- XcodeGen: `brew install xcodegen`
- An Apple Development certificate. A free Personal Team is enough.

### Signing (one-time)

Sweep must be signed with the same certificate on every build, or macOS forgets its Full Disk Access after each
rebuild. The helper also only talks to a Sweep signed by the same team as itself.

1. Xcode › Settings › Apple Accounts: sign in with your Apple ID.
2. Open your account › Manage Certificates › **+** › Apple Development.
3. Check that `security find-identity -v -p codesigning` lists at least one valid identity. If it says `0 valid`
   although the certificate exists, your keychain is missing Apple's WWDR G3 intermediate. Download
   `AppleWWDRCAG3.cer` from https://www.apple.com/certificateauthority/ and double-click it.
4. Find your Team ID, the `OU` field:
   `security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject`
5. Create `Local.xcconfig` next to `project.yml`. Xcode won't sign Sweep without it. It is gitignored, so your
   Team ID never ends up in a commit:

   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```

The bundle ID is `io.github.rharshavardhanan.Sweep`. Change `bundleIdPrefix` in `project.yml`, and the IDs in
`HelperOperation.swift` and the helper's plist, if you want your own.

### Build and run

```bash
xcodegen generate        # after adding or removing any source file
xcodebuild -project Sweep.xcodeproj -scheme Sweep -configuration Debug \
  -derivedDataPath build -destination 'platform=macOS' build
open build/Build/Products/Debug/Sweep.app
```

Always launch with `open`. Running the binary from a terminal makes macOS give its disk access to the terminal.

**A Debug build only ever previews.** It refuses any path outside a test fixture in `/tmp`, so it is safe for trying
out every page on your own Mac. To clean for real, build Release (`-configuration Release`) and turn off **Dry run**
in Settings › Safety, which asks you to type a word to confirm.

## Full Disk Access

Sweep shows an onboarding screen until access is on. Click **Open System Settings**, turn on Sweep under
**Privacy & Security › Full Disk Access**, and choose **Quit & Reopen** when macOS asks. There is no API to check
for access, so Sweep tries to read a few protected files and treats "Operation not permitted" as "not granted".

## The helper

Flushing DNS, thinning Time Machine snapshots and reading other users' login items need administrator rights. A
tiny helper does those, and only those: it has a fixed list of named jobs, each with one fixed command, and no job
that takes a command. It accepts XPC only from a Sweep signed by its own team, never uses the network, and quits after
30 seconds of quiet. macOS asks you to allow it under **Login Items & Extensions** the first time you use one of
those jobs. Settings › Advanced › Uninstall Sweep removes it again.

## Safety model

Sweep is built so that one bug can't wipe your data:

- **One door.** Scanners only read. Exactly one type, `RemovalEngine`, may move or delete a file, and a test fails if a
  deletion API appears anywhere else in the source tree. Another fails if `URLSession` appears outside `NetworkGate`.
- **Trash by default.** Everything goes to the Trash, so it can come back. Permanent removal is a separate setting,
  off by default, with a second confirmation that shows the size. Malware is quarantined into Sweep's own vault,
  never deleted on detection.
- **Path guard.** Every path is canonicalized: symlinks resolved, `..` removed, Unicode normalized, compared without
  case. It is checked against a hard deny list at scan time and again right before removal: system folders,
  keychains and credentials (`~/.ssh`, `~/.aws`, `*.pem` and the like), iCloud Drive, the Photos, Mail and Messages
  stores, version-control folders, Sweep itself, and any running app. Symlinks are never followed when deleting.
- **Allow-list only.** Cleanup acts only on paths matched by a declarative rule.
- **Re-checked before removal.** Inode, device, size, modification date and path are recorded at scan time and read
  again just before acting. Anything that changed is skipped and logged. So are files of a running app and hard links
  to files outside the selection.
- **Journal and undo.** Each action is written to a journal before it happens and marked done after. History lists
  them all, with Restore. Entries a crash left pending are reconciled at the next launch.
- **iCloud.** Cloud-only files are never downloaded and never counted as on your Mac.
- **No network by default.** Update checks and VirusTotal hash lookups are opt-in, one toggle each. A lookup sends
  only a SHA-256, never a file. Every request goes through `NetworkGate`, except Sweep's own update checks, which
  Sparkle makes from `Sweep/Updates/` only; a source-guard test keeps Sparkle in that folder.
- **Processes.** External tools run with absolute paths and argument arrays, never a shell string. The app never
  runs as root.

## Tests

```bash
(cd Packages/SweepCore && swift test)    # the engine: safety, scanners, journal, helper vocabulary
xcodebuild test -project Sweep.xcodeproj -scheme Sweep -configuration Debug \
  -derivedDataPath build -destination 'platform=macOS' -only-testing:SweepUITests   # accessibility audits
```

Every destructive test runs against a generated fixture in `/tmp/SweepFixture-<uuid>`: a fake home with fake caches,
duplicates, a fake malicious launch agent, and symlink traps that point at `/System` and `~/.ssh`. The UI tests need
an unlocked screen.

`scripts/shot.sh <name> [args]` launches a Debug build that photographs its own window into `screenshots/` and quits.

## Releasing (maintainers)

Once per Mac, make the update-signing key. It lives in your login keychain; back it up, because without it you can
never ship another update to people who already have Sweep:

```bash
xcodebuild -project Sweep.xcodeproj -scheme Sweep -derivedDataPath build -resolvePackageDependencies
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys            # prints the public key
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys -x ~/sweep-update-key.backup
```

Then, for each version:

```bash
scripts/release.sh 0.2.0 notes.txt            # makes dist/Sweep-0.2.0.dmg and dist/appcast.xml
scripts/release.sh 0.2.0 notes.txt --publish  # the same, then `gh release create v0.2.0` with both files
```

- `release.sh` builds a universal Release app. It bakes in the feed URL (this repo's
  `releases/latest/download/appcast.xml`) and your public key, then packs the disk image. Each line of
  `notes.txt` becomes a bullet in the update window.
- Source paths are stripped from the binaries. The signing certificate's name stays readable by anyone
  (`codesign -dvv`), and the script prints it so you can check it before publishing. An Apple Development
  certificate is named after your Apple Account's email address.
- **No Open Anyway for your users:** with a paid Apple Developer Program membership, create a *Developer ID
  Application* certificate and a notarytool profile
  (`xcrun notarytool store-credentials sweep-notary --apple-id … --team-id …`), then run
  `NOTARY_PROFILE=sweep-notary scripts/release.sh …`. The script then signs with Developer ID, notarizes and
  staples automatically.

## Licence

MIT, see `LICENSE`. Sweep embeds [YARA](https://github.com/VirusTotal/yara) (BSD 3-Clause) in
`Packages/SweepCore/Sources/CYara/libyara`, under its own licence (`Packages/SweepCore/Sources/CYara/COPYING`).
