#!/bin/sh
# Build only; does not install, elevate privileges, stop apps, or modify any account.
set -eu
die() { printf '%s\n' "$*" >&2; exit 1; }
[ "$#" -eq 2 ] || die 'Usage: package-shared.sh /path/to/MXControl.app /path/to/output.pkg'
[ "$(uname -s)" = Darwin ] || die 'Building a native installer requires macOS.'
case "$1" in /*) app=$1 ;; *) app=$PWD/$1 ;; esac
case "$2" in /*) output=$2 ;; *) output=$PWD/$2 ;; esac
[ "${app##*/}" = MXControl.app ] && [ -d "$app" ] && [ ! -L "$app" ] ||
    die 'Expected a real MXControl.app bundle.'
case "$output" in *.pkg) ;; *) die 'Output must end in .pkg.' ;; esac
parent=$(dirname "$output")
[ -d "$parent" ] || die 'Output directory does not exist.'
[ ! -e "$output" ] && [ ! -L "$output" ] || die 'Output already exists.'
payload_plist="$app/Contents/Info.plist"
[ "$(plutil -extract CFBundleIdentifier raw -o - "$payload_plist")" = app.mxcontrol.personal ] ||
    die 'Unexpected bundle identifier.'
version=$(plutil -extract CFBundleVersion raw -o - "$payload_plist")
case "$version" in ''|*[!0-9]*) die 'Expected an integer build number.' ;; esac
codesign --verify --strict --verbose "$app"
tool_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
scratch=$(mktemp -d "$parent/.mxcontrol-pkg.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$scratch/root"
ditto "$app" "$scratch/root/MXControl.app"
codesign --verify --strict --verbose "$scratch/root/MXControl.app"
pkgbuild --root "$scratch/root" --component-plist "$tool_dir/shared-component.plist" \
    --identifier app.mxcontrol.personal.pkg --version "$version" \
    --ownership recommended --install-location /Applications "$scratch/MXControl.pkg"
# Publish only the finished package, without replacing an earlier artifact.
# -T is not portable to macOS; -h prevents following a directory symlink.
ln -h "$scratch/MXControl.pkg" "$output"
printf 'Created %s (build %s)\n' "$output" "$version"
