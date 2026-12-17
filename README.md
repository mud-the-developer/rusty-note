<p align="center">
  <img src="assets/rusty-note.png" width="112" height="112" alt="Rusty Note app icon">
</p>

<h1 align="center">Rusty Note</h1>

<p align="center">
  <strong>A quiet corner for your Markdown.</strong><br>
  Native sticky notes for Windows and macOS
</p>

<p align="center">
  <a href="https://github.com/mud-the-developer/rusty-note/releases/tag/v1.2.1"><img src="https://img.shields.io/badge/Windows_portable-v1.2.1-C77B4A?style=flat-square" alt="Windows portable v1.2.1"></a>
  <img src="https://img.shields.io/badge/Windows-10%20%2F%2011-57504A?style=flat-square" alt="Windows 10 and 11 x64">
  <img src="https://img.shields.io/badge/built_with-Rust-C77B4A?style=flat-square" alt="Built with Rust">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-57504A?style=flat-square" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#download">Download</a> ·
  <a href="#macos">macOS</a> ·
  <a href="#quick-start">Windows quick start</a> ·
  <a href="#a-folder-tree-at-your-side">File tree</a> ·
  <a href="#shortcuts">Shortcuts</a> ·
  <a href="#your-source-stays-yours">Source safety</a> ·
  <a href="#build--validate">Build</a>
</p>

---

**Rusty Note** is a native Markdown sticky note for **Windows and macOS**. Pin a
note above other windows, edit its text and check off tasks. The original `.md`
changes only when you save. Both apps use the same Rust document and storage
code; neither uses a browser, WebView, Electron or JavaScript.

## Windows at a glance

| | Made for the way you keep notes |
| :--- | :--- |
| **Read & write** | Click rendered text to edit it in place. Keep surrounding Markdown rendered. |
| **Browse & switch** | Expand folders in the left file tree and open a Markdown note without leaving the app. |
| **Keep it close** | Pin a note above other windows. Drag the header; resize the edges. |
| **Make it yours** | Copper accents, warm-paper / charcoal themes, and adjustable reading size. |
| **Stay native** | Rust + Win32, Direct2D + DirectWrite. No browser, WebView, Electron, JavaScript runtime or GPUI framework. |

## Download

**macOS (Apple Silicon):** [Rusty Note 1.2.1 DMG](https://github.com/mud-the-developer/rusty-note/releases/download/macos-v1.2.1/rusty-note-1.2.1-macos-arm64.dmg) · [SHA-256](https://github.com/mud-the-developer/rusty-note/releases/download/macos-v1.2.1/rusty-note-1.2.1-macos-arm64.dmg.sha256) · [Release notes and portable ZIP](https://github.com/mud-the-developer/rusty-note/releases/tag/macos-v1.2.1). This build is not notarized; see [first launch](#macos).

**Windows (x64):** [Rusty Note 1.2.1 portable ZIP](https://github.com/mud-the-developer/rusty-note/releases/download/v1.2.1/rusty-note-v1.2.1-windows-x64.zip) · [SHA256SUMS.txt](https://github.com/mud-the-developer/rusty-note/releases/download/v1.2.1/SHA256SUMS.txt).

**Third-party notices (Windows and macOS):** For 1.2.1, use the updated
[Windows notice](https://github.com/mud-the-developer/rusty-note/releases/download/v1.2.1/THIRD_PARTY_NOTICES.txt)
or [macOS notice](https://github.com/mud-the-developer/rusty-note/releases/download/macos-v1.2.1/THIRD_PARTY_NOTICES.txt).
For any [release](https://github.com/mud-the-developer/rusty-note/releases) with
a separate `THIRD_PARTY_NOTICES.txt`, that file supersedes the bundled copy.
Verify it against `SHA256SUMS-notices.txt`, not the application checksum.

Compare the zip's SHA256 with `SHA256SUMS.txt`, extract it, and run `rusty-note.exe`.
Windows 10/11 **x64**. No installer, autostart change or automatic updater.
The zip includes the executable, this README and its icon, `LICENSE`, and
`THIRD_PARTY_NOTICES.txt`.

> **Unsigned executable:** SmartScreen may warn. Checksums verify integrity,
> not publisher identity.

## macOS

**Install on Apple Silicon (macOS 12 or later).** Download the `.dmg` and its
`.dmg.sha256` file from the macOS release above. In their download folder, run
`shasum -a 256 -c rusty-note-1.2.1-macos-arm64.dmg.sha256`; continue only if it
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
```

The script prints the paths to the local DMG, checksum and portable zip for the executable’s architecture.
The macOS CI workflow collects them and the DMG checksum as artifacts. Windows
and macOS use separate release tags. For development without an install, run
`cargo run --locked -- path/to/note.md`.

### macOS 1.2.1 controls

- **⌘P** opens Quick Open. Type part of a filename, folder path or Korean initials
  (`ㅎㅇㄹ` finds `회의록.md`), including notes inside collapsed folders. Return
  opens the selection; Escape cancels. It does not search note contents.
- **⇧⌘O** chooses a workspace without switching notes; **⇧⌘E** shows or hides
  the sidebar. Arrow keys browse the native outline without opening a note.
  Click a file or press Return to open it. **⌘N** creates a note beside the
  current file, or in the workspace when no file is open.
- Double-click an editable paragraph, heading or simple list item, or press
  **⌘E** to edit a visible block. **⌥↑ / ⌥↓** move between editable blocks;
  **⌘Return** or **Esc** previews without saving. **⌘B / ⌘I** set bold or
  italic for a selection or for subsequent typing. **⌥⌘E** opens raw Markdown.
  Finish Korean input composition before saving or switching blocks.
- Click a checkbox to change the draft. **⌘Z / ⇧⌘Z** undo/redo; **⌘S** saves
  with a `.md.bak` backup and refuses external changes. **F2** renames only
  the open, saved note; the dialog shows its full path. **⌘R** reloads.
- If the original of a verified recovery draft is missing, keep editing. **⌘S**
  exports to a *new* `.md` without replacing the original or detaching recovery.
  Closing keeps the draft for the next launch.
- Use the pin to keep the window on top, the half-circle to switch themes, or
  the menu bar icon to show or hide the note. **⌘F** opens native Find.
  Local raster images are embedded; tables display as text and Mermaid fences
  as code. The Windows diagram renderer and enlarged image viewer are not ported.
- `--read-only` disables note mutations; `--editor` starts in full source.
  `--notes-dir` selects a workspace and `--state-file` overrides the state
  location. Editable state and plaintext `inline-drafts/` normally live under
  `~/Library/Application Support/Rusty Note/`. Uncommitted IME input is not
  crash-durable.

[macOS validation](docs/macos-validation.md)

## Quick start

On Windows, open a note or point the file tree at a folder:

```powershell
.\rusty-note.exe "C:\path\note.md"
.\rusty-note.exe --notes-dir "C:\path\notes"
```

Or launch without arguments: **Open / Ctrl+O** opens a Markdown file, dropping a `.md`
also works, and **New note / Ctrl+N** creates a note. New notes are created beside the
open note. With no note open, they go in the Explorer root (initially
`%USERPROFILE%\Documents\Rusty Note`). Existing filenames are never overwritten.

### A folder tree at your side

- The left **Explorer** is a Windows tree view. Folders appear before `.md` files.
  Click a folder to expand or collapse it; click a note to open it. The active note
  stays marked while you move keyboard selection elsewhere.
- **… / Ctrl+Shift+O** opens the Windows folder picker without replacing the open
  note. Opening a nested note keeps that root; opening a file outside it switches
  the tree to the new file's parent.
- The **sidebar button / Ctrl+Shift+E** shows or hides the sidebar. Its width adapts to the window;
  hide it for more writing room in a narrow sticky note. Root and visibility are remembered.
- Wheel over the tree to scroll it independently. With tree focus, arrow keys
  navigate without opening a file; **Enter / Space** opens the selection.
  In the source editor, **F2** only renames the open note; open a different
  selection first. The rename dialog shows the full target path.
  **Tab / Esc** returns focus to the document.
- Native filesystem notifications refresh the tree; **F5** retries a scan and
  reloads clean document content. Dirty work is never silently replaced.

Navigation only: no tree-based file moves, deletion or renaming. Collapsed folders
are not scanned; symlinks/junctions, `.git` and the local note trash are skipped.
Expanded scans are bounded to 4,096 filesystem entries and 24 folder levels;
choose a smaller root if a limit is reached.

**Quick open / Ctrl+P** finds a note without expanding its folders. Start with
recently opened notes, or type part of a filename or path. Korean initials work:
`ㅎㅇㄹ` matches `회의록.md`. Folder names distinguish notes with the same name.
Use ↑/↓ and Enter to open, or Esc to return without switching. Quick open scans
the Explorer root on demand; it does not index note contents or run in the background.
It keeps the last 20 notes and shows up to 100 matches. If the scan hits the
Explorer limits or cannot read a folder, the switcher marks its results as partial.

### Edit where you read

Click an ordinary paragraph, ATX heading or simple list/task, or press **Ctrl+E**
to edit the first supported block in view. Surrounding blocks stay rendered.
**Alt+↓ / Alt+↑** moves the editor to the next or previous supported block without
changing the intervening Markdown. **Ctrl+Enter** returns to reading without saving.
Select text and use **Ctrl+B / Ctrl+I** for bold/italic. Plain punctuation,
cross-style replacement, empty blocks and Enter/new paragraphs are supported.
Edited text blocks get canonical Markdown spelling; unedited document bytes,
structural prefixes and surrounding line endings are kept.

- While composing Korean, the native input method owns Enter and Esc. Unconfirmed
  input is not written into the original; finish or cancel composition before
  saving or moving blocks. Cancelling leaves unchanged Markdown spelling intact.
  Replacing a selection inside bold or italic text keeps its emphasis, even when
  the IME temporarily gives the replacement the plain style of a preceding space.
  At a caret, an explicit bold/italic toggle applies to the new Korean text only.
- Outside composition, **Esc** finishes the current block. **Ctrl+Z / Ctrl+Y**
  use native active-block undo/redo, then bounded block/task history.
- Click a task box to toggle its Markdown state. Task changes share the working
  draft, undo and explicit Save flow; clicking does not autosave the original.
- Click a local image for an owned native viewer. Wheel zooms, drag/arrows pan,
  Home/Space fits, and Esc closes only that image window.
- Click a web or email link to open it with Windows. Other schemes do not launch;
  ordinary paragraph text still starts inline editing.
- **Ctrl+S / Save** commits the original. Switching notes with dirty work offers
  **Save / Discard / Cancel**. Input that cannot safely become Markdown is retained;
  original Save is blocked rather than writing stale source.

> This is a **basic block editor**, not a complete rich-text/WYSIWYG Markdown suite.
> Inline links/code/strike, nested/complex structures, tables, code blocks and
> diagrams may need the opt-in source editor. Unsupported editing is clearly
> refused, not silently flattened. Existing nested styles render. This is not
> Tinta or Obsidian parity.

### Shortcuts

| Action | Shortcut |
| :--- | :--- |
| Open / new / save | **Ctrl+O** / **Ctrl+N** / **Ctrl+S** |
| Quick open note by name, path or Korean initials | **Ctrl+P** |
| Toggle file tree | **Ctrl+Shift+E** |
| Choose Explorer folder | **Ctrl+Shift+O** |
| Bold / italic | **Ctrl+B** / **Ctrl+I** |
| Undo / redo | **Ctrl+Z** / **Ctrl+Y** |
| Edit visible block / finish block | **Ctrl+E** / **Ctrl+Enter** or **Esc** |
| Previous / next editable block | **Alt+↑** / **Alt+↓** while editing |
| Find / next / previous | **Ctrl+F** / **F3** / **Shift+F3** |
| Text size / reset | **Ctrl++**, **Ctrl+-**, **Ctrl+wheel** / **Ctrl+0** |
| Reload clean content & refresh tree | **F5** |
| Pin / switch theme | **P** / **T**, when the document owns keyboard focus |
| Hide to tray | **Ctrl+H** |

Reading size ranges from **80–160%**; resizing reuses measured font advances.
In-note Find (**Ctrl+F**) is literal and ASCII-case-insensitive, bounded to 512 query bytes / 4,096
hits. No regex, image-alt or cross-block search. **Esc** clears search when no
block/tree action has focus. Click the colored status for complete document errors.

## Your source stays yours

Editing changes memory and an app-local recovery draft, **not the original per key**.
A bounded 500 ms edit-triggered checkpoint keeps completed drafts recoverable after
restart. Explicit Save keeps `.md.bak`, syncs a temporary replacement and checks
for detected external changes under a cooperating `.md.rusty-lock`.
External original changes refresh a clean view but never silently replace a dirty draft.
If the original moved, a valid recovered draft is still editable. Use **Save
draft as new Markdown…** from the context menu to export its current text to a
new `.md` file. This never overwrites a file or disconnects the recovery draft;
finish or repair pending input first.

<details>
<summary><strong>Recovery files, conflict checks & limits</strong></summary>

Non-cooperating writers remain an optimistic race, not a filesystem transaction.
A stale lock needs manual review; do not delete it blindly.

Default editable state: `%LOCALAPPDATA%\RustyNote\inline-state.json`.
Its `inline-drafts/` sibling stores plaintext snapshots, working files and exact
pending input. **Discard clears the active association, not these recovery files**;
they remain for manual review. The last unfinished checkpoint interval can still
be lost on a crash. Source/input companion publication is not one atomic transaction;
inconsistent recovery is retained and visibly blocked, not guessed or overwritten.
Power-loss, exotic filesystems and multi-instance coordination are not guaranteed.

</details>

## Windows: reader and advanced source modes

```powershell
.\rusty-note.exe --read-only "C:\path\note.md"
.\rusty-note.exe --editor --notes-dir "C:\path\notes"
```

`--read-only` is the non-mutating reader with `sticker-state.json`.
`--editor` is the native full-source editor with `state.json`: **Ctrl+E** edits,
**Ctrl+S** saves, **Ctrl+Enter** returns to reading, **Ctrl+N** creates, and **F2**
renames. Source input temporarily fills the document area; opening the tree first
finishes source editing through its existing Save / Discard / Cancel flow.
That mode has explicit Save and backups, not the inline draft checkpoint UI.
Folder notifications check the open file against the exact bytes last opened or
saved. Updating a different note or writing the editor's own backup does not
raise a conflict; a changed or unreadable original still blocks Save.

Choose only one mode. `--inline-edit` remains an alias for the default editable mode.
`--state-file PATH`, `--notes-dir PATH`, `--light` and `--reduced-motion` are also available.
In source mode, **Ctrl+O** chooses the notes folder rather than a single file.

## Windows: rendering and limits

The native Windows renderer supports headings, bold/italic/strike/code, guarded
web/mail links, lists/tasks, quotes, rules, aligned wrapping tables and bounded local
images. Fenced Mermaid supports a bounded `graph`/`flowchart` TD/TB/LR subset with
real DirectWrite labels. Unsupported/unfit Mermaid remains searchable code—no
browser, diagram editor or script execution is introduced.
[Exact Mermaid limits →](docs/mermaid-validation.md)

<details>
<summary><strong>Supported sizes & known limitations</strong></summary>

- UTF-8 notes without NUL, maximum 2 MiB; an active inline block is bounded to
  8,192 UTF-16 units. Unsupported/over-limit native input is not silently saved.
- Local image paths must remain under the note directory; maximum 8 MiB / 4 million
  pixels each, bounded caches. No remote images, SVG, math or syntax highlighting.
- Tables use equal-width columns; very narrow cells can clip. No horizontal table
  scrolling. Complex Markdown editing uses source mode, not an HTML round-trip.
- The Explorer uses the system's accessible tree and tree items. The custom-drawn
  document surface is not a full accessibility implementation. [Installed Microsoft
  Korean IME checks](docs/v1-validation.md#installed-microsoft-korean-ime-dubeolsik-and-hanja)
  cover Dubeolsik composition and the Hanja candidate window. Physical keyboard
  mappings, other IMEs, screen readers, clipboard interoperability, long sessions,
  multiple instances and mixed-DPI transitions still need testing.
- Large-document/repeated-load stress and broad optimization are intentionally
  deferred. Short local idle samples are not budget compliance.

</details>

[`gpui-pretext` 0.6.2](https://docs.rs/gpui-pretext/0.6.2/gpui_pretext/) is a pinned,
third-party Rust port of [chenglou/pretext](https://github.com/chenglou/pretext),
**not an official Rust edition**. Production document measurement uses actual
DirectWrite layouts. RichEdit owns native input/layout; exact renderer/fallback/DPI
parity is not claimed. The executable, window and tray use the original rust-textured
pixel-art icon. The toolbar uses separate Direct2D glyphs, not a symbol font.

## Build & validate

Windows build tested with Rust 1.99, the MSVC tools and the Windows SDK.

```powershell
cargo fmt --check
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
cargo build --locked --release
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-v1.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-sidebar.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-korean-edit.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-quick-open.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-recovered-copy.ps1
```

Validation uses isolated `target/` note copies, normal/narrow light/dark owned-window
captures, editor/Save/recovery checks and actual idle CPU/memory/paint observations.
It never validates against user notes. Generated output stays in `target/` or `out/`.
[Release validation](docs/v1-validation.md) · [Sidebar validation](docs/sidebar-validation.md) ·
[Post-v1 plan](docs/v1-plan.md)

After changing the version or `Cargo.lock`, run `python3 scripts/generate-notices.py`
from the project root (Python 3.9 or later and Cargo). Both packagers regenerate
the notices before copying them. The inventory includes all locked platforms,
not just the dependencies compiled on the build machine.

Windows `v*` tags rerun Cargo checks/build and publish the portable zip + SHA256SUMS.
Normal non-v0 Windows tags are stable; v0 and hyphenated Windows tags are pre-releases. Downloaded
assets are checksum-checked separately; publication alone is not a runtime test.

---

<p align="center">
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="docs/architecture.md">Architecture</a> ·
  <a href="THIRD_PARTY_NOTICES.txt">Third-party notices</a> ·
  <a href="LICENSE">MIT license</a>
</p>
