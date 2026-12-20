#!/bin/zsh
set -eu
cd "${0:A:h}"
case "${1:-}" in
    '') [[ $# -eq 0 ]] || exit 2 ;;
    --shared-pkg) [[ $# -eq 1 ]] || exit 2 ;;
    *) echo "Usage: $0 [--shared-pkg]" >&2; exit 2 ;;
esac
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/MXControl.app"
mkdir -p "$app/Contents/MacOS"
mkdir -p "$app/Contents/Resources"
cp Assets/MX.icns Assets/MenuTemplate.png Assets/MouseRender.png "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "${TMPDIR:-/tmp}/mxmodules" -O Sources/*.swift -o "$app/Contents/MacOS/MXControl"
Tools/sign-local.sh "$app"
chmod a+r "$app/Contents/_CodeSignature/CodeResources"
codesign --verify --strict --verbose "$app"
if [[ "${1:-}" == --shared-pkg ]]; then
    sh Tools/package-shared.sh "$app" "MX-Control-All-Users.pkg"
else
    ditto -c -k --norsrc --keepParent "$app" "MX-Control.zip"
fi
