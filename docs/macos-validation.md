# macOS port validation

Run these from the repository root on a Mac with Rust and Xcode Command Line Tools:

```sh
cargo fmt --check
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
cargo build --locked --release
./scripts/package-macos.sh
./scripts/validate-macos.sh  # requires a logged-in desktop; never opens a user note
```

The last command creates a fresh workspace and state under
`target/macos-smoke/run.*`. Four read-only windows (460/340 points, both
themes) record one-second idle samples and owned-window PNGs. A test-only
launcher then drives the real native controls: keyboard selection versus
active note, filesystem arrival, Quick Open by Korean initials, cancel/focus
restoration, marked-text cancellation/commit, block navigation past a code
fence, explicit Save and the BOM/CRLF backup. The driver is not linked into the
shipping app. Captures use only app-owned windows; no Accessibility or screen
recording grant is needed. This exercises AppKit's text-input API, not a
physical Korean keyboard/input-method session.

## Install the packaged artifact

```sh
./scripts/validate-macos-install.sh out/rusty-note-1.2.1-macos-arm64.dmg
# On a logged-in desktop with an existing ~/Applications folder:
./scripts/validate-macos-install.sh out/rusty-note-1.2.1-macos-arm64.dmg --user-install
```

The headless check verifies the adjacent SHA-256 file and the DMG's internal
checksum, mounts it read-only and checks the `/Applications` shortcut. It copies
the app to a fresh directory, ejects the image, verifies the installed signature,
metadata, icon and notices, runs `--help`, then removes only its test installation.
CI runs this version; no Finder session or administrator account is needed.

The `--user-install` check copies the app under a unique `~/Applications/`
subdirectory instead. **After eject**, it uses Launch Services to deliver a
fixture `.md` to that copy, verifies the captured window and selected path, then
checks that both source fixtures are unchanged. It does not replace an existing
installation, change the default Markdown handler or touch a user's notes.

Both checks passed for the local **1.1.0 arm64** DMG on macOS 27.2.1. The
installed copy passed `codesign --verify --deep --strict`, but Gatekeeper's
separate `spctl --assess --type execute` assessment **rejected** it (exit 3).
This release is distributed without notarization. The local install test did not
exercise a downloaded app’s Gatekeeper prompt or grant an exception. See the
[first-launch instructions](../README.md#macos) for the optional per-app approval.

## Local 1.2.1 Apple Silicon check

The release build passed the native workflow above. The Quick Open sheet showed
`Projects/회의록.md` for `ㅎㅇㄹ`. Cancel returned focus to the outline; Return
opened that note. Canceling marked text created no draft. Committing `새` inside
bold text kept its emphasis, and returning to preview left the original untouched.
The saved file retained its BOM and the untouched CRLF blocks; the backup matched
the complete original.

In four one-second samples the text view recorded no idle draws; process CPU
time was 3.5–4.3 ms, resident memory 104–107 MB and physical footprint 28–31 MB.
The light and dark captures at both widths were inspected, including image fit
with the sidebar open. These are samples, not performance guarantees.
Physical keyboard IME, VoiceOver, Intel and macOS 12 hardware were not tested.

## Prior 1.1.0 Apple Silicon check

On macOS 27.2.1 arm64 with Rust 1.95.0, formatting, the Rust tests and a release
build passed. The application and extracted zip passed `codesign --verify --strict`;
Launch Services opened a Markdown document supplied independently of the CLI path.
This verifies an **ad hoc** signature, not a notarized or Developer ID release.

The four captured windows were inspected for wrapping, the toolbar, Unicode,
task markers, table rows, raster image, code fallback and safe/inert links. In
these four one-second release samples there were zero text-view redraws, 1.7–2.4 ms
process CPU time, 100–106 MiB resident memory and 30–37 MiB physical footprint.
These are short observations on one machine, not idle performance guarantees.

A separate local UI check exercised the packaged editable app with isolated
state and a BOM/CRLF fixture copy. It changed pin state, theme and text size,
then toggled a task, undid/redid it, double-clicked
a paragraph and edited Korean/emoji text, canceled a dirty quit, terminated the test
process, and recovered the working text on relaunch. Save was compared byte-for-byte
with the expected Markdown and the backup with the original. A separate disk edit
blocked source Save without losing the editor buffer. Discard, New and clean quit
were also exercised. Rust regressions cover UTF-16 styling offsets, read-only mode,
backup permissions, detected conflicts and recovery independently of UI automation.

Intel, macOS 12 hardware, physical IME composition, VoiceOver and Windows runtime
were not exercised on this host. Clippy was not installed locally; both platform
CI workflows include the warnings-denied check. No remote CI result is implied.
