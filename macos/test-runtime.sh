#!/bin/bash
set -euo pipefail

source_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
build_dir="$source_dir/../build"
mkdir -p "$build_dir"
staging="$(mktemp -d "$build_dir/.steno-tests.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
sources=()
for source in "$source_dir"/*.swift; do
    [[ "$source" == "$source_dir/App.swift" ]] || sources+=("$source")
done
xcrun swiftc -swift-version 5 -module-cache-path "$build_dir/.runtime-module-cache" \
    -I "$source_dir/../Sources/CSQLite" "$source_dir"/../Sources/StenoCore/*.swift \
    "${sources[@]}" "$source_dir/Tests/OverlayRuntimeTests.swift" -o "$staging/OverlayRuntimeTests"
"$staging/OverlayRuntimeTests"
