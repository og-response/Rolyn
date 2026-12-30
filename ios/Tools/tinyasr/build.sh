#!/usr/bin/env bash
# Rebuilds ios/Vendor/TinyASR.xcframework from a pinned tinyasr commit.
# Needs Rust with the targets below: rustup target add <target>
set -euo pipefail

COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
REPOSITORY=https://github.com/dkaraush/tinyasr.git
TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-ios-macabi)

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT="$HERE/../../Vendor/TinyASR.xcframework"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git -C "$WORK" init -q source
cd "$WORK/source"
git remote add origin "$REPOSITORY"
git sparse-checkout set --no-cone '/*' '!/models/'
git fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
git checkout -q FETCH_HEAD

git apply "$HERE/own-speech-detector.patch"
rm -r src/lid src/onnx.rs include

export IPHONEOS_DEPLOYMENT_TARGET=18.0
export RUSTFLAGS="--remap-path-prefix=$WORK=. --remap-path-prefix=$HOME=."
ARGUMENTS=()
for target in "${TARGETS[@]}"; do
    cargo build --quiet --release --features c-api --target "$target"
    strip -S -x "target/$target/release/libtinyasr.a" 2>/dev/null
    ARGUMENTS+=(-library "target/$target/release/libtinyasr.a" -headers "$HERE/include")
done

rm -rf "$OUTPUT"
xcodebuild -create-xcframework "${ARGUMENTS[@]}" -output "$OUTPUT" >/dev/null
cp LICENSE "$OUTPUT/LICENSE"
echo "Built $OUTPUT"
