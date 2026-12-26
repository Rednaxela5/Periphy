#!/bin/bash
# Installs XcodeGen on a GitHub runner. The version and its SHA-256 are in the workflow.
# On your own Mac, use: brew install xcodegen
set -euo pipefail
cd "$RUNNER_TEMP"

curl --fail --silent --show-error --location --proto "=https" --output xcodegen.zip \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip"
echo "$XCODEGEN_SHA256  xcodegen.zip" | shasum -a 256 --check
unzip -q xcodegen.zip
echo "$RUNNER_TEMP/xcodegen/bin" >> "$GITHUB_PATH"
