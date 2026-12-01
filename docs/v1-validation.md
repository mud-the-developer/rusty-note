# v1.0.1 — essential validation

The operator explicitly chose a quick first v1 with essential checks, then further
validation/iteration after publication. No stress matrix, mixed-DPI/soak exercise or
broad optimization claim is included in this sign-off.

## Local release candidate

Logs: `target/v1.0.0-release/final/`.

- `cargo fmt --check`: passed.
- `cargo test --locked`: **86 passed** (50 unit, 19 draft, 2 icon, 2 projection/session,
  13 inline-note/layout tests). Source/conflict/recovery/limits tests were retained.
- `cargo clippy --locked --all-targets -- -D warnings`: passed.
- `cargo build --locked --release`: passed.
- Active LSP checks of the nine changed production paths: no errors reported.
- All PowerShell scripts parsed; original source-fixture and `icon.png` hashes match.
- Third-party inventory: 52 non-development Windows dependency packages, including
  build dependencies conservatively; 29 distinct full license/notice texts bundled.

## Short actual native workflow smoke

Command: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/validate-v1.ps1`.
Both themes passed with copied tiny notes and isolated state under `target/`.
Final local artifacts:
`target/v1-smoke/4f6af1e14a7c496bb1f1e0e9e9a22aa5/`.

Checks: editable default, heading edit, cross-style text replacement with literal
punctuation/emoji, native bold and its Markdown source, Enter/new paragraph and
retained earlier formatting, task toggle/undo/redo, completed-checkpoint recovery
after stopping only the owned test process, explicit original Save and exact
backup, image fit/zoom/Esc, new empty-note typing/Save, normal/narrow layouts.

Inspected dark `editing.png`/`image-zoom.png` and light `narrow.png`/`new-note.png`.
Parent and native client captures are actual owned HWND renders, combined at their
actual coordinates/clip; raw `*-parent.png` and `*-native.png` remain available.
No desktop pixels or re-rendered/synthesized note text are used for capture.
Unicode injection is not physical keyboard or IME evidence.

An early driver sent WM_CHAR Return without WM_KEYDOWN, which RichEdit ignored.
The final driver sends the normal keydown/character sequence and asserts actual
Markdown paragraph separation and preserved `**Hello**` source, not only no error.
That earlier incomplete check is not counted as a newline pass.

Literal 1.5-second idle observations after the small new-note flow:

| Theme | CPU increase | Parent paints | Working set | Private bytes |
| --- | ---: | ---: | ---: | ---: |
| Dark | 0 ms | 0 | 51,101,696 bytes | 64,708,608 bytes |
| Light | 0 ms | 0 | 51,003,392 bytes | 63,791,104 bytes |

These short local samples are not budget, GPU-memory, foreground-caret or stress
compliance. Native caret/compositor work is not completely counted by WM_PAINT.

The first `v1.0.0` tag stopped in CI at a fixture-selection test that assumed LF
checkout. No artifact was published. The test now uses parser source ranges and
exercises LF/CRLF; the existing tag is preserved and the first published v1 is
`v1.0.1`. This was a test-portability fix, not a runtime feature change.

## Distribution check

The version-tag workflow repeats Cargo checks, then builds an unsigned Windows x64
portable zip containing `rusty-note.exe`, `README.md`, `LICENSE` and
`THIRD_PARTY_NOTICES.txt`, plus a separate `SHA256SUMS.txt`. The release owner checks
CI, stable release metadata, the actual downloaded zip/checksum/contents and the
same short smoke before reporting the uploaded artifact verified. Local build
success alone is not a downloaded-artifact result.

## Korean input and icon follow-up (local build)

`scripts/validate-korean-edit.ps1` ran against the Release executable on copies of
`tests/fixtures/korean-edit.md` and an empty file. The owned RichEdit and source
EDIT received synthetic composition messages. Preedit stayed out of the original;
cancel kept `__bold__`/`_italic_` spelling, and replacing a whole bold Korean word
kept its emphasis. Undo/redo, UTF-16 selections around emoji and combining marks,
explicit Save, original backup bytes, BOM and CRLF were checked. Posted Alt+arrows
crossed a code fence in both directions; Ctrl shortcuts were checked at WM_COMMAND.

Inspected the 600- and 360-wide light/dark client captures in
`target/korean-edit-smoke/c3ac0d1c82864e45aecfbd5af17e7abc/inline/`. Each toolbar
glyph was visible. The parent Direct2D canvas and the RichEdit child were captured
in their own process and combined using the measured client origin. An external
PrintWindow success flag alone returned a blank parent on this host. Over 1,212 ms
after leaving the editor: 0 ms process CPU, 0 extra parent paints, 54,902,784 bytes
working set and 37,969,920 private bytes. This is one observation, not a budget.

That run used synthetic composition messages. Decomposed Jamo bytes survived;
the Windows faces selected on this host showed their components separately.

### Installed Microsoft Korean IME: Dubeolsik and Hanja

On Windows build 26300, the configured Microsoft Korean IME (HKL `04120412`)
processed foreground `SendInput` letter scan codes in the Release app. Each key
was gated on the test process, its focused edit control and an idle modifier
state. Hangul/Hanja used their Windows virtual keys. No completed Unicode text,
`WM_IME_*` messages, clipboard data or candidate lists were supplied by the driver.
The executable SHA-256 was
`9db4dc963cbc768d980ced363fe221dd4c12596c72810cd3422efe3746c1f958`.

- In both in-place RichEdit and full-source EDIT, `g k s` produced `ㅎ → 하 → 한`.
  Backspace removed just the final consonant (`한 → 하`); `s r m f` and Space
  completed `한글 `. A Save command during composition left the original untouched
  and created no backup.
- `t k s` composed `산`. The Hanja key opened a visible `mscandui40.candidate`
  window owned by the test app. Its captured first two entries were `産 낳을 산`
  and `山 뫼 산`. Esc closed it, kept `산` and left the editor ready for typing.
  On the next `산`, Enter selected `産` in RichEdit; `2` selected `山` in source
  mode. Both saves preserved the untouched suffix and CRLF, and the `.bak` bytes
  matched the original. The IME mode and previous foreground window were restored.

Local evidence (`events.txt`, `hanja-select.png`, `after-save.png`, original/backup):
`target/real-korean-ime/31714dca94474124bf21f5d2e2cc021f-inline/` and
`target/real-korean-ime/92d354fd91b940cea750fee0ee117e56-source/`.
This verifies an installed IME and its candidate UI, not physical keyboard
firmware, right-Ctrl mappings or other input methods.

The IME run exposed a separate source-mode warning after the editor's own Save;
ASCII-only input reproduced it with intact source and backup bytes. The source
editor now checks the active file's committed bytes on directory notifications.
`scripts/validate.ps1` covers self-save, unrelated files, a same-size external
rewrite with its timestamp restored, conflict refusal and retry with the local draft.

## Deliberately deferred / known limits

Physical keyboard mappings, other IMEs, clipboard interoperability, complete
accessibility, full Markdown rich editing, mixed-DPI, multi-instance and long-session/large-note resource stress
remain post-v1 work. Complex blocks and unsupported inline constructs use source
mode rather than lossy flattening. Edited text blocks have canonical Markdown
spelling; unedited document bytes remain outside the conversion.

Undo is bounded and not persisted. Plaintext recovery files remain after clearing
an association. M1 and pending-input publication are not a single transaction;
mismatches retain files and visibly block Save. Non-cooperating external writers,
power loss and exotic filesystems are not transaction guarantees. Windows builds
remain unsigned. No full Mermaid/Tinta compatibility or broad optimization claim.
