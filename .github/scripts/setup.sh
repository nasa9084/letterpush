#!/bin/bash
# Prepare a CI job: select the newest Xcode, install XcodeGen (pinned version, hash-checked),
# build libgit2 (skipped when Vendor/Clibgit2.xcframework was restored from the cache), and generate the project
set -euo pipefail

XCODEGEN_VERSION="2.48.0"
XCODEGEN_SHA256="620c9f0dc10849f94728ab5df52d225ebab8187439dd6fee1925e59e80dff892"

newest=$(ls -d /Applications/Xcode_*.app | sort -V | tail -1)
sudo xcode-select -s "$newest/Contents/Developer"
xcodebuild -version

tmp="${RUNNER_TEMP:-/tmp}"
curl -fsSL -o "$tmp/xcodegen.zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip"
echo "$XCODEGEN_SHA256  $tmp/xcodegen.zip" | shasum -a 256 -c -
rm -rf "$tmp/xcodegen"
unzip -q "$tmp/xcodegen.zip" -d "$tmp"

command -v cmake >/dev/null || brew install cmake
start=$SECONDS
"$(dirname "$0")/../../scripts/build-libgit2.sh"
echo "libgit2: $((SECONDS - start)) s"

"$tmp/xcodegen/bin/xcodegen" generate
