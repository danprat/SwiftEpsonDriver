#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=0
OLD_QUEUE="EPSON_L120_Series"
EPSON_DIR="/Library/Printers/EPSON"
PPD_DIR="/Library/Printers/PPDs/Contents/Resources"
FIREWIRE_BACKEND="/usr/libexec/cups/backend/epsonfirewire"
USB_KEXT="/Library/Extensions/EPSONUSBPrintClass.kext"

usage() {
  cat <<'EOF'
Usage: scripts/remove-epson-official.sh [options]

Removes the official Epson InkjetPrinter2 driver components so you can test
SwiftEpsonDriver cleanly on its own.
Never touches /Library/Printers/SwiftEpson, EPSON_L120_Swift, or SwiftEpson Utility.app.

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

echo "==> Official Epson driver removal plan"
echo "    Removes queue:   ${OLD_QUEUE} (if present)"
echo "    Removes dir:     ${EPSON_DIR}"
echo "    Removes PPDs:    ${PPD_DIR}/EPSON*.gz"
echo "    Removes backend: ${FIREWIRE_BACKEND}"
echo "    Removes kext:    ${USB_KEXT}"
echo "    Forgets pkgs:    com.epson.pkg.ijpdrv.*"
echo "    Preserves:       /Library/Printers/SwiftEpson, EPSON_L120_Swift, SwiftEpson Utility.app"
if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "    Mode:            DRY RUN (no changes will be made)"
fi

# 1. Remove official CUPS queue if present
if command -v lpstat >/dev/null 2>&1 && lpstat -p "$OLD_QUEUE" >/dev/null 2>&1; then
  echo "==> Removing CUPS queue ${OLD_QUEUE}..."
  run_cmd lpadmin -x "$OLD_QUEUE"
else
  echo "==> CUPS queue ${OLD_QUEUE} not present; skipping."
fi

# 2. Remove /Library/Printers/EPSON
if [[ -d "$EPSON_DIR" ]]; then
  echo "==> Removing ${EPSON_DIR}..."
  run_cmd rm -rf "$EPSON_DIR"
else
  echo "==> ${EPSON_DIR} not present; skipping."
fi

# 3. Remove official Epson PPD archives (never touches SwiftEpson-L120.ppd)
shopt -s nullglob
epson_ppds=("${PPD_DIR}"/EPSON*.gz)
shopt -u nullglob
if [[ ${#epson_ppds[@]} -gt 0 ]]; then
  echo "==> Removing ${#epson_ppds[@]} official Epson PPD file(s) from ${PPD_DIR}..."
  run_cmd rm -f "${epson_ppds[@]}"
else
  echo "==> No EPSON*.gz PPDs found in ${PPD_DIR}; skipping."
fi

# 4. Remove Epson firewire CUPS backend
if [[ -e "$FIREWIRE_BACKEND" ]]; then
  echo "==> Removing ${FIREWIRE_BACKEND}..."
  run_cmd rm -f "$FIREWIRE_BACKEND"
else
  echo "==> ${FIREWIRE_BACKEND} not present; skipping."
fi

# 5. Remove Epson USB class kext
if [[ -d "$USB_KEXT" ]]; then
  echo "==> Removing ${USB_KEXT}..."
  run_cmd rm -rf "$USB_KEXT"
else
  echo "==> ${USB_KEXT} not present; skipping."
fi

# 6. Forget official Epson installer receipts
receipts="$(pkgutil --pkgs 2>/dev/null | grep '^com\.epson\.pkg\.ijpdrv\.' || true)"
if [[ -n "$receipts" ]]; then
  while IFS= read -r receipt; do
    [[ -z "$receipt" ]] && continue
    echo "==> Forgetting package receipt: ${receipt}"
    run_cmd pkgutil --forget "$receipt"
  done <<< "$receipts"
else
  echo "==> No com.epson.pkg.ijpdrv.* receipts found; skipping."
fi

# 7. Unload codeless Epson kext & clear kext staging cache so macOS stops injecting
#    "USB Printing Class" = /Library/Printers/EPSON/CIOSupport/EPSONUSBPrintClass.plugin
if command -v kmutil >/dev/null 2>&1; then
  echo "==> Unloading com.epson.print.kext.USBPrintClass and clearing kext staging..."
  run_cmd kmutil unload -b com.epson.print.kext.USBPrintClass || true
  run_cmd kmutil clear-staging
fi

echo "==> Done."
echo "    If the printer is plugged in, unplug/replug USB (or power-cycle it once) to clear the cached USB property."
echo "    Next: open \"build/SwiftEpson-L120-1.1.0.pkg\" to install SwiftEpsonDriver cleanly."
