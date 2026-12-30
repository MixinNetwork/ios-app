#!/bin/sh
set -eu

version=0.11.1
checksum=3d01eb66dca7d8f3402506ca27c8c5fe0778e7606e972faf5f62d4787e1d6541
archive="${PROJECT_TEMP_DIR}/nsh-embed-ios-$version.zip"
if [ ! -f "$archive" ]; then
    curl -fsSL --retry 2 "https://github.com/longbridge/nsh/releases/download/v$version/nsh-embed-ios.zip" -o "$archive.tmp"
    echo "$checksum  $archive.tmp" | shasum -a 256 -c -
    mv "$archive.tmp" "$archive"
fi

framework=NativeShell
if [ "$CONFIGURATION" = Debug ]; then framework=NativeShellDev; fi
slice=ios-arm64
target="arm64-apple-ios$IPHONEOS_DEPLOYMENT_TARGET"
if [ "$PLATFORM_NAME" = iphonesimulator ]; then slice=ios-arm64-simulator; target="$target-simulator"; fi
path="nsh-embed-ios/$framework.xcframework/$slice"
out="$DERIVED_FILE_DIR/nsh"
mkdir -p "$out"
unzip -qo "$archive" "$path/*" -d "$out"
rm -rf "$out/NativeShell.framework"
ditto "$out/$path/NativeShell.framework" "$out/NativeShell.framework"

# The official framework is static and brings its own rust_eh_personality. Together with the ones Mixin
# already links, that exceeds the three personality routines a compact unwind table can hold, so relink it
# as a dynamic framework with a table of its own. Do not use -no_compact_unwind instead: it breaks try/catch.
: > "$out/empty.swift"
xcrun -sdk "$PLATFORM_NAME" swiftc -emit-library -target "$target" -module-name NativeShellDynamic "$out/empty.swift" \
    -Xlinker -force_load -Xlinker "$out/$path/NativeShell.framework/NativeShell" -Xlinker -dead_strip \
    -Xlinker -install_name -Xlinker @rpath/NativeShell.framework/NativeShell \
    -o "$out/NativeShell.framework/NativeShell"
if [ "$CONFIGURATION" = Release ]; then xcrun strip -Sx "$out/NativeShell.framework/NativeShell"; fi

embedded="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/NativeShell.framework"
rm -rf "$embedded"
ditto "$out/NativeShell.framework" "$embedded"
rm -rf "$embedded/Modules"
if [ "${CODE_SIGNING_ALLOWED:-NO}" = YES ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$embedded"
fi

/bin/sh "$SRCROOT/ci_scripts/prepare_perps.sh" "$version"
