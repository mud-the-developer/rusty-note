# Rusty Note

**Rusty Note** is a native Markdown sticky note for **Windows and macOS**. Pin a
note above other windows, edit its text and check off tasks. The original `.md`
changes only when you save. Both apps use the same Rust document and storage
code; neither uses a browser, WebView, Electron or JavaScript.

## Download

**macOS (Apple Silicon):** [Rusty Note 1.1.0 DMG and checksum](https://github.com/mud-the-developer/rusty-note/releases/tag/macos-v1.1.0). This build is not notarized; see [first launch](#macos).

[Download the Windows portable release](https://github.com/mud-the-developer/rusty-note/releases/latest).
Compare the zip's SHA256 with `SHA256SUMS.txt`, extract it and run `rusty-note.exe`.
The executable is **unsigned**; SmartScreen may warn. Checksums verify integrity,
not publisher identity. No installer, autostart change or automatic updater.
The zip includes the executable, this README, `LICENSE` and `THIRD_PARTY_NOTICES.txt`.

## macOS

**Install on Apple Silicon (macOS 12 or later).** Download the `.dmg` and its
`.dmg.sha256` file from the macOS release above. In their download folder, run
`shasum -a 256 -c rusty-note-1.1.0-macos-arm64.dmg.sha256`; continue only if it
reports `OK`. This checks the file, not the publisher. Open the DMG, drag **Rusty
Note** to **Applications**, eject the image, then open the installed app once.

**If macOS cannot verify the developer:** this build is ad hoc signed, not
Developer ID signed or Apple-notarized. If you trust this download and choose to
run it, go to **System Settings → Privacy & Security → Security**, find the entry
for **Rusty Note**, choose **Open Anyway**, and confirm. On macOS 12, look under
**System Preferences → Security & Privacy → General**. This exception is for
Rusty Note only; leave Gatekeeper enabled. If macOS reports malware or damage,
don’t open it. If a managed Mac does not offer an exception, contact your admin.
[Apple’s guidance](https://support.apple.com/en-us/102445).

Open notes with **⌘O** or Finder’s **Open With**. To uninstall, quit and move
only the app to Trash. Your notes and recovery drafts stay where they are.

To build the installer yourself, use Rust 1.95+ and Xcode Command Line Tools:

```sh
cargo build --locked --release
./scripts/package-macos.sh
cd out
shasum -a 256 -c rusty-note-1.1.0-macos-arm64.dmg.sha256
open rusty-note-1.1.0-macos-arm64.dmg
```

The build names the DMG and portable zip for the executable’s architecture.
The macOS CI workflow collects them and the DMG checksum as artifacts; the
published v1.0.1 GitHub Release is Windows-only. For development without an
install, run `cargo run --locked -- path/to/note.md`.

- **⌘N** creates a note beside the current file, or in `~/Documents/Rusty Note`.
  Click the pin to keep it on top, or the half-circle to switch light/dark paper.
- **Double-click** a paragraph, heading or simple list item to edit its Markdown
  in place. Other blocks stay rendered. **⌘E** opens the full source; **Esc**
  returns to the preview. **⌘B / ⌘I** wrap selected text in Markdown markers.
- Click a checkbox to change the draft. **⌘Z / ⇧⌘Z** undo/redo; **⌘S** saves with
  a `.md.bak` backup. Closing or opening another file prompts on unsaved changes.
  **⌘R** reloads from disk. A detected external change blocks Save.
- **⌘F** opens native Find. Use **View** for text size. Local raster images are
  embedded; tables display as text rows and Mermaid fences as code. Windows’
  diagram renderer, enlarged image viewer and note library are not part of this port.
- `--read-only` disables mutations; `--editor` starts in full source. Override the
  new-note directory with `--notes-dir` or state location with `--state-file`.
  Editable state and plaintext `inline-drafts/` live under
  `~/Library/Application Support/Rusty Note/`. Completed edit checkpoints can be
  recovered after restart; an unfinished input or composition can be lost.

[macOS validation](docs/macos-validation.md)

## Windows: use a sticky note

```powershell
.\rusty-note.exe "C:\path\note.md"
```

Or run without arguments: **Open / Ctrl+O**, drop a `.md`, or **+ / Ctrl+N** for a
new note. New notes are created beside the open note; with no open note the default
is `%USERPROFILE%\Documents\Rusty Note`. Existing filenames are never overwritten.
Drag the header to move the note and resize its edges. **P** pins it above other
windows; **T / ◐** switches warm-paper/charcoal themes.

### Edit where you read

- Click ordinary paragraphs, ATX headings or simple list/task text to edit there.
  Surrounding blocks stay rendered; input updates working Markdown immediately.
- Select text and use **Ctrl+B / Ctrl+I** for bold/italic. Plain punctuation,
  cross-style replacement, empty blocks and Enter/new paragraphs are supported.
  Edited text blocks get canonical Markdown spelling; unedited document bytes,
  structural prefixes and surrounding line endings are kept.
- **Esc** finishes the current block. **Ctrl+Z / Ctrl+Y** use native active-block
  undo/redo, then bounded block/task history. Undo history is not kept across restart.
- Click a task box to toggle its Markdown check state. Task changes share the same
  working draft, undo and explicit Save flow; clicking does not autosave the original.
- Click a local image for an owned native viewer. Wheel zooms, drag/arrows pan,
  Home/Space fits, and Esc closes only the image window.
- **Ctrl+S / Save** explicitly commits the original. Leaving dirty work offers
  Save / Discard / Cancel. Input that cannot safely become Markdown is retained
  and original Save is blocked rather than writing stale source.

This is a **basic block editor**, not a complete rich-text/WYSIWYG Markdown suite.
Inline links/code/strike, nested/complex structures, tables, code blocks and diagrams
may need the opt-in source editor. Such content remains rendered/preserved rather
than being silently flattened. Existing nested styles render; unsupported editing
is clearly refused. This is not Tinta or Obsidian parity.

### Read comfortably

**Ctrl++ / Ctrl+- / Ctrl+0**, Ctrl+wheel and the menu set 80–160% document text size.
**Ctrl+F**, F3 / Shift+F3 and Esc find, navigate and clear matching-line marks.
Search is literal, ASCII-case-insensitive, bounded to 512 query bytes / 4096 hits;
no regex, image-alt or cross-block search. Resize reuses measured font advances.

External original changes refresh a clean view but never silently replace a dirty
draft. **F5** reloads clean content; dirty work must first be saved/discarded.
Click the colored status for complete error details.

## Windows: working copies and source safety

Editing changes memory and an app-local recovery draft, **not the original per key**.
A bounded 500 ms edit-triggered checkpoint keeps completed drafts recoverable after
restart. Explicit Save keeps `.md.bak`, syncs a temporary replacement and checks
for detected external changes under a cooperating `.md.rusty-lock`.
Non-cooperating writers remain an optimistic race, not a filesystem transaction.
A stale lock needs manual review; do not delete it blindly.

Default editable state: `%LOCALAPPDATA%\RustyNote\inline-state.json`.
Its `inline-drafts/` sibling stores plaintext snapshots, working files and exact
pending input. **Discard clears the active association, not these recovery files**;
they remain for manual review. The last unfinished checkpoint interval can still
be lost on a crash. Source/input companion publication is not one atomic transaction;
inconsistent recovery is retained and visibly blocked, not guessed or overwritten.
Power-loss, exotic filesystems and multi-instance coordination are not guaranteed.

## Windows: reader and advanced source modes

```powershell
.\rusty-note.exe --read-only "C:\path\note.md"
.\rusty-note.exe --editor --notes-dir "C:\path\notes"
```

`--read-only` keeps the former non-mutating reader and `sticker-state.json`.
`--editor` keeps the native full-source editor/library and `state.json`: Ctrl+E
edits, Ctrl+S saves, Ctrl+Enter returns to reading, Ctrl+N creates, F2 renames.
That legacy mode has explicit Save and backups, not the inline draft checkpoint UI.
Choose only one mode. `--inline-edit` remains an alias for the default editable mode.
`--state-file PATH`, `--notes-dir PATH`, `--light` and `--reduced-motion` are also available.

## Windows: rendering and limits

The shared native renderer supports headings, bold/italic/strike/code, guarded
web/mail links, lists/tasks, quotes, rules, aligned wrapping tables and bounded local
images. Fenced Mermaid supports a bounded `graph`/`flowchart` TD/TB/LR subset with
real DirectWrite labels. Unsupported/unfit Mermaid remains searchable code; no
browser, diagram editor or script execution is introduced.
[Exact Mermaid limits](docs/mermaid-validation.md).

- UTF-8 notes without NUL, maximum 2 MiB; an active inline block is bounded to
  8,192 UTF-16 units. Unsupported/over-limit native input is not silently saved.
- Local image paths must remain under the note directory; maximum 8 MiB / 4 million
  pixels each, bounded caches. No remote images, SVG, math or syntax highlighting.
- Tables use equal-width columns; very narrow cells can clip. No horizontal table
  scrolling. Complex Markdown editing uses the source mode, not an HTML round-trip.
- Physical Korean IME/TSF, clipboard interoperability, complete accessibility,
  long-session/multi-instance behavior and mixed-DPI transitions need more testing.
- Large-document/repeated-load stress and broad optimization are intentionally
  deferred until after v1. Short local idle samples are not budget compliance.

[`gpui-pretext` 0.6.2](https://docs.rs/gpui-pretext/0.6.2/gpui_pretext/) is a pinned,
third-party Rust port of [chenglou/pretext](https://github.com/chenglou/pretext), not
an official Rust edition. Production document measurement uses actual DirectWrite
layouts. RichEdit owns native input/layout; exact renderer/fallback/DPI parity is
not claimed. The icon and light/dark copper palette are embedded/shared.

## Windows: build and essential validation

Rust 1.99+, Windows MSVC tools and SDK:

```powershell
cargo fmt --check
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
cargo build --locked --release
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-v1.ps1
```

The short v1 smoke uses isolated `target/` note copies, normal/narrow light/dark
owned-window captures, edit/newline/task/undo/recovery/Save/image/new-note checks
and brief real idle CPU/memory/paint observations. It never validates against user
notes. Generated output remains in `target/` or `out/`.
[Release validation](docs/v1-validation.md) · [Post-v1 plan](docs/v1-plan.md).

Windows `v*` tags rerun Cargo checks/build and publish the portable zip + SHA256SUMS.
Normal non-v0 Windows tags are stable; v0 and hyphenated Windows tags are pre-releases. Downloaded
assets are checksum-checked separately; publication alone is not a runtime test.

[Changelog](CHANGELOG.md) · [Architecture](docs/architecture.md) ·
[Third-party notices](THIRD_PARTY_NOTICES.txt) · MIT license.
