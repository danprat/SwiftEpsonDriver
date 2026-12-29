#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

BUNDLED_MODE=0
if [[ -x "${SCRIPT_DIR}/Driver/rastertoescp-swift" \
   && -x "${SCRIPT_DIR}/Driver/commandtoescp-swift" \
   && -x "${SCRIPT_DIR}/Driver/swiftepson-cli" \
   && -x "${SCRIPT_DIR}/Driver/swiftepson-usb" \
   && -f "${SCRIPT_DIR}/SwiftEpson-L120.ppd" ]]; then
  BUNDLED_MODE=1
fi

QUEUE_NAME="EPSON_L120_Swift"
QUEUE_DESC="EPSON L120 (Swift)"
QUEUE_LOCATION="USB Local"
PROTECTED_QUEUE="EPSON_L120_Series"

INSTALL_ROOT="/Library/Printers/SwiftEpson"
FILTERS_DIR="${INSTALL_ROOT}/Filters"
BIN_DIR="${INSTALL_ROOT}/bin"
PPDS_DIR="${INSTALL_ROOT}/PPDs"
if [[ "$BUNDLED_MODE" -eq 1 ]]; then
  PPD_SRC="${SCRIPT_DIR}/SwiftEpson-L120.ppd"
  BUILD_DIR="${SCRIPT_DIR}/Driver"
  MAYBE_APP="$(cd "${SCRIPT_DIR}/../.." && pwd)"
  if [[ "$MAYBE_APP" == *.app ]]; then
    APP_SRC="$MAYBE_APP"
  else
    APP_SRC="${REPO_ROOT}/build/SwiftEpson Utility.app"
  fi
else
  PPD_SRC="${REPO_ROOT}/Resources/SwiftEpson-L120.ppd"
  BUILD_DIR="${REPO_ROOT}/.build/release"
  APP_SRC="${REPO_ROOT}/build/SwiftEpson Utility.app"
fi
USB_BACKEND_DST="/usr/libexec/cups/backend/swiftepson-usb"
PPD_DST="${PPDS_DIR}/SwiftEpson-L120.ppd"
CLI_SYMLINK="/usr/local/bin/swiftepson-cli"
APP_NAME="SwiftEpson Utility.app"
APP_DST="/Applications/${APP_NAME}"

DRY_RUN=0
DEVICE_URI=""
WITH_APP=0

usage() {
  cat <<'EOF'
Usage: scripts/install.sh [options]

Installs SwiftEpsonDriver alongside the existing EPSON_L120_Series queue
without modifying or removing EPSON_L120_Series.

Options:
  --dry-run        Print actions without modifying the system (no sudo required)
  --uri <uri>      Override auto-detected Epson L120 USB URI
  --with-app       Also install build/SwiftEpson Utility.app to /Applications
                   (automatically enabled when the bundle already exists)
  -h, --help       Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --with-app)
      WITH_APP=1
      shift
      ;;
    --uri)
      if [[ $# -lt 2 || -z "${2}" ]]; then
        echo "ERROR: --uri requires a non-empty URI value." >&2
        exit 1
      fi
      DEVICE_URI="$2"
      shift 2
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

detect_epson_uri() {
  local detected=""
  if [[ -x "$USB_BACKEND_DST" ]]; then
    detected="$("$USB_BACKEND_DST" 2>/dev/null \
      | awk '/^direct swiftepson-usb:\/\// { print $2; exit }' || true)"
  elif [[ -x "${BUILD_DIR}/swiftepson-usb" ]]; then
    detected="$("${BUILD_DIR}/swiftepson-usb" 2>/dev/null \
      | awk '/^direct swiftepson-usb:\/\// { print $2; exit }' || true)"
  fi
  if [[ -z "$detected" ]] && command -v lpstat >/dev/null 2>&1; then
    detected="$(lpstat -v 2>/dev/null \
      | awk -F': ' '/[Ee][Pp][Ss][Oo][Nn].*L120|L120.*[Ee][Pp][Ss][Oo][Nn]/ && $2 ~ /^(swiftepson-usb|usb):\/\// { print $2; exit }' || true)"
    detected="${detected/#usb:\/\//swiftepson-usb://}"
  fi
  printf '%s' "$detected"
}

if [[ "$DRY_RUN" -eq 0 && "$EUID" -ne 0 ]]; then
  echo "ERROR: Please run with sudo (or pass --dry-run to preview)." >&2
  exit 1
fi

if [[ ! -f "$PPD_SRC" ]]; then
  echo "ERROR: PPD file not found: $PPD_SRC" >&2
  exit 1
fi

if [[ -z "$DEVICE_URI" ]]; then
  DEVICE_URI="$(detect_epson_uri)"
fi

if [[ -z "$DEVICE_URI" ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    DEVICE_URI="usb://EPSON/L120%20Series?serial=UNKNOWN"
    echo "NOTE: Could not auto-detect Epson L120 URI; using placeholder for dry-run: $DEVICE_URI"
  else
    echo "ERROR: Could not auto-detect Epson L120 USB URI from 'lpstat -v'." >&2
    echo "       Pass it explicitly with: sudo $0 --uri 'usb://EPSON/L120%20Series?serial=...'" >&2
    exit 1
  fi
fi

echo "==> SwiftEpsonDriver install plan"
if [[ "$BUNDLED_MODE" -eq 1 ]]; then
  echo "    Source:     Standalone app bundle (${SCRIPT_DIR})"
else
  echo "    Repo:       $REPO_ROOT"
fi
echo "    Target:     $INSTALL_ROOT"
echo "    Queue:      $QUEUE_NAME ($QUEUE_DESC)"
echo "    Device URI: $DEVICE_URI"
echo "    Preserves:  $PROTECTED_QUEUE (untouched)"
if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "    Mode:       DRY RUN (no changes will be made)"
fi

# 1. Build & ad-hoc codesign release binaries (repo mode only; standalone bundle is prebuilt & signed).
if [[ "$BUNDLED_MODE" -eq 1 ]]; then
  echo "==> Using prebuilt standalone binaries from ${BUILD_DIR} (skipping swift build)..."
  for bin in rastertoescp-swift commandtoescp-swift swiftepson-cli; do
    if [[ ! -x "${BUILD_DIR}/${bin}" ]]; then
      echo "ERROR: Expected bundled executable not found: ${BUILD_DIR}/${bin}" >&2
      exit 1
    fi
  done
else
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    echo "==> Building release binaries as ${SUDO_USER}..."
    run_cmd sudo -u "$SUDO_USER" -- swift build --package-path "$REPO_ROOT" -c release
  else
    echo "==> Building release binaries..."
    run_cmd swift build --package-path "$REPO_ROOT" -c release
  fi

  if [[ "$DRY_RUN" -eq 0 ]]; then
    for bin in rastertoescp-swift commandtoescp-swift swiftepson-cli; do
      if [[ ! -x "${BUILD_DIR}/${bin}" ]]; then
        echo "ERROR: Expected built executable not found: ${BUILD_DIR}/${bin}" >&2
        exit 1
      fi
    done
  fi

  echo "==> Ad-hoc codesigning executables..."
  for bin in rastertoescp-swift commandtoescp-swift swiftepson-cli; do
    if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
      run_cmd sudo -u "$SUDO_USER" -- codesign --force --sign - "${BUILD_DIR}/${bin}"
    else
      run_cmd codesign --force --sign - "${BUILD_DIR}/${bin}"
    fi
  done
fi

# 3. Create target directories and install binaries + PPD with root:wheel ownership.
echo "==> Installing filters, CLI, and PPD into ${INSTALL_ROOT}..."
run_cmd install -d -o root -g wheel -m 0755 "$FILTERS_DIR" "$BIN_DIR" "$PPDS_DIR"
run_cmd install -o root -g wheel -m 0755 "${BUILD_DIR}/rastertoescp-swift" "${FILTERS_DIR}/rastertoescp-swift"
run_cmd install -o root -g wheel -m 0755 "${BUILD_DIR}/commandtoescp-swift" "${FILTERS_DIR}/commandtoescp-swift"
run_cmd install -o root -g wheel -m 0755 "${BUILD_DIR}/swiftepson-cli" "${BIN_DIR}/swiftepson-cli"
run_cmd install -o root -g wheel -m 0755 "${BUILD_DIR}/swiftepson-usb" "${BIN_DIR}/swiftepson-usb"
run_cmd install -o root -g wheel -m 0700 "${BUILD_DIR}/swiftepson-usb" "$USB_BACKEND_DST"
run_cmd install -o root -g wheel -m 0644 "$PPD_SRC" "$PPD_DST"

# 4. Symlink CLI into /usr/local/bin if that directory exists.
if [[ -d /usr/local/bin ]]; then
  echo "==> Linking ${CLI_SYMLINK} -> ${BIN_DIR}/swiftepson-cli"
  run_cmd ln -sf "${BIN_DIR}/swiftepson-cli" "$CLI_SYMLINK"
else
  echo "==> Skipping ${CLI_SYMLINK} symlink (/usr/local/bin does not exist)"
fi

# 5. Register side-by-side CUPS queue (never touches EPSON_L120_Series).
echo "==> Registering CUPS queue ${QUEUE_NAME} (preserving ${PROTECTED_QUEUE})..."
run_cmd lpadmin -p "$QUEUE_NAME" -E \
  -v "$DEVICE_URI" \
  -P "$PPD_DST" \
  -D "$QUEUE_DESC" \
  -L "$QUEUE_LOCATION"

# 6. Optionally install SwiftEpson Utility.app to /Applications when --with-app
#    is passed or when the bundle already exists in build/.
SHOULD_INSTALL_APP=0
if [[ "$WITH_APP" -eq 1 || -d "$APP_SRC" ]]; then
  SHOULD_INSTALL_APP=1
fi

if [[ "$SHOULD_INSTALL_APP" -eq 1 ]]; then
  if [[ -d "$APP_SRC" && "$APP_SRC" == "$APP_DST" ]]; then
    echo "==> ${APP_NAME} is already installed at ${APP_DST} (skipping self-copy)."
  elif [[ -d "$APP_SRC" ]]; then
    echo "==> Installing ${APP_NAME} to ${APP_DST}..."
    run_cmd rm -rf "$APP_DST"
    run_cmd ditto "$APP_SRC" "$APP_DST"
    run_cmd codesign --verify --deep --strict "$APP_DST"
  elif [[ "$DRY_RUN" -eq 1 ]]; then
    echo "NOTE: ${APP_SRC} does not exist yet; run ./scripts/bundle-app.sh before installing with --with-app."
    echo "==> Would install ${APP_NAME} to ${APP_DST}..."
    run_cmd rm -rf "$APP_DST"
    run_cmd ditto "$APP_SRC" "$APP_DST"
  else
    echo "ERROR: --with-app specified, but bundle not found: ${APP_SRC}" >&2
    echo "       Build it first with: ./scripts/bundle-app.sh" >&2
    exit 1
  fi
else
  echo "==> Skipping ${APP_NAME} (bundle not found at ${APP_SRC}; pass --with-app after running ./scripts/bundle-app.sh)."
fi

echo "==> Done."
if [[ "$DRY_RUN" -eq 0 ]]; then
  echo "    Verify with: lpstat -v && swiftepson-cli status --queue ${QUEUE_NAME}"
fi
