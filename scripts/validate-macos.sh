#!/bin/bash
# Run from a logged-in macOS desktop, after cargo build --locked --release.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p target/macos-smoke
root=$(mktemp -d "$PWD/target/macos-smoke/run.XXXXXX")
cp tests/fixtures/{macos-sticky.md,fixture.png} "$root/"
for width in 460 340; do
  for light in true false; do
    case_path="$root/$width-$light"
    printf '{"light":%s,"width":%s,"height":550}' "$light" "$width" > "$case_path.json"
    target/release/rusty-note --read-only --state-file "$case_path.json" \
      --smoke-output "$case_path.png" "$root/macos-sticky.md"
    test -s "$case_path.png"
  done
done
cmp tests/fixtures/macos-sticky.md "$root/macos-sticky.md"
test ! -e "$root/inline-drafts"
test ! -e "$root/macos-sticky.md.bak"
printf 'Owned-window PNGs: %s\n' "$root"
