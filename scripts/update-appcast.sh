#!/bin/bash
# Adds dist/Periphy-<version>.dmg to appcast.xml, with the notes from CHANGELOG.md, and signs both.
# The key comes from SPARKLE_PRIVATE_KEY if it is set (on GitHub), else from your Keychain.
# Upload the disk image to the GitHub release first, or the app finds an update it cannot get.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(python3 tools/release.py version)"
image="dist/Periphy-$version.dmg"
[[ -f "$image" ]] || { echo "$image is missing. Run scripts/build-release.sh first." >&2; exit 1; }
tools="$(scripts/sparkle-tools.sh)"

work="$(mktemp -d)"
trap 'rm -r "$work"' EXIT
cp "$image" "$work/"
python3 tools/release.py notes > "$work/Periphy-$version.md"
[[ -f appcast.xml ]] && cp appcast.xml "$work/"

options=(--embed-release-notes --maximum-deltas 0 -o "$work/appcast.xml"
         --link "https://github.com/Rednaxela5/Periphy"
         --download-url-prefix "https://github.com/Rednaxela5/Periphy/releases/download/v$version/")
if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    printf '%s' "$SPARKLE_PRIVATE_KEY" | "$tools/generate_appcast" --ed-key-file - "${options[@]}" "$work" 2>&1 | tee "$work/log"
else
    "$tools/generate_appcast" --account periphy "${options[@]}" "$work" 2>&1 | tee "$work/log"
fi

# Sparkle only warns about this, but no copy of the app would accept the update.
if grep -q "does not match" "$work/log"; then
    echo "The private key does not belong to the public key in the app. Nothing was changed." >&2
    exit 1
fi
python3 tools/release.py check-appcast "$work/appcast.xml"
cp "$work/appcast.xml" appcast.xml
echo "appcast.xml now offers $version"
