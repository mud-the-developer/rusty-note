"""Build THIRD_PARTY_NOTICES.txt from the current checkout's locked Cargo graph."""

import argparse
import hashlib
import json
import platform
import subprocess
from pathlib import Path

OUTPUT = Path("THIRD_PARTY_NOTICES.txt")
SUPPLEMENTS = Path(__file__).resolve().parent / "notices"
LEGAL_NAMES = ("license", "licence", "unlicense", "copyright", "copying", "notice", "authors")


def legal_files(package):
    root = Path(package["manifest_path"]).parent
    paths = {
        p for p in root.iterdir() if p.name.lower().startswith(LEGAL_NAMES) and p.is_file()
    }
    if package["license_file"]:
        paths.add(root / package["license_file"])
    for path in sorted(paths, key=lambda p: p.relative_to(root).as_posix()):
        yield path.relative_to(root).as_posix(), path.read_text(encoding="utf-8")

    # This specific published crate declares MIT but omits its license file.
    if (package["name"], package["version"]) == ("gpui-pretext", "0.6.2"):
        for name in ("gpui-pretext-NOTICE.txt", "pretext-LICENSE.txt"):
            yield f"upstream/{name}", (SUPPLEMENTS / name).read_text(encoding="utf-8")


def notices(tag):
    # No --filter-platform: package both OS inventories, including build dependencies.
    metadata = json.loads(
        subprocess.check_output(["cargo", "metadata", "--locked", "--format-version", "1"])
    )
    packages = metadata["packages"]
    root = next(p for p in packages if p["id"] == metadata["resolve"]["root"])
    if root["name"] != "rusty-note":
        raise SystemExit("Run in a Rusty Note checkout")
    version = root["version"]
    lock = Path("Cargo.lock").read_bytes().replace(b"\r\n", b"\n")
    lines = [f"THIRD-PARTY NOTICES - Rusty Note {version}", ""]
    if tag:
        targets = {
            f"v{version}": "x86_64-pc-windows-msvc",
            f"macos-v{version}": "aarch64-apple-darwin",
        }
        if tag not in targets:
            raise SystemExit(f"Tag {tag} does not match Rusty Note {version}")
        cargo = subprocess.check_output(["cargo", "--version"], text=True).strip()
        lines.extend([
            f"Release: {tag} ({targets[tag]})",
            f"Generated with {cargo}, Python {platform.python_version()}",
        ])
    else:
        lines.append("Distribution: Windows x64 and macOS (Apple Silicon or Intel).")
    lines.extend([
        "Inventory: all locked Cargo dependencies, including build tools and other",
        "targets. Not every package is linked into each binary. See LICENSE for Rusty Note.",
        "Declared licenses are upstream metadata, not a new licensing grant.",
        "Identical texts are included once and referenced by section.",
        f"Cargo.lock SHA256 (LF): {hashlib.sha256(lock).hexdigest()}",
    ])
    sections = {}
    for package in sorted(packages, key=lambda p: (p["name"], p["version"])):
        if package is root:
            continue
        name, version = package["name"], package["version"]
        if package["source"] != "registry+https://github.com/rust-lang/crates.io-index":
            raise SystemExit(f"Review non-crates.io source for {name} {version}")
        lines.extend(["", f"{name} {version}",
                      f"  Declared license: {package['license'] or package['license_file']}",
                      f"  Source: https://crates.io/crates/{name}/{version}"])
        files = list(legal_files(package))
        if not files:
            raise SystemExit(f"Missing license text for {name} {version}")
        for filename, text in files:
            if not text.strip():
                raise SystemExit(f"Empty {filename} for {name} {version}")
            section = sections.setdefault(text.rstrip(), f"[L{len(sections) + 1:03}]")
            lines.append(f"  {filename} -> {section}")
    for text, section in sections.items():
        lines.extend(["", "=" * 78, section, "=" * 78, text])
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail instead of rewriting stale notices")
    parser.add_argument("--release-tag", help="label a standalone notice in a historical release checkout")
    args = parser.parse_args()
    generated = notices(args.release_tag)
    if args.check:
        if not OUTPUT.exists() or OUTPUT.read_text(encoding="utf-8") != generated:
            raise SystemExit(f"Stale {OUTPUT}; run python3 scripts/generate-notices.py")
    else:
        OUTPUT.write_bytes(generated.encode("utf-8"))


if __name__ == "__main__":
    main()
