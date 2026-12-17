#!/bin/bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$ROOT"

version=$(sed -n 's/^version = "\([^"]*\)"$/\1/p' Cargo.toml | head -1)
[[ -n "$version" ]] || { echo 'Could not read Cargo.toml version' >&2; exit 1; }
binary=target/release/rusty-note
[[ -x "$binary" ]] || { echo "Missing $binary; build the release binary first" >&2; exit 1; }
python3 scripts/generate-notices.py

out="${RUSTY_NOTE_PACKAGE_DIR:-$ROOT/out}"
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
case "$out/" in
  "$ROOT/out/"*|"$ROOT/target/"*) ;;
  *) echo 'Package output must be under the project out/ or target/ directory' >&2; exit 1 ;;
esac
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
arch=$(/usr/bin/lipo -archs "$binary")
case "$arch" in arm64|x86_64) ;; *) echo "Expected a single-architecture Mac binary, got: $arch" >&2; exit 1 ;; esac
stem="rusty-note-$version-macos-$arch"
mkdir "$tmp/volume"
/usr/bin/ditto "$app" "$tmp/volume/Rusty Note.app"
ln -s /Applications "$tmp/volume/Applications"
/usr/bin/hdiutil create -quiet -fs HFS+ -format UDZO -volname 'Rusty Note' \
  -srcfolder "$tmp/volume" "$tmp/$stem.dmg"
/usr/bin/ditto -c -k --keepParent "$app" "$tmp/$stem.zip"
(cd "$tmp" && /usr/bin/shasum -a 256 "$stem.dmg" > "$stem.dmg.sha256")
mv "$tmp/$stem.dmg" "$tmp/$stem.dmg.sha256" "$tmp/$stem.zip" "$out/"
printf 'Installer: %s.dmg\nChecksum:  %s.dmg.sha256\nPortable:  %s.zip\n' "$out/$stem" "$out/$stem" "$out/$stem"
