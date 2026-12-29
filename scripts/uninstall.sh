#!/usr/bin/env bash
set -euo pipefail

QUEUE_NAME="EPSON_L120_Swift"
PROTECTED_QUEUE="EPSON_L120_Series"
INSTALL_ROOT="/Library/Printers/SwiftEpson"
PPD_SYSTEM="/Library/Printers/PPDs/Contents/Resources/SwiftEpson-L120.ppd"
USB_BACKEND="/usr/libexec/cups/backend/swiftepson-usb"
CLI_TARGET="${INSTALL_ROOT}/bin/swiftepson-cli"
CLI_SYMLINK="/usr/local/bin/swiftepson-cli"
APP_DST="/Applications/SwiftEpson Utility.app"

DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: scripts/uninstall.sh [options]

Removes SwiftEpsonDriver, the side-by-side EPSON_L120_Swift queue, and
/Applications/SwiftEpson Utility.app (when present).
Explicitly preserves the existing EPSON_L120_Series queue.

Options:
  --dry-run        Print actions without modifying the system (no sudo required)
  -h, --help       Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

run_cmd() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run]'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

if [[ "$DRY_RUN" -eq 0 && "$EUID" -ne 0 ]]; then
  echo "ERROR: Please run with sudo (or pass --dry-run to preview)." >&2
  exit 1
fi

echo "==> SwiftEpsonDriver uninstall plan"
echo "    Removes queue: ${QUEUE_NAME} (if present)"
echo "    Removes dir:   ${INSTALL_ROOT}"
echo "    Removes app:   ${APP_DST} (if present)"
echo "    Preserves:     ${PROTECTED_QUEUE} (untouched)"
if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "    Mode:          DRY RUN (no changes will be made)"
fi

# 1. Remove side-by-side CUPS queue if registered.
if command -v lpstat >/dev/null 2>&1 && lpstat -p "$QUEUE_NAME" >/dev/null 2>&1; then
  echo "==> Removing CUPS queue ${QUEUE_NAME}..."
  run_cmd lpadmin -x "$QUEUE_NAME"
else
  echo "==> CUPS queue ${QUEUE_NAME} is not present; skipping lpadmin -x."
fi

# 2. Remove /usr/local/bin/swiftepson-cli only if it symlinks to our binary.
if [[ -L "$CLI_SYMLINK" ]]; then
  LINK_TARGET="$(readlink "$CLI_SYMLINK")"
  if [[ "$LINK_TARGET" == "$CLI_TARGET" ]]; then
    echo "==> Removing symlink ${CLI_SYMLINK} -> ${LINK_TARGET}"
    run_cmd rm -f "$CLI_SYMLINK"
  else
    echo "==> Leaving ${CLI_SYMLINK} untouched (points to ${LINK_TARGET}, not ${CLI_TARGET})."
  fi
else
  echo "==> Symlink ${CLI_SYMLINK} not present; skipping."
fi

# 3. Remove /Library/Printers/SwiftEpson/ and system PPD copy
if [[ -d "$INSTALL_ROOT" || "$DRY_RUN" -eq 1 ]]; then
  echo "==> Removing ${INSTALL_ROOT}..."
  run_cmd rm -rf "$INSTALL_ROOT"
else
  echo "==> ${INSTALL_ROOT} not present; skipping."
fi

if [[ -f "$PPD_SYSTEM" ]]; then
  echo "==> Removing ${PPD_SYSTEM}..."
  run_cmd rm -f "$PPD_SYSTEM"
else
  echo "==> ${PPD_SYSTEM} not present; skipping."
fi

if [[ -f "$USB_BACKEND" ]]; then
  echo "==> Removing ${USB_BACKEND}..."
  run_cmd rm -f "$USB_BACKEND"
else
  echo "==> ${USB_BACKEND} not present; skipping."
fi

# 4. Remove /Applications/SwiftEpson Utility.app if present.
if [[ -d "$APP_DST" ]]; then
  echo "==> Removing ${APP_DST}..."
  run_cmd rm -rf "$APP_DST"
else
  echo "==> ${APP_DST} not present; skipping."
fi

echo "==> Done. Existing queue ${PROTECTED_QUEUE} was preserved."
