#!/bin/bash
# Prints the folder with Sparkle's tools: generate_keys, generate_appcast and sign_update.
# Gets them first if needed, in the version set in App/project.yml.
# Needs Xcode and XcodeGen (brew install xcodegen).
set -euo pipefail
cd "$(dirname "$0")/../App"

if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p 2>/dev/null)" != *.app/* ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

xcodegen generate --quiet >&2
xcodebuild -project Periphy.xcodeproj -scheme Periphy -derivedDataPath build.noindex -resolvePackageDependencies -quiet >&2
echo "$PWD/build.noindex/SourcePackages/artifacts/sparkle/Sparkle/bin"
