# File tree & README validation

## Windows v1.2.0 checks: Quick Open and file safety

The Quick Open smoke set the native search field to `ㅎㅇㄹ` and opened the
chosen `회의록.md` from two collapsed folders. It checked keyboard and double-click
activation, the empty result state, focus restoration, and Save / Discard / Cancel
with an unsaved paragraph. `scripts/validate-quick-open.ps1` sends the command
bound to Ctrl+P; it does not inject the physical shortcut.

Owned dialog captures at 340 and 560 DIP in both themes are in
`target/quick-open-smoke/76cd1c566ecc40cfbe075f3299346a6a/`. The 340-DIP dark
sample recorded 0 ms CPU over 1.214 s, 50,950,144 working-set bytes and 32,030,720
private bytes. No parent repaint occurred in the idle sample after closing.
These are short local observations, not modal child paint counts or budgets.

The sidebar smoke checked F2 against a different selected file, the full rename
target, and a refused link without opening an external application. The recovery
smoke moved the original, edited the restored paragraphs, and exported exact
UTF-8 including BOM and mixed newlines. Cancelling or selecting an existing file
kept the working draft. Unresolved input and a damaged recovery companion blocked
export. The Korean edit smoke used synthetic IME messages on real RichEdit
controls: `**가나**` with bold turned off at the caret saved as `**가**다**나**`;
the italic case and original backups also matched. No clipboard or physical IME
was used for these checks.

## Native Explorer verification

The Release executable exposed an `Explorer` tree and named tree items through
Windows UI Automation. The smoke used Microsoft's Win32 client-side providers to
expand a closed folder, then sent pointer and keyboard input to the real child HWND.
Arrow selection left the open document unchanged. Enter, Space and a label click
opened the chosen note. Save, Discard and Cancel were checked against copied files.

The Common Item Dialog opened a Unicode Markdown filename and changed the Explorer
root without replacing the open note. Cancel preserved the root. With no file
open, New created a note in the selected workspace rather than the last note directory.

`cargo fmt --check`, 13 focused sidebar/tree/shell tests, warnings-denied Clippy,
the Release build and `validate-sidebar.ps1`, `validate.ps1` and `validate-v1.ps1`
passed. The sidebar smoke requested 780 × 760 and 360 × 520 windows in all three
modes and both themes. Captures used the owned HWNDs, not the desktop: the document
and image window answer `WM_PRINTCLIENT` with their normal Direct2D drawing code.
At narrow widths, the tree's native horizontal scrollbar can be needed for long names.

Artifacts: `target/sidebar-smoke/6cc793039df9474e97351f875366ef23/` and
`target/v1-smoke/617eb864c5754bf79856be2cec7e7ae9/`. Each of the six 1,500 ms
sidebar samples recorded 0 ms measured CPU delta and no new parent paints. Working
set ranged from 53,727,232 to 57,585,664 bytes; private bytes from 61,595,648
to 64,253,952. These are local samples, not a resource budget. Physical assistive
technology, system high-contrast switching and mixed-DPI hardware were not tested.

The following record describes the earlier, directly painted sidebar.

## Previous sidebar implementation

The shared Win32/Direct2D host now exposes its left sidebar in default inline-edit,
read-only and source-reader modes. It lists folders before Markdown files, expands
on demand, highlights the active path, scrolls independently and accepts keyboard
navigation. The Explorer root is separate from the active note directory, so nested
navigation does not break image resolution, new-note placement or draft safety.
Root and visibility use backward-compatible state defaults.

`Ctrl+Shift+E` / the header's **≡** toggle the sidebar; **…** chooses its root.
Native notifications watch tree entry names and the active note's changes without
an idle polling timer. Failed notification rearming drops the watch rather than
spinning. F5 remains the explicit rescan/reload route.

The README uses the existing `assets/rusty-note.png`, a centered header, copper
badges, quick links, feature/shortcut tables and folded technical limits. Portable
packaging includes `assets/rusty-note.png` so the README's relative icon resolves.
No runtime/dependency, Markdown compatibility claim or release/version change was added.

## Checks run

```powershell
cargo fmt --check
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
cargo build --locked --release
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-sidebar.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-v1.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate.ps1
```

All passed locally on Windows. Cargo ran **96 tests** (59 library, 37 integration).
The mixed `tests/fixtures/file-tree/projects/Plan.md` fixture covers headings,
emphasis, tasks, Korean text, quotes, a table and code. Portable parser/layout and
real DirectWrite tests exercise sidebar-reduced widths, cached reflow and zoom.
Tree tests cover sorting/filtering, lazy expansion, stable roots, refresh, junction
cycles, failed scans and the entry/depth limits without publishing a partial tree.

The owned-window sidebar smoke covered all three modes in light and dark themes:

- Requested outer sizes **780 × 760** and **360 × 520**, plus narrow hidden-sidebar
  captures. Text reflows without additional document font measurement.
- Folder expansion, arrow/Home/Enter navigation and Markdown selection.
- Nested opening without root replacement; separate tree/document wheel scrolling.
- Native nested-file addition/removal notifications, retaining the keyboard target.
- Sidebar/root state after restart, including relative `--notes-dir` and nested
  selected-file restoration in source mode.
- Actual dirty-note **Cancel / Save / Discard** dialogs reached by clicking tree rows;
  original bytes unchanged before Save, exact backup on Save, and no original
  replacement on Discard. An unedited CRLF note remained byte-identical.
- A renamed-away root reports its missing path and settles without an idle repaint loop.

The existing v1 smoke also passed in both themes: in-place editing, punctuation,
new paragraphs, task changes, undo/redo, crash recovery, explicit Save/backups,
owned image viewer and new-note input. The legacy source/reader smoke passed its
native editing/Save, new-note, rename, watcher, tray, icon and theme checks. Its old
flat-list arrow action now uses the file tree's Down + Enter navigation.

All note/state writes used isolated `target/` copies. Repository fixtures and app
icon sources were not edited by validation. The shared validation helper now uses
the tracked icon source rather than requiring the untracked root `icon.png`.
A local portable ZIP was also created and extracted: the README icon resolved and
matched the app asset's hash. Local README repository references resolved; this
was not a GitHub release or a network check of external badges/links.

## Captures and observations

Latest local artifacts (generated and ignored, not checked in):

```text
target/sidebar-smoke/e57bf70908594e1d84148fa64d792cc6/
  {inline,read-only,editor}-{dark,light}/
    wide.png, narrow.png, narrow-hidden.png, profile.json
    initial.json, nested-open.json, native-notification.json
    restored-hidden.json, idle-before.json, idle-after.json
  inline-{dark,light}/switch-{cancelled,saved,discarded}.json
  read-only-{dark,light}/missing-root-profile.json
target/v1-smoke/9c7d8ad95dc943639c51fa55c0a177e1/
target/validation/
target/sidebar-package/88431e70d42a4df6aecf02bff02eb9d7/
target/sidebar-{cargo-test,clippy,build,ui,v1,legacy,package}.log
```

Actual owned-HWND captures were inspected, including normal dark/light, narrow
sidebar and hidden-sidebar views, the source-reader layout, active inline input,
and native full-source editing. No browser mockup or desktop-wide capture was used.
The tree and document do not overlap at the tested widths. Narrow documents wrap
more heavily; hiding the sidebar restores reading room. Very narrow table-cell
clipping remains an existing documented renderer limit.

### Measured idle samples

Each sidebar run sampled the owned process for **1,500 ms** after it settled.
All six samples recorded **0 ms measured CPU delta**, **0 new parent paints**, no
active animation and no draft checkpoint timer. Raw Windows process byte counts:

| Mode | Theme | Working set (bytes) | Private bytes |
| :--- | :--- | ---: | ---: |
| Inline | Dark | 51,732,480 | 61,038,592 |
| Inline | Light | 51,814,400 | 64,937,984 |
| Read-only | Dark | 47,292,416 | 60,579,840 |
| Read-only | Light | 47,280,128 | 62,668,800 |
| Source reader | Dark | 47,321,088 | 63,279,104 |
| Source reader | Light | 47,177,728 | 61,190,144 |

The additional missing-root samples were 1,000 ms each and likewise recorded
0 ms measured CPU delta and 0 new paints. Process CPU time is quantized; these
short local samples are **not** proof of zero CPU use or general budget compliance.

## Deliberate limits / not checked

- Navigation only: no tree file moves, drag/drop management, delete, rename,
  Git status, tree search or splitter customization. Source-mode management remains separate.
- Scans cover expanded directories only, at most 4,096 enumerated filesystem
  entries / 24 nested folder levels. Symlinks/reparse points, `.git` and note trash
  are excluded. Very large/open branches need a smaller root; slow network
  filesystems and long-session notification floods were not stress-tested.
- The native shell folder picker is reused, not physically driven in this smoke.
  Keyboard navigation was tested with owned-window messages, not physical shortcut
  chords. Complete UI Automation, physical Korean IME/TSF and mixed-DPI transitions
  remain unverified; no complete accessibility claim is made.
- GitHub's final README rendering, external badge availability and tag-triggered
  CI/publication were not exercised. No release was published.
