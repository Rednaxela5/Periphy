#!/bin/bash
# Signs an app ad hoc. Sparkle's helpers come first, one by one, because codesign --deep
# would remove the rights that one of them needs.
#
# Run:    scripts/sign-app.sh path/to/Periphy.app
set -euo pipefail

app="$1"
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign --force --sign - "$sparkle/XPCServices/Installer.xpc"
codesign --force --sign - --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
codesign --force --sign - "$sparkle/Autoupdate"
codesign --force --sign - "$sparkle/Updater.app"
codesign --force --sign - "$app/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
