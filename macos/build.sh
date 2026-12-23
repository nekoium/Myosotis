#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
build="$PWD/target/macos"
name=Myosotis
sources=(macos/*.swift)
if [[ ${1:-} == --acceptance ]]; then
    # A separate entry point: no resident delegate or live screen capture in this product.
    name=Myosotis-Preview
    sources=(macos/{Bindings,Canvas,Gesture,Output,Overlay}.swift macos/acceptance/*.swift)
fi
app="$build/$name.app"
exe="$app/Contents/MacOS/$name"
mkdir -p "$build/modules" "$app/Contents/MacOS" "$app/Contents/Resources" "$build/Myosotis.iconset" .tmp
export CLANG_MODULE_CACHE_PATH="$build/modules"
version=$(awk -F'"' '/^version = / {print $2;exit}' Cargo.toml)
cp macos/Info.plist "$app/Contents/Info.plist"
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
if [[ $name != Myosotis ]]; then
    plutil -replace CFBundleExecutable -string "$name" "$app/Contents/Info.plist"
    plutil -replace CFBundleName -string "$name" "$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string io.github.nekoium.Myosotis.Synthetic "$app/Contents/Info.plist"
fi
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
for n in 16 32 128 256; do
    sips -z "$n" "$n" assets/myosotis.png --out "$build/Myosotis.iconset/icon_${n}x${n}.png" >/dev/null
    sips -z "$((2*n))" "$((2*n))" assets/myosotis.png --out "$build/Myosotis.iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$build/Myosotis.iconset" -o "$app/Contents/Resources/Myosotis.icns"
if [[ -n ${MYOSOTIS_CORE:-} ]]; then
    # Explicit input for split-host builds. Never implicitly reuse an old library.
    cp "$MYOSOTIS_CORE" "$build/libink.a"
else
    rustc --edition 2021 --crate-type staticlib -C opt-level=3 -C panic=abort -C lto macos/core.rs -o "$build/libink.a"
fi
xcrun swiftc -swift-version 5 -O -whole-module-optimization -module-cache-path "$build/modules" \
    -import-objc-header macos/Core.h "${sources[@]}" "$build/libink.a" -framework Carbon -o "$exe"
strip -x "$exe"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
archive="$build/$name-$(uname -m).zip"
ditto -c -k --keepParent "$app" "$archive"
installed=$(find "$app" -type f -exec stat -f %z {} + | awk '{s+=$1} END {print s}')
compressed=$(stat -f %z "$archive")
echo "$(uname -m): $installed bytes installed, $compressed bytes zipped"
(( installed < 20000000 && compressed < 10000000 ))
if [[ ${1:-} == --test ]]; then
    if [[ -z ${MYOSOTIS_CORE:-} ]]; then
        rustc --edition 2021 --test macos/core.rs -o "$build/core-tests"
        "$build/core-tests"
    else
        echo 'Split-host build: run rustc --edition 2021 --test macos/core.rs on the Rust host.'
    fi
    "$exe" --offscreen-test
fi
