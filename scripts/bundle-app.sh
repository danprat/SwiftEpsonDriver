#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

CONFIG="release"
OUTPUT_DIR="${REPO_ROOT}/build"
OPEN_APP=0
APP_NAME="SwiftEpson Utility.app"
EXECUTABLE_NAME="SwiftEpsonUtility"

usage() {
  cat <<'EOF'
Usage: scripts/bundle-app.sh [options]

Builds SwiftEpsonUtility and assembles a self-contained macOS .app bundle with
a procedurally generated AppIcon.icns, PPD, and install/uninstall scripts.

Options:
  --debug            Build the debug configuration
  --release          Build the release configuration (default)
  --output <dir>     Output directory for the .app bundle (default: build)
  --open             Open the app bundle after signing and verification
  -h, --help         Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug)
      CONFIG="debug"
      shift
      ;;
    --release)
      CONFIG="release"
      shift
      ;;
    --output)
      if [[ $# -lt 2 || -z "${2}" ]]; then
        echo "ERROR: --output requires a directory path." >&2
        exit 1
      fi
      OUTPUT_DIR="$2"
      shift 2
      ;;
    --open)
      OPEN_APP=1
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

# Resolve OUTPUT_DIR relative to REPO_ROOT if not absolute.
if [[ "$OUTPUT_DIR" != /* ]]; then
  OUTPUT_DIR="${REPO_ROOT}/${OUTPUT_DIR}"
fi

APP_BUNDLE="${OUTPUT_DIR}/${APP_NAME}"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

PPD_SRC="${REPO_ROOT}/Resources/SwiftEpson-L120.ppd"
INSTALL_SRC="${REPO_ROOT}/scripts/install.sh"
UNINSTALL_SRC="${REPO_ROOT}/scripts/uninstall.sh"

for required in "$PPD_SRC" "$INSTALL_SRC" "$UNINSTALL_SRC"; do
  if [[ ! -f "$required" ]]; then
    echo "ERROR: Required resource not found: $required" >&2
    exit 1
  fi
done

echo "==> Building SwiftEpsonUtility and driver binaries (${CONFIG})..."
swift build --package-path "$REPO_ROOT" -c "$CONFIG"

BIN_DIR="$(swift build --package-path "$REPO_ROOT" -c "$CONFIG" --show-bin-path)"
BINARY_SRC="${BIN_DIR}/${EXECUTABLE_NAME}"
if [[ ! -x "$BINARY_SRC" ]]; then
  echo "ERROR: Built executable not found: $BINARY_SRC" >&2
  exit 1
fi
for driver_bin in rastertoescp-swift commandtoescp-swift swiftepson-cli swiftepson-usb; do
  if [[ ! -x "${BIN_DIR}/${driver_bin}" ]]; then
    echo "ERROR: Built driver executable not found: ${BIN_DIR}/${driver_bin}" >&2
    exit 1
  fi
done

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/swiftepson-icon.XXXXXX")"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

ICONSET_DIR="${WORK_DIR}/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

echo "==> Generating procedural AppIcon.icns..."
cat > "${WORK_DIR}/make_icon.swift" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make_icon <iconset-dir>\n", stderr)
    exit(1)
}
let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func drawIcon(pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS rounded-square tile bounds (~82.4% of canvas for standard icon padding)
    let inset = size * 0.088
    let tileRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = tileRect.width * 0.2237
    let tilePath = CGPath(
        roundedRect: tileRect,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // Subtle soft drop shadow beneath tile
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.036,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.26)
    )
    ctx.addPath(tilePath)
    ctx.setFillColor(CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to tile shape for crisp interior artwork
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // Clean vertical cool-slate gradient background
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.11, green: 0.14, blue: 0.19, alpha: 1.0),
        CGColor(red: 0.18, green: 0.22, blue: 0.29, alpha: 1.0),
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: tileRect.midX, y: tileRect.minY),
            end: CGPoint(x: tileRect.midX, y: tileRect.maxY),
            options: []
        )
    }

    // Subtle registration crosshair lines
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
    ctx.setLineWidth(max(1.0, size * 0.004))
    ctx.move(to: CGPoint(x: tileRect.midX, y: tileRect.minY + tileRect.height * 0.12))
    ctx.addLine(to: CGPoint(x: tileRect.midX, y: tileRect.maxY - tileRect.height * 0.12))
    ctx.move(to: CGPoint(x: tileRect.minX + tileRect.width * 0.12, y: tileRect.midY))
    ctx.addLine(to: CGPoint(x: tileRect.maxX - tileRect.width * 0.12, y: tileRect.midY))
    ctx.strokePath()

    // Subtle outer registration ring
    let ringRadius = tileRect.width * 0.34
    let ringRect = CGRect(
        x: tileRect.midX - ringRadius,
        y: tileRect.midY - ringRadius,
        width: ringRadius * 2,
        height: ringRadius * 2
    )
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
    ctx.setLineWidth(max(1.0, size * 0.006))
    ctx.strokeEllipse(in: ringRect)

    // Minimal geometric printhead silhouette (upper carriage + nozzle bar)
    let headWidth = tileRect.width * 0.56
    let headHeight = tileRect.height * 0.25
    let headRect = CGRect(
        x: tileRect.midX - headWidth / 2,
        y: tileRect.midY + tileRect.height * 0.04,
        width: headWidth,
        height: headHeight
    )
    let headPath = CGPath(
        roundedRect: headRect,
        cornerWidth: size * 0.032,
        cornerHeight: size * 0.032,
        transform: nil
    )
    ctx.addPath(headPath)
    ctx.setFillColor(CGColor(red: 0.94, green: 0.96, blue: 0.99, alpha: 0.96))
    ctx.fillPath()

    // Inner dark rail slot inside carriage
    let slotRect = CGRect(
        x: headRect.minX + headRect.width * 0.12,
        y: headRect.midY - headRect.height * 0.10,
        width: headRect.width * 0.76,
        height: headRect.height * 0.20
    )
    let slotPath = CGPath(
        roundedRect: slotRect,
        cornerWidth: slotRect.height / 2,
        cornerHeight: slotRect.height / 2,
        transform: nil
    )
    ctx.addPath(slotPath)
    ctx.setFillColor(CGColor(red: 0.16, green: 0.20, blue: 0.27, alpha: 1.0))
    ctx.fillPath()

    // Nozzle plate bar directly under printhead
    let plateWidth = headWidth * 0.78
    let plateHeight = tileRect.height * 0.055
    let plateRect = CGRect(
        x: tileRect.midX - plateWidth / 2,
        y: headRect.minY - plateHeight - tileRect.height * 0.015,
        width: plateWidth,
        height: plateHeight
    )
    let platePath = CGPath(
        roundedRect: plateRect,
        cornerWidth: plateHeight * 0.4,
        cornerHeight: plateHeight * 0.4,
        transform: nil
    )
    ctx.addPath(platePath)
    ctx.setFillColor(CGColor(red: 0.76, green: 0.81, blue: 0.88, alpha: 0.9))
    ctx.fillPath()

    // Four crisp CMYK registration droplets / dots aligned beneath nozzle plate
    let cmykColors: [CGColor] = [
        CGColor(red: 0.00, green: 0.68, blue: 0.94, alpha: 1.0), // Cyan
        CGColor(red: 0.92, green: 0.09, blue: 0.52, alpha: 1.0), // Magenta
        CGColor(red: 0.99, green: 0.83, blue: 0.08, alpha: 1.0), // Yellow
        CGColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0), // Key (Black)
    ]
    let dotDiameter = tileRect.width * 0.125
    let spacing = tileRect.width * 0.045
    let totalDotsWidth = CGFloat(cmykColors.count) * dotDiameter + CGFloat(cmykColors.count - 1) * spacing
    let startX = tileRect.midX - totalDotsWidth / 2
    let dotY = plateRect.minY - tileRect.height * 0.085 - dotDiameter

    // Paper strip backdrop behind CMYK dots for clean contrast (especially for K)
    let stripPadX = tileRect.width * 0.045
    let stripPadY = tileRect.height * 0.032
    let stripRect = CGRect(
        x: startX - stripPadX,
        y: dotY - stripPadY,
        width: totalDotsWidth + stripPadX * 2,
        height: dotDiameter + stripPadY * 2
    )
    let stripPath = CGPath(
        roundedRect: stripRect,
        cornerWidth: stripRect.height * 0.36,
        cornerHeight: stripRect.height * 0.36,
        transform: nil
    )
    ctx.addPath(stripPath)
    ctx.setFillColor(CGColor(red: 0.97, green: 0.98, blue: 0.99, alpha: 0.95))
    ctx.fillPath()

    for (index, color) in cmykColors.enumerated() {
        let x = startX + CGFloat(index) * (dotDiameter + spacing)
        let dotRect = CGRect(x: x, y: dotY, width: dotDiameter, height: dotDiameter)
        ctx.setFillColor(color)
        ctx.fillEllipse(in: dotRect)

        // Subtle inner highlight ring for definition
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.10))
        ctx.setLineWidth(max(0.75, size * 0.0025))
        ctx.strokeEllipse(in: dotRect.insetBy(dx: 0.5, dy: 0.5))
    }

    // Fine vertical nozzle guide ticks connecting plate to dots
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
    ctx.setLineWidth(max(1.0, size * 0.005))
    for index in 0..<cmykColors.count {
        let centerX = startX + CGFloat(index) * (dotDiameter + spacing) + dotDiameter / 2
        ctx.move(to: CGPoint(x: centerX, y: plateRect.minY - tileRect.height * 0.015))
        ctx.addLine(to: CGPoint(x: centerX, y: stripRect.maxY + tileRect.height * 0.012))
    }
    ctx.strokePath()

    ctx.restoreGState()

    // Crisp inner hairline border around the tile
    ctx.addPath(tilePath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1.0, size * 0.0045))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, pixels) in specs {
    guard let data = drawIcon(pixelSize: pixels) else {
        fputs("ERROR: Failed to render \(name)\n", stderr)
        exit(1)
    }
    try data.write(to: outDir.appendingPathComponent(name))
}
SWIFT

swift "${WORK_DIR}/make_icon.swift" "$ICONSET_DIR"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BINARY_SRC" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod 0755 "${MACOS_DIR}/${EXECUTABLE_NAME}"

iconutil -c icns "$ICONSET_DIR" -o "${RESOURCES_DIR}/AppIcon.icns"

cp "$PPD_SRC" "${RESOURCES_DIR}/SwiftEpson-L120.ppd"
chmod 0644 "${RESOURCES_DIR}/SwiftEpson-L120.ppd"

cp "$INSTALL_SRC" "${RESOURCES_DIR}/install.sh"
cp "$UNINSTALL_SRC" "${RESOURCES_DIR}/uninstall.sh"
chmod 0755 "${RESOURCES_DIR}/install.sh" "${RESOURCES_DIR}/uninstall.sh"

DRIVER_RES_DIR="${RESOURCES_DIR}/Driver"
mkdir -p "$DRIVER_RES_DIR"
for driver_bin in rastertoescp-swift commandtoescp-swift swiftepson-cli swiftepson-usb; do
  cp "${BIN_DIR}/${driver_bin}" "${DRIVER_RES_DIR}/${driver_bin}"
  chmod 0755 "${DRIVER_RES_DIR}/${driver_bin}"
done

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>SwiftEpson Utility</string>
  <key>CFBundleExecutable</key>
  <string>SwiftEpsonUtility</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.swiftepson.utility</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>SwiftEpson Utility</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.2.0</string>
  <key>CFBundleVersion</key>
  <string>4</string>
  <key>LSMinimumSystemVersion</key>
  <string>15.0</string>
  <key>LSUIElement</key>
  <false/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc codesigning ${APP_BUNDLE}..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Verifying signature..."
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Done: ${APP_BUNDLE}"

if [[ "$OPEN_APP" -eq 1 ]]; then
  echo "==> Launching ${APP_BUNDLE}..."
  open "$APP_BUNDLE"
fi
