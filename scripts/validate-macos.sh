#!/bin/bash
# Run from a logged-in macOS desktop, after cargo build --locked --release.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p target/macos-smoke
root=$(mktemp -d "$PWD/target/macos-smoke/run.XXXXXX")
workspace="$root/Workspace"
mkdir -p "$workspace/Projects"
cp tests/fixtures/macos-sticky.md "$workspace/Welcome.md"
cp tests/fixtures/fixture.png "$workspace/"
# Exercise a real BOM/CRLF Markdown file without altering the tracked LF fixture.
{ printf '\357\273\277'; awk '{sub(/\r$/, ""); printf "%s\r\n", $0}' tests/fixtures/macos-workspace.md; } \
  > "$workspace/Projects/회의록.md"
cp "$workspace/Projects/회의록.md" "$root/original.md"
for width in 460 340; do
  for light in true false; do
    case_path="$root/$width-$light"
    printf '{"light":%s,"width":%s,"height":550}' "$light" "$width" > "$case_path.json"
    target/release/rusty-note --read-only --state-file "$case_path.json" \
      --notes-dir "$workspace" --smoke-output "$case_path.png" "$workspace/Welcome.md"
    test -s "$case_path.png"
  done
done
cmp tests/fixtures/macos-sticky.md "$workspace/Welcome.md"
test ! -e "$workspace/Welcome.md.bak"
test ! -e "$root/inline-drafts"

# Link the test driver only into this launcher, leaving the shipping binary unchanged.
xcrun --sdk macosx clang -fobjc-arc -mmacosx-version-min=12.0 -Imacos -Wall -Werror \
  -c tests/macos-workflow.m -o "$root/driver.o"
rustc --edition=2024 --crate-name rusty_note_workflow src/main.rs \
  --extern "rusty_note=target/release/librusty_note.rlib" -L dependency=target/release/deps \
  -C "link-arg=$root/driver.o" -o "$root/workflow"
RN_WORKFLOW_RUN="$root" "$root/workflow" --state-file "$root/edit-state.json" \
  --notes-dir "$workspace" "$workspace/Welcome.md"
cmp "$root/original.md" "$workspace/Projects/회의록.md.bak"
cmp tests/fixtures/macos-sticky.md "$workspace/Welcome.md"
printf 'Owned-window PNGs: %s\n' "$root"
