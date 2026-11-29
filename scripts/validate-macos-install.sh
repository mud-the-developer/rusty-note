#!/bin/bash
# Test a locally built DMG, not an untrusted download. Never overwrite an installed app.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 || $1 != *.dmg || ( $# -eq 2 && $2 != --user-install ) ]]; then
  echo "Usage: $0 FILE.dmg [--user-install]" >&2; exit 2
fi
dir=$(cd "$(dirname "$1")" && pwd -P)
file=$(basename "$1")
(cd "$dir" && /usr/bin/shasum -a 256 -- "$file" | cmp - "$file.sha256")
/usr/bin/hdiutil verify -quiet "$dir/$file"

cd "$(dirname "$0")/.."
mkdir -p target/macos-install
run=$(mktemp -d "$(pwd -P)/target/macos-install/run.XXXXXX")
volume="$run/volume"
# The interactive check uses a fresh, private subfolder of the real user Applications folder.
if [[ ${2:-} == --user-install ]]; then
  [[ -d "$HOME/Applications" ]] || { echo 'User install check requires an existing ~/Applications folder' >&2; exit 1; }
  install=$(mktemp -d "$HOME/Applications/Rusty Note Install Check.XXXXXX")
else
  install="$run/Applications"; mkdir "$install"
fi
app="$install/Rusty Note.app"
mounted=0
cleanup() {
  if [[ $mounted == 1 ]]; then /usr/bin/hdiutil detach "$volume"; fi
  rm -rf "$app"   # Only the copy inside this run's new directory.
  rmdir "$install"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir "$volume"
/usr/bin/hdiutil attach -quiet -readonly -noautoopen -nobrowse -mountpoint "$volume" "$dir/$file"
mounted=1
[[ -L "$volume/Applications" && $(readlink "$volume/Applications") == /Applications ]]
[[ -d "$volume/Rusty Note.app" && ! -L "$volume/Rusty Note.app" ]]
/usr/bin/ditto "$volume/Rusty Note.app" "$app"
/usr/bin/hdiutil detach "$volume" -quiet
mounted=0

/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
plist="$app/Contents/Info.plist"
/usr/bin/plutil -lint "$plist"
[[ $(/usr/bin/plutil -extract CFBundleIdentifier raw "$plist") == com.mud-the-developer.rusty-note ]]
[[ $(/usr/bin/plutil -extract CFBundleExecutable raw "$plist") == rusty-note ]]
binary="$app/Contents/MacOS/rusty-note"
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$plist")
[[ $(/usr/bin/plutil -extract CFBundleVersion raw "$plist") == "$version" ]]
[[ $(/usr/bin/plutil -extract CFBundleDocumentTypes.0.LSItemContentTypes.0 raw "$plist") == net.daringfireball.markdown ]]
[[ $(/usr/bin/plutil -extract CFBundleDocumentTypes.0.LSHandlerRank raw "$plist") == Alternate ]]
[[ $file == "rusty-note-$version-macos-$(/usr/bin/lipo -archs "$binary").dmg" ]]
test -s "$app/Contents/Resources/AppIcon.icns"
cmp LICENSE "$app/Contents/Resources/LICENSE"
cmp THIRD_PARTY_NOTICES.txt "$app/Contents/Resources/THIRD_PARTY_NOTICES.txt"
[[ $("$binary" --help) == 'Rusty Note '* ]]

if [[ ${2:-} == --user-install ]]; then
  # Policy assessment is separate from a local, unquarantined install-and-launch test.
  policy=0; /usr/sbin/spctl --assess --type execute --verbose=4 "$app" > "$run/gatekeeper.txt" 2>&1 || policy=$?
  printf 'Gatekeeper exit %s: ' "$policy"; /bin/cat "$run/gatekeeper.txt"
  cp tests/fixtures/{macos-sticky.md,fixture.png,inline-sticker.md} "$run/"
  # Use different document-event and CLI paths: only the former proves Open With worked.
  /usr/bin/open -n -W -a "$app" "$run/macos-sticky.md" --args --read-only \
    --state-file "$run/state.json" --smoke-output "$run/installed.png" "$run/inline-sticker.md"
  test -s "$run/installed.png"
  [[ $(/usr/bin/plutil -extract selected raw "$run/state.json") == "$run/macos-sticky.md" ]]
  cmp tests/fixtures/macos-sticky.md "$run/macos-sticky.md"
  cmp tests/fixtures/inline-sticker.md "$run/inline-sticker.md"
  test ! -e "$run/inline-drafts"
  test ! -e "$run/macos-sticky.md.bak"
fi
cleanup
trap - EXIT
[[ ! -e "$app" ]]
printf 'Local install check passed (copy, eject, run, remove): %s\n' "$dir/$file"
printf 'Check directory: %s\n' "$run"
