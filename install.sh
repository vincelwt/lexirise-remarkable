#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

HOST=""
TARGET="rmpp"
RESTART_XOVI="1"
SKIP_BUILD="0"

usage() {
  cat <<'EOF'
Usage: ./install.sh <remarkable-ip-or-host> [options]

Options:
  --target <rmpp|move|rm2>   Device architecture (default: rmpp)
  --skip-build               Deploy existing dist/<target> bundle without rebuilding
  --no-restart               Do not restart XOVI/xochitl after deploying

After installing, open AppLoad -> Lexirise on your tablet and tap the 6-digit
pairing code from https://lexirise.app/settings (Account -> reMarkable).
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --target) TARGET="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD="1"; shift ;;
    --no-restart) RESTART_XOVI="0"; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      if [ -z "$HOST" ]; then
        HOST="$1"
        shift
      else
        echo "Unexpected argument: $1" >&2
        usage
        exit 1
      fi
      ;;
  esac
done

if [ -z "$HOST" ]; then
  usage
  exit 1
fi

if [ "$SKIP_BUILD" != "1" ]; then
  "$SCRIPT_DIR/build.sh" "$TARGET"
fi

case "$TARGET" in
  rm2|armv7) BUNDLE_DIR="$SCRIPT_DIR/dist/rm2" ;;
  *) BUNDLE_DIR="$SCRIPT_DIR/dist/rmpp" ;;
esac

if [ ! -f "$BUNDLE_DIR/backend/entry" ] || [ ! -f "$BUNDLE_DIR/resources.rcc" ]; then
  echo "Error: bundle not found in $BUNDLE_DIR. Run ./build.sh $TARGET first." >&2
  exit 1
fi

REMOTE_DIR="/home/root/xovi/exthome/appload/lexirise"
SSH_TARGET="root@${HOST}"

echo "==> Deploying Lexirise AppLoad bundle to ${SSH_TARGET}:${REMOTE_DIR}"
ssh "$SSH_TARGET" "mkdir -p ${REMOTE_DIR}/backend /home/root/.local/share/lexirise-remarkable"
scp "$BUNDLE_DIR/manifest.json" "$BUNDLE_DIR/icon.png" "$BUNDLE_DIR/resources.rcc" "${SSH_TARGET}:${REMOTE_DIR}/"
scp "$BUNDLE_DIR/backend/entry" "${SSH_TARGET}:${REMOTE_DIR}/backend/entry"
ssh "$SSH_TARGET" "chown -R root:root ${REMOTE_DIR} && chmod 644 ${REMOTE_DIR}/manifest.json ${REMOTE_DIR}/icon.png ${REMOTE_DIR}/resources.rcc && chmod 755 ${REMOTE_DIR}/backend/entry"

if [ "$RESTART_XOVI" = "1" ]; then
  echo "==> Restarting XOVI (xochitl)"
  ssh "$SSH_TARGET" "if [ -x /home/root/xovi/start ]; then /home/root/xovi/start; else echo 'Note: /home/root/xovi/start not found. Install Vellum + appload first.'; fi"
fi

echo "==> Done! Open AppLoad -> Lexirise on your reMarkable and enter your 6-digit pairing code."
