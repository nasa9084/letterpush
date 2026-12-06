#!/bin/bash
# Build libgit2 as a static XCFramework (Vendor/Clibgit2.xcframework) for iOS devices and the simulator.
#
# libgit2 is used only for local work (object database, pack indexing, trees, commits, pack building).
# All network traffic is Letterpush's own smart HTTP client, so libgit2 is built without HTTPS or SSH.
# zlib is the bundled copy, and SHA-1, SHA-256, regex and the HTTP parser are libgit2's built-in ones,
# so the library needs nothing from the system beyond libc and pthreads.
#
# Swift imports it as the module Clibgit2 (module.modulemap next to the headers).
set -euo pipefail

LIBGIT2_VERSION="v1.9.7"
LIBGIT2_COMMIT="49e408b3208bc3093757a1c2db938d3590f3f412"
DEPLOYMENT_TARGET="17.0"

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/Vendor/Clibgit2.xcframework"
work="${RUNNER_TEMP:-/tmp}/libgit2-build"

if [ -d "$out" ]; then
  echo "$out already exists"
  exit 0
fi

rm -rf "$work"
mkdir -p "$work"
git clone --quiet --depth 1 --branch "$LIBGIT2_VERSION" https://github.com/libgit2/libgit2 "$work/src"
actual=$(git -C "$work/src" rev-parse HEAD)
if [ "$actual" != "$LIBGIT2_COMMIT" ]; then
  echo "libgit2 $LIBGIT2_VERSION is $actual, expected $LIBGIT2_COMMIT" >&2
  exit 1
fi

build() { # build <sysroot> <architectures>
  local sysroot="$1" archs="$2" dir="$work/build-$1"
  cmake -S "$work/src" -B "$dir" \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$sysroot" \
    -DCMAKE_OSX_ARCHITECTURES="$archs" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_TESTS=OFF \
    -DBUILD_CLI=OFF \
    -DBUILD_EXAMPLES=OFF \
    -DUSE_HTTPS=OFF \
    -DUSE_SSH=OFF \
    -DUSE_GSSAPI=OFF \
    -DUSE_NTLMCLIENT=OFF \
    -DUSE_ICONV=OFF \
    -DUSE_SHA1=CollisionDetection \
    -DUSE_SHA256=Builtin \
    -DREGEX_BACKEND=builtin \
    -DUSE_HTTP_PARSER=builtin \
    -DUSE_BUNDLED_ZLIB=ON \
    > "$dir.log"
  cmake --build "$dir" --config Release -j "$(sysctl -n hw.ncpu)" >> "$dir.log"
  echo "$dir/libgit2.a"
}

device=$(build iphoneos arm64)
simulator=$(build iphonesimulator "arm64;x86_64")

headers="$work/headers"
cp -R "$work/src/include" "$headers"
cat > "$headers/module.modulemap" <<'EOF'
module Clibgit2 {
    umbrella header "git2.h"
    export *
}
EOF

mkdir -p "$root/Vendor"
xcodebuild -create-xcframework \
  -library "$device" -headers "$headers" \
  -library "$simulator" -headers "$headers" \
  -output "$out"
cp "$work/src/COPYING" "$root/Vendor/libgit2-COPYING"
echo "Built $out ($LIBGIT2_VERSION)"
