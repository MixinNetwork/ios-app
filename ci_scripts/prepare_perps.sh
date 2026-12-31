#!/bin/sh
set -eu

lock="$SRCROOT/perps.properties"
version=$(sed -n 's/^version=//p' "$lock")
sdk=$(sed -n 's/^nsh=//p' "$lock")
checksum=$(sed -n 's/^sha256=//p' "$lock")
# A newer NSH host runs older packages; the reverse is not guaranteed.
newest=$(printf '%s\n%s\n' "$sdk" "$1" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
[ -n "$sdk" ] && [ "$newest" = "$1" ] || { echo "error: Perps requires NSH $sdk or newer, found $1" >&2; exit 1; }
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
