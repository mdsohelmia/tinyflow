#!/bin/bash
# Builds the pinned TinyASR commit into Vendor/CTinyASR.xcframework.
set -euo pipefail

COMMIT=82df8aaa266baacd80f54f80459028dd24e55b31
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Vendor/CTinyASR.xcframework"

if [ "$(cat "$OUT/.commit" 2>/dev/null || true)" = "$COMMIT" ]; then
  echo "TinyASR is up to date"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The full repository is about 2 GB of models. Fetch only the source.
mkdir "$WORK/src"
cd "$WORK/src"
git init -q .
git remote add origin https://github.com/dkaraush/tinyasr
git sparse-checkout set --no-cone '/src/' '/include/' '/Cargo.toml' '/LICENSE'
git fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
git checkout -q FETCH_HEAD

MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api --target aarch64-apple-darwin

mkdir "$WORK/headers"
cp include/tinyasr.h include/tinylid.h "$WORK/headers/"
cat > "$WORK/headers/module.modulemap" <<'MAP'
module CTinyASR {
  header "tinyasr.h"
  header "tinylid.h"
  export *
}
MAP

xcodebuild -create-xcframework \
  -library target/aarch64-apple-darwin/release/libtinyasr.a \
  -headers "$WORK/headers" \
  -output "$WORK/CTinyASR.xcframework"

mkdir -p "$ROOT/Vendor"
cp LICENSE "$ROOT/Vendor/TinyASR-LICENSE"
echo "$COMMIT" > "$WORK/CTinyASR.xcframework/.commit"
rm -rf "$OUT"
mv "$WORK/CTinyASR.xcframework" "$OUT"
echo "Built $OUT"
