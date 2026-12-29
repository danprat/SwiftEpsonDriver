#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

VERSION="1.0.0"
SKIP_BUILD=0
OUTPUT_DIR="${REPO_ROOT}/build"

usage() {
  cat <<'EOF'
Usage: scripts/build-pkg.sh [options]

Builds a native macOS installer package (.pkg) containing:
  1. SwiftEpson L120 CUPS Driver (filters, PPD, swiftepson-cli, postinstall queue setup)
  2. SwiftEpson Utility.app (installed to /Applications/SwiftEpson Utility.app)

Options:
  --version <ver>    Package version string (default: 1.0.0)
  --output <dir>     Output directory for the .pkg archive (default: build)
  --skip-build       Reuse existing build/SwiftEpson Utility.app and .build/release binaries
  -h, --help         Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      if [[ $# -lt 2 || -z "${2}" ]]; then
        echo "ERROR: --version requires a value." >&2
        exit 1
      fi
      VERSION="$2"
      shift 2
      ;;
    --output)
      if [[ $# -lt 2 || -z "${2}" ]]; then
        echo "ERROR: --output requires a directory path." >&2
        exit 1
      fi
      OUTPUT_DIR="$2"
      shift 2
      ;;
    --skip-build)
      SKIP_BUILD=1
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

if [[ "$OUTPUT_DIR" != /* ]]; then
  OUTPUT_DIR="${REPO_ROOT}/${OUTPUT_DIR}"
fi

APP_NAME="SwiftEpson Utility.app"
APP_BUNDLE="${REPO_ROOT}/build/${APP_NAME}"
RELEASE_DIR="${REPO_ROOT}/.build/release"
PPD_SRC="${REPO_ROOT}/Resources/SwiftEpson-L120.ppd"
PKG_OUT="${OUTPUT_DIR}/SwiftEpson-L120-${VERSION}.pkg"

if [[ "$SKIP_BUILD" -eq 0 \
   || ! -d "$APP_BUNDLE" \
   || ! -x "${RELEASE_DIR}/rastertoescp-swift" \
   || ! -x "${RELEASE_DIR}/commandtoescp-swift" \
   || ! -x "${RELEASE_DIR}/swiftepson-cli" \
   || ! -x "${RELEASE_DIR}/swiftepson-usb" ]]; then
  echo "==> Building release binaries and ${APP_NAME}..."
  "${SCRIPT_DIR}/bundle-app.sh" --release
else
  echo "==> Reusing existing release binaries and ${APP_BUNDLE} (--skip-build)..."
fi

for required in \
  "${RELEASE_DIR}/rastertoescp-swift" \
  "${RELEASE_DIR}/commandtoescp-swift" \
  "${RELEASE_DIR}/swiftepson-cli" \
  "${RELEASE_DIR}/swiftepson-usb" \
  "$PPD_SRC"; do
  if [[ ! -e "$required" ]]; then
    echo "ERROR: Required file not found: $required" >&2
    exit 1
  fi
done

mkdir -p "$OUTPUT_DIR"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/swiftepson-pkg.XXXXXX")"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Component 1: SwiftEpson L120 CUPS Driver & CLI
# ---------------------------------------------------------------------------
DRIVER_ROOT="${WORK_DIR}/driver-root"
DRIVER_SCRIPTS="${WORK_DIR}/driver-scripts"
mkdir -p \
  "${DRIVER_ROOT}/Library/Printers/SwiftEpson/Filters" \
  "${DRIVER_ROOT}/Library/Printers/SwiftEpson/bin" \
  "${DRIVER_ROOT}/Library/Printers/SwiftEpson/PPDs" \
  "${DRIVER_ROOT}/Library/Printers/PPDs/Contents/Resources" \
  "${DRIVER_ROOT}/usr/libexec/cups/backend" \
  "$DRIVER_SCRIPTS"

install -m 0755 "${RELEASE_DIR}/rastertoescp-swift" "${DRIVER_ROOT}/Library/Printers/SwiftEpson/Filters/rastertoescp-swift"
install -m 0755 "${RELEASE_DIR}/commandtoescp-swift" "${DRIVER_ROOT}/Library/Printers/SwiftEpson/Filters/commandtoescp-swift"
install -m 0755 "${RELEASE_DIR}/swiftepson-cli" "${DRIVER_ROOT}/Library/Printers/SwiftEpson/bin/swiftepson-cli"
install -m 0755 "${RELEASE_DIR}/swiftepson-usb" "${DRIVER_ROOT}/Library/Printers/SwiftEpson/bin/swiftepson-usb"
install -m 0700 "${RELEASE_DIR}/swiftepson-usb" "${DRIVER_ROOT}/usr/libexec/cups/backend/swiftepson-usb"
install -m 0644 "$PPD_SRC" "${DRIVER_ROOT}/Library/Printers/SwiftEpson/PPDs/SwiftEpson-L120.ppd"
install -m 0644 "$PPD_SRC" "${DRIVER_ROOT}/Library/Printers/PPDs/Contents/Resources/SwiftEpson-L120.ppd"

cat > "${DRIVER_SCRIPTS}/postinstall" <<'POSTINSTALL'
#!/usr/bin/env bash
set -euo pipefail

QUEUE_NAME="EPSON_L120_Swift"
QUEUE_DESC="EPSON L120 (Swift)"
QUEUE_LOCATION="USB Local"
INSTALL_ROOT="/Library/Printers/SwiftEpson"
PPD_PRIMARY="${INSTALL_ROOT}/PPDs/SwiftEpson-L120.ppd"
PPD_SYSTEM="/Library/Printers/PPDs/Contents/Resources/SwiftEpson-L120.ppd"
CLI_BIN="${INSTALL_ROOT}/bin/swiftepson-cli"
USB_BACKEND="/usr/libexec/cups/backend/swiftepson-usb"
CLI_SYMLINK="/usr/local/bin/swiftepson-cli"

# Enforce SIP-safe root:wheel ownership and permissions for CUPS filters, backend, and PPDs.
chown -R root:wheel "$INSTALL_ROOT"
chmod 0755 "$INSTALL_ROOT" "${INSTALL_ROOT}/Filters" "${INSTALL_ROOT}/bin" "${INSTALL_ROOT}/PPDs"
chmod 0755 "${INSTALL_ROOT}/Filters/rastertoescp-swift" "${INSTALL_ROOT}/Filters/commandtoescp-swift" "$CLI_BIN" "${INSTALL_ROOT}/bin/swiftepson-usb"
chmod 0644 "$PPD_PRIMARY"

if [[ -f "$USB_BACKEND" ]]; then
  chown root:wheel "$USB_BACKEND"
  chmod 0700 "$USB_BACKEND"
fi

if [[ -f "$PPD_SYSTEM" ]]; then
  chown root:wheel "$PPD_SYSTEM"
  chmod 0644 "$PPD_SYSTEM"
fi

if [[ -d /usr/local/bin ]]; then
  ln -sf "$CLI_BIN" "$CLI_SYMLINK"
fi

detect_epson_uri() {
  local detected=""
  if [[ -x "$USB_BACKEND" ]]; then
    detected="$("$USB_BACKEND" 2>/dev/null \
      | awk '/^direct swiftepson-usb:\/\// { print $2; exit }' || true)"
  fi
  if [[ -z "$detected" ]] && command -v lpstat >/dev/null 2>&1; then
    detected="$(lpstat -v 2>/dev/null \
      | awk -F': ' '/[Ee][Pp][Ss][Oo][Nn].*L120|L120.*[Ee][Pp][Ss][Oo][Nn]/ && $2 ~ /^(swiftepson-usb|usb):\/\// { print $2; exit }' || true)"
    detected="${detected/#usb:\/\//swiftepson-usb://}"
  fi
  if [[ -z "$detected" ]] && command -v lpinfo >/dev/null 2>&1; then
    detected="$(lpinfo -v 2>/dev/null \
      | awk '/^direct usb:\/\/[Ee][Pp][Ss][Oo][Nn].*L120/ { print $2; exit }' || true)"
    detected="${detected/#usb:\/\//swiftepson-usb://}"
  fi
  printf '%s' "$detected"
}

DEVICE_URI="$(detect_epson_uri)"
if [[ -n "$DEVICE_URI" ]]; then
  # Register side-by-side queue without modifying or removing EPSON_L120_Series.
  if lpadmin -p "$QUEUE_NAME" -E \
      -v "$DEVICE_URI" \
      -P "$PPD_PRIMARY" \
      -D "$QUEUE_DESC" \
      -L "$QUEUE_LOCATION"; then
    echo "Registered CUPS queue ${QUEUE_NAME} on ${DEVICE_URI}."
  else
    echo "WARNING: Could not register CUPS queue ${QUEUE_NAME}; driver files remain installed." >&2
  fi
else
  echo "INFO: No connected Epson L120 USB URI detected; add the printer later in System Settings or SwiftEpson Utility."
fi

exit 0
POSTINSTALL
chmod 0755 "${DRIVER_SCRIPTS}/postinstall"

echo "==> Building component package SwiftEpson-Driver.pkg..."
pkgbuild \
  --root "$DRIVER_ROOT" \
  --scripts "$DRIVER_SCRIPTS" \
  --identifier "com.swiftepson.driver.l120" \
  --version "$VERSION" \
  --install-location "/" \
  --ownership recommended \
  "${WORK_DIR}/SwiftEpson-Driver.pkg"

# ---------------------------------------------------------------------------
# Component 2: SwiftEpson Utility.app
# ---------------------------------------------------------------------------
APP_ROOT="${WORK_DIR}/app-root"
mkdir -p "$APP_ROOT"
ditto "$APP_BUNDLE" "${APP_ROOT}/${APP_NAME}"

APP_COMPONENT_PLIST="${WORK_DIR}/app-component.plist"
pkgbuild --analyze --root "$APP_ROOT" "$APP_COMPONENT_PLIST"
/usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "$APP_COMPONENT_PLIST"

echo "==> Building component package SwiftEpson-Utility.pkg..."
pkgbuild \
  --root "$APP_ROOT" \
  --component-plist "$APP_COMPONENT_PLIST" \
  --identifier "com.swiftepson.utility" \
  --version "$VERSION" \
  --install-location "/Applications" \
  --ownership recommended \
  "${WORK_DIR}/SwiftEpson-Utility.pkg"

# ---------------------------------------------------------------------------
# Product Archive (.pkg)
# ---------------------------------------------------------------------------
RES_DIR="${WORK_DIR}/resources"
mkdir -p "$RES_DIR"

cat > "${RES_DIR}/welcome.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<style>
  body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 13px; line-height: 1.5; color: #1d1d1f; margin: 16px; }
  h1 { font-size: 18px; margin-bottom: 8px; }
  ul { padding-left: 20px; }
  code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; }
</style>
</head>
<body>
  <h1>SwiftEpson L120 Driver &amp; Utility</h1>
  <p>This installer sets up the native Swift CUPS driver and desktop utility app for Epson L120 Series printers on macOS 15 (Apple Silicon).</p>
  <p>Installed items:</p>
  <ul>
    <li>CUPS filters and CLI in <code>/Library/Printers/SwiftEpson/</code></li>
    <li>PPD definition in <code>/Library/Printers/SwiftEpson/PPDs/</code> and <code>/Library/Printers/PPDs/Contents/Resources/</code></li>
    <li>Side-by-side print queue <code>EPSON_L120_Swift</code> (named <strong>EPSON L120 (Swift)</strong>) when the printer is connected over USB</li>
    <li>Desktop and menu bar app at <code>/Applications/SwiftEpson Utility.app</code></li>
  </ul>
  <p>Any existing <code>EPSON_L120_Series</code> queue is preserved without changes.</p>
</body>
</html>
HTML

cat > "${RES_DIR}/conclusion.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<style>
  body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 13px; line-height: 1.5; color: #1d1d1f; margin: 16px; }
  h1 { font-size: 18px; margin-bottom: 8px; }
  ul { padding-left: 20px; }
  code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; }
</style>
</head>
<body>
  <h1>Installation Complete</h1>
  <p>SwiftEpson L120 Driver &amp; Utility is ready to use.</p>
  <ul>
    <li>Open <strong>SwiftEpson Utility</strong> from <code>/Applications</code> to monitor USB and queue status, run Nozzle Check, Head Cleaning, Print Head Alignment, or inspect <code>.prn</code> streams.</li>
    <li>Select <strong>EPSON L120 (Swift)</strong> in any macOS print dialog (<code>Cmd+P</code>) to print through the native Swift ESC/P2 driver.</li>
    <li>Your existing <code>EPSON_L120_Series</code> queue remains available for comparison and fallback.</li>
  </ul>
</body>
</html>
HTML

cat > "${WORK_DIR}/distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>SwiftEpson L120 Driver &amp; Utility</title>
  <options customize="allow" require-scripts="false" hostArchitectures="arm64"/>
  <volume-check>
    <allowed-os-versions>
      <os-version min="15.0"/>
    </allowed-os-versions>
  </volume-check>
  <welcome file="welcome.html"/>
  <conclusion file="conclusion.html"/>
  <choices-outline>
    <line choice="choice.driver"/>
    <line choice="choice.utility"/>
  </choices-outline>
  <choice id="choice.driver"
          title="SwiftEpson L120 CUPS Driver &amp; CLI"
          description="Installs rastertoescp-swift, commandtoescp-swift, swiftepson-cli, and PPD, then registers the side-by-side EPSON_L120_Swift queue if connected."
          start_selected="true"
          enabled="true">
    <pkg-ref id="com.swiftepson.driver.l120"/>
  </choice>
  <choice id="choice.utility"
          title="SwiftEpson Utility.app"
          description="Installs the native macOS window and menu bar utility app to /Applications/SwiftEpson Utility.app."
          start_selected="true"
          enabled="true">
    <pkg-ref id="com.swiftepson.utility"/>
  </choice>
  <pkg-ref id="com.swiftepson.driver.l120" version="${VERSION}" onConclusion="none">SwiftEpson-Driver.pkg</pkg-ref>
  <pkg-ref id="com.swiftepson.utility" version="${VERSION}" onConclusion="none">SwiftEpson-Utility.pkg</pkg-ref>
</installer-gui-script>
XML

echo "==> Building product archive ${PKG_OUT}..."
rm -f "$PKG_OUT"
productbuild \
  --distribution "${WORK_DIR}/distribution.xml" \
  --resources "$RES_DIR" \
  --package-path "$WORK_DIR" \
  "$PKG_OUT"

echo "==> Done: ${PKG_OUT}"
ls -lh "$PKG_OUT"
