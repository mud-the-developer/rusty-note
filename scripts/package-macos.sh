#!/bin/bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

version=$(sed -n 's/^version = "\([^"]*\)"$/\1/p' Cargo.toml | head -1)
[[ -n "$version" ]] || { echo 'Could not read Cargo.toml version' >&2; exit 1; }
binary=target/release/rusty-note
[[ -x "$binary" ]] || { echo "Missing $binary; build the release binary first" >&2; exit 1; }

out="$ROOT/out"
app="$out/Rusty Note.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/rusty-note"
cp LICENSE THIRD_PARTY_NOTICES.txt "$app/Contents/Resources/"
cp macos/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $version" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$app/Contents/Info.plist"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iconset="$tmp/AppIcon.iconset"
mkdir "$iconset"
source="$ROOT/assets/rusty-note.png"
for size in 16 32 128 256 512; do
  sips -s format png -z "$size" "$size" "$source" --out "$iconset/icon_${size}x${size}.png" >/dev/null
  doubled=$((size * 2))
  sips -s format png -z "$doubled" "$doubled" "$source" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"
archive="$out/rusty-note-$version-macos-$(uname -m).zip"
rm -f "$archive"
/usr/bin/ditto -c -k --keepParent "$app" "$archive"
echo "Created $app and $archive"
