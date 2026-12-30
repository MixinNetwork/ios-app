#!/bin/sh
set -eu

lock="$SRCROOT/perps.properties"
version=$(sed -n 's/^version=//p' "$lock")
sdk=$(sed -n 's/^nsh=//p' "$lock")
checksum=$(sed -n 's/^sha256=//p' "$lock")
[ "$sdk" = "$1" ] || { echo "error: Perps requires NSH $sdk, found $1" >&2; exit 1; }
archive="$PROJECT_TEMP_DIR/perps-$version.zip"
if [ ! -f "$archive" ]; then
    curl -fsSL --retry 2 "https://github.com/MixinNetwork/nsh-module-dist/releases/download/perps-v$version/perps.zip" -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
if [ "$(shasum -a 256 < "$archive" | awk '{print $1}')" != "$checksum" ]; then
    rm -f "$archive"
    echo "error: Invalid checksum for Perps $version" >&2
    exit 1
fi

out="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/nsh-perps"
rm -rf "$out"
mkdir -p "$out"
unzip -qo "$archive" -d "$out"
