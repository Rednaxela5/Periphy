#!/bin/bash
# Builds Periphy (Release, Apple silicon and Intel), signs it ad hoc and makes the disk image.
# Output: dist/Periphy-<version>.dmg and dist/Periphy-<version>.dmg.sha256
# Needs Xcode and XcodeGen (brew install xcodegen).
#
# Run:    scripts/build-release.sh
#         scripts/build-release.sh SETTING=value     (build settings for a test)
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"

command -v xcodegen >/dev/null || { echo "XcodeGen is missing. Run: brew install xcodegen" >&2; exit 1; }

# xcodebuild needs Xcode. Use it for this script only if the Command Line Tools are selected.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p 2>/dev/null)" != *.app/* ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

app="$root/App/build.noindex/Build/Products/Release/Periphy.app"
plist="$app/Contents/Info.plist"

echo "Building"
(cd App && xcodegen generate --quiet && xcodebuild -project Periphy.xcodeproj -scheme Periphy \
    -configuration Release -destination "generic/platform=macOS" -derivedDataPath build.noindex -quiet \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO "$@" build)

if [[ -z "$(plutil -extract SUPublicEDKey raw "$plist")" ]]; then
    echo "SPARKLE_PUBLIC_KEY is empty in App/project.yml, so this app could never update itself." >&2
    echo "See docs/RELEASING.md for how to create the key." >&2
    exit 1
fi
for arch in arm64 x86_64; do
    [[ " $(lipo -archs "$app/Contents/MacOS/Periphy") " == *" $arch "* ]] || { echo "The app lacks $arch." >&2; exit 1; }
done

echo "Signing"
scripts/sign-app.sh "$app"

version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
name="Periphy-$version.dmg"
staging="$(mktemp -d)"
trap 'rm -r "$staging"' EXIT
ditto "$app" "$staging/Periphy.app"
ln -s /Applications "$staging/Applications"

echo "Making the disk image"
mkdir -p dist
hdiutil create -quiet -ov -volname Periphy -srcfolder "$staging" -fs HFS+ -format UDZO "dist/$name"
hdiutil verify -quiet "dist/$name"
(cd dist && shasum -a 256 "$name" | tee "$name.sha256")
echo "Done: dist/$name, build $(plutil -extract CFBundleVersion raw "$plist")"
