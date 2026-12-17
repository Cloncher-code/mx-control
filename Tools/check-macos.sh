#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
    echo "This check needs an Apple Silicon Mac with Command Line Tools." >&2
    exit 1
fi
./test.sh
out=$(mktemp -d)
trap 'rm -rf -- "$out"' EXIT
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O -warnings-as-errors \
    -module-cache-path "$out/cache" -Xlinker -no_adhoc_codesign \
    Sources/*.swift -o "$out/MXControl-check"
file "$out/MXControl-check"
otool -l "$out/MXControl-check" | grep -A5 LC_BUILD_VERSION
plutil -lint Info.plist
