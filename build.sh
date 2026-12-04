#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:-rmpp}"

case "$TARGET" in
  rmpp|move|aarch64)
    RUST_TARGET="aarch64-unknown-linux-musl"
    BUNDLE_NAME="rmpp"
    OUT_DIR="$SCRIPT_DIR/dist/rmpp"
    ;;
  rm2|armv7)
    RUST_TARGET="armv7-unknown-linux-musleabihf"
    BUNDLE_NAME="rm2"
    OUT_DIR="$SCRIPT_DIR/dist/rm2"
    ;;
  host)
    RUST_TARGET=""
    BUNDLE_NAME="host"
    OUT_DIR="$SCRIPT_DIR/dist/host"
    ;;
  *)
    echo "Usage: $0 [rmpp|move|rm2|host]" >&2
    exit 1
    ;;
esac

export PATH="$HOME/.cargo/bin:$HOME/.bun/bin:$PATH"

echo "==> Building Lexirise for reMarkable ($TARGET)"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/backend"

cp "$SCRIPT_DIR/manifest.json" "$SCRIPT_DIR/icon.png" "$OUT_DIR/"

if command -v rcc >/dev/null 2>&1; then
  echo "==> Compiling resources.rcc via system rcc"
  rcc --binary -o "$OUT_DIR/resources.rcc" "$SCRIPT_DIR/application.qrc"
elif command -v bun >/dev/null 2>&1; then
  echo "==> Compiling resources.rcc via scripts/build-rcc.ts"
  bun "$SCRIPT_DIR/scripts/build-rcc.ts" "$SCRIPT_DIR/application.qrc" "$OUT_DIR/resources.rcc"
else
  echo "Error: neither Qt rcc nor bun found to build resources.rcc" >&2
  exit 1
fi

echo "==> Building Rust backend ($TARGET)"
pushd "$SCRIPT_DIR/backend" >/dev/null
if [ -n "$RUST_TARGET" ]; then
  cargo build --release --target "$RUST_TARGET"
  cp "target/$RUST_TARGET/release/entry" "$OUT_DIR/backend/entry"
else
  cargo build --release
  cp "target/release/entry" "$OUT_DIR/backend/entry"
fi
popd >/dev/null

chmod 644 "$OUT_DIR/manifest.json" "$OUT_DIR/icon.png" "$OUT_DIR/resources.rcc"
chmod 755 "$OUT_DIR/backend/entry"

if [ "$BUNDLE_NAME" != "host" ]; then
  ARCHIVE="$SCRIPT_DIR/dist/lexirise-remarkable-${BUNDLE_NAME}.tar.gz"
  COPYFILE_DISABLE=1 tar -C "$OUT_DIR" -czf "$ARCHIVE" manifest.json icon.png resources.rcc backend/entry
  echo "==> Archive ready at $ARCHIVE"
fi

echo "==> Bundle ready at $OUT_DIR"
ls -lh "$OUT_DIR" "$OUT_DIR/backend"
