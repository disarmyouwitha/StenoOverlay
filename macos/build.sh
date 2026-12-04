#!/bin/bash
set -euo pipefail

source_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
build_dir="$source_dir/../build"
app="$build_dir/Steno Overlay.app"
mkdir -p "$build_dir"

staging="$(mktemp -d "$build_dir/.steno-build.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
staged_app="$staging/Steno Overlay.app"
mkdir -p "$staged_app/Contents/MacOS"

for arch in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -module-cache-path "$build_dir/.module-cache" -I "$source_dir/../Sources/CSQLite" -target "$arch-apple-macosx14.0" \
        "$source_dir"/../Sources/StenoCore/*.swift "$source_dir"/*.swift \
        -o "$staging/StenoOverlay-$arch"
done
xcrun lipo -create "$staging/StenoOverlay-arm64" "$staging/StenoOverlay-x86_64" \
    -output "$staged_app/Contents/MacOS/StenoOverlay"
cp "$source_dir/Info.plist" "$staged_app/Contents/Info.plist"
ditto "$source_dir/Resources" "$staged_app/Contents/Resources"
codesign --force --sign - "$staged_app"
codesign --verify --strict "$staged_app"

ditto "$staged_app" "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
