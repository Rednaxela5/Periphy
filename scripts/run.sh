#!/bin/bash
# Builds Periphy (Debug), signs it ad hoc, quits any running copy and opens the new one.
# Needs Xcode and XcodeGen (brew install xcodegen).
set -euo pipefail
cd "$(dirname "$0")/../App"

command -v xcodegen >/dev/null || { echo "XcodeGen is missing. Run: brew install xcodegen" >&2; exit 1; }

# xcodebuild needs Xcode. Use it for this script only if the Command Line Tools are selected.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p 2>/dev/null)" != *.app/* ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

app="$PWD/build.noindex/Build/Products/Debug/Periphy.app"

echo "Generating the project"
xcodegen generate --quiet

echo "Building"
xcodebuild -project Periphy.xcodeproj -scheme Periphy -configuration Debug \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath build.noindex -quiet CODE_SIGNING_ALLOWED=NO build

echo "Signing"
../scripts/sign-app.sh "$app"

if pkill -x -U "$(id -u)" Periphy; then
    echo "Quitting the running copy"
    for _ in {1..50}; do
        pgrep -x -U "$(id -u)" Periphy >/dev/null || break
        sleep 0.1
    done
fi

echo "Opening $app"
open "$app"
