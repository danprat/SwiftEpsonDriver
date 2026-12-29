# SwiftEpsonDriver

Native Swift CUPS driver and macOS utility app for the **Epson L120 Series** inkjet printer on macOS 15 (arm64).
Designed to install **side-by-side** as `EPSON_L120_Swift` without modifying or removing the official `EPSON_L120_Series` queue.

## Architecture

```
                         SwiftEpson Utility.app (SwiftUI)
                                (Sources/SwiftEpsonUtility)
                                           │
                                           ▼
macOS Print Dialog / lp              SwiftEpsonUSB
        │              (IOKit discovery · libcups queue control
        │               BDC ST2 status parser · installer bridge)
        ▼  cups-raster | cups-command      │
┌──────────────────────────────────┬───────┴──────────────────────────┐
│      rastertoescp-swift          │      commandtoescp-swift         │
│  (Sources/RasterToESCP)          │  (Sources/CommandToESCP)         │
└───────────────┬──────────────────┴───────────────┬──────────────────┘
                └────────────────┬─────────────────┘
                                 ▼
                      SwiftESCP2Core (pure Swift 6)
        PrinterProfile · EJLProtocol · ESCP2Commands · ESCP2RemoteMode
        PackBitsRLE · ColorDithering · SoftWeave · ESCP2Encoder · ESCP2Inspector
                                 │
                                 ▼  ESC/P2 + IEEE 1284.4 (D4/EJL)
            swiftepson-usb (Native IOKit CUPS USB Backend)
             (bypasses Apple/Epson EPSONUSBPrintClass.plugin)
                                 │
                                 ▼
                     Epson L120 Series (USB)
```

### Modules & Targets

- **`Sources/CCups`**: C module map bridging `cups/cups.h`, `cups/raster.h`, and `cups/ppd.h` (`libcups`, `libcupsimage`).
- **`Sources/CUSBProbe`**: IOKit USB `GET_DEVICE_ID`/`GET_PORT_STATUS` probe and `IOUSBInterface` bulk OUT/IN transport.
- **`Sources/SwiftESCP2Core`**: Pure Swift 6 (`Sendable`) ESC/P2 protocol encoder, dithering/color pipeline, PackBits RLE codec, Remote Mode maintenance commands, and byte-level inspector/validator.
- **`Sources/SwiftEpsonUSB`**: Native IOKit USB printer discovery, libcups queue/job management, Epson `BDC ST2` status packet parser, maintenance payload helpers, test-page renderer, and privileged install/uninstall bridge.
- **`Sources/SwiftEpsonUSBBackend`**: Native CUPS USB backend (`swiftepson-usb`) for zero-dependency USB discovery and streaming.
- **`Sources/SwiftEpsonUtility`**: Native SwiftUI macOS utility app (`SwiftEpson Utility.app`).
- **`Sources/RasterToESCP`**: CUPS raster filter (`rastertoescp-swift`).
- **`Sources/CommandToESCP`**: CUPS command filter (`commandtoescp-swift`) for `Clean` and `PrintSelfTestPage`.
- **`Sources/SwiftEpsonCLI`**: Diagnostic CLI (`swiftepson-cli`) for generating test `.prn` streams, inspecting ESC/P2 bytes, maintenance commands, and queue/USB status.
- **`Resources/SwiftEpson-L120.ppd`**: CUPS 2.3 / PPD 4.3 definition (A4, F4/Folio `215x330mm`, A5, 4x6/4R, Letter, Legal, CustomPageSize, 360/720 dpi, RGB/Gray, Plain/Matte/Glossy, Draft/Normal/High, Bidirectional On/Off).

## SwiftEpson Utility.app (v1.2.0)

`SwiftEpson Utility.app` provides a native macOS interface on top of `SwiftESCP2Core` and `SwiftEpsonUSB`:

- **Printer & Queue**: Live IOKit USB detection, idle-only USB hardware probe (`GET_DEVICE_ID` / `GET_PORT_STATUS`), Pause/Resume queue recovery, Clear All Jobs, and CUPS `error_log` viewer.
- **Quick Print (Drag & Drop)**: Drop any PDF or image (PNG, JPEG, TIFF, HEIC) with preview thumbnail, F4/Folio/A5/4R/A4/Letter/Legal presets, one-click presets (*Ink Saver Draft*, *Sharp Text*, *Standard Color*, *Photo Glossy*), page range, copies, and brightness/contrast/ink-density sliders.
- **Guided Nozzle Fix & Maintenance**: 3-step targeted nozzle cleaning assistant with automatic 2-minute settle timer, Anti-Clog Reminder (tracks last print activity and CUPS completed jobs) with 1-click low-ink 4-color strip, Nozzle Check, Head Cleaning (All / Black / Color), Print Head Alignment, and `.prn` dry-run export.
- **ESC/P2 Inspector**: Open any `.prn` file or inspect the last generated payload with PASS/FAIL validation, CMYK dot/compression stats, and command search.
- **Driver & Setup**: Checks installed filters, PPD, and CUPS queues, and can invoke the bundled `install.sh` / `uninstall.sh` scripts.

> **Hardware honesty note:**
> - The **Epson L120** is a manual ink-tank printer without electronic ink-level sensors. This app intentionally does **not** display fabricated ink percentages or simulated tank gauges.
> - **Power Ink Flushing** is intentionally omitted because deep flushes consume large amounts of ink and rapidly fill the waste-ink pad; standard head cleaning is provided instead.

## Build & Test

Requires macOS 15+ and Swift 6 (Command Line Tools).

```bash
swift build -c release
swift test
cupstestppd Resources/SwiftEpson-L120.ppd
```

## Bundle & Launch `SwiftEpson Utility.app`

Assemble the self-contained `.app` bundle (with procedurally generated `AppIcon.icns`, `SwiftEpson-L120.ppd`, and `install.sh`/`uninstall.sh` inside `Contents/Resources/`), ad-hoc codesign it, and verify the signature:

```bash
# Release build (default) -> build/SwiftEpson Utility.app
./scripts/bundle-app.sh

# Debug build
./scripts/bundle-app.sh --debug

# Build and launch immediately
./scripts/bundle-app.sh --open

# Custom output directory
./scripts/bundle-app.sh --output /tmp/swiftepson-out
```

Launch a previously built bundle:

```bash
open "build/SwiftEpson Utility.app"
```

## Dry-Run `.prn` Inspection (No Printer Needed)

Render a synthetic test page and inspect its ESC/P2 structure before installing:

```bash
.build/release/swiftepson-cli profiles

.build/release/swiftepson-cli render-test \
  --output /tmp/l120-360-rgb.prn \
  --dpi 360 --color rgb --quality normal --media plain --paper a4

.build/release/swiftepson-cli inspect /tmp/l120-360-rgb.prn --verbose

# Pure-K grayscale invariant check (should emit 0 C/M/Y dots)
.build/release/swiftepson-cli render-test \
  --output /tmp/l120-360-gray.prn \
  --dpi 360 --color gray --quality normal --media plain --paper a4
.build/release/swiftepson-cli inspect /tmp/l120-360-gray.prn

# Maintenance stream check
.build/release/swiftepson-cli maintenance nozzle-check --output /tmp/nozzle-check.prn
.build/release/swiftepson-cli inspect /tmp/nozzle-check.prn
```

## Install (Side-by-Side)

### Option A: Native macOS Installer (`.pkg`)

Build a double-clickable `.pkg` archive containing the CUPS driver, CLI, PPD (registered for `Cmd+P` and System Settings), and `/Applications/SwiftEpson Utility.app`:

```bash
./scripts/build-pkg.sh --version 1.2.0
open "build/SwiftEpson-L120-1.2.0.pkg"
```

The installer prompts once for Touch ID or password, installs all files (including `/usr/libexec/cups/backend/swiftepson-usb`) with `root:wheel` ownership, registers `EPSON_L120_Swift` automatically if the L120 is connected over USB, and leaves `EPSON_L120_Series` untouched.

### Option B: CLI Script

Preview every action without `sudo`:

```bash
./scripts/install.sh --dry-run
./scripts/install.sh --with-app --dry-run
```

Install filters, CLI, `swiftepson-usb` backend, PPD, `EPSON_L120_Swift`, and `SwiftEpson Utility.app` into `/Applications/`:

```bash
# Bundle first, then install driver + app together
./scripts/bundle-app.sh
sudo ./scripts/install.sh --with-app

# Or specify the USB URI explicitly:
# sudo ./scripts/install.sh --with-app --uri 'swiftepson-usb://EPSON/L120%20Series?serial=...'
```

`install.sh` builds as `$SUDO_USER` (keeping `.build` user-owned), ad-hoc codesigns all driver/filter/backend binaries, installs filters/CLI/PPD and `/usr/libexec/cups/backend/swiftepson-usb` with `root:wheel` permissions, symlinks `/usr/local/bin/swiftepson-cli` (when `/usr/local/bin` exists), copies `build/SwiftEpson Utility.app` to `/Applications/SwiftEpson Utility.app` (when `--with-app` is passed or the bundle already exists), and leaves `EPSON_L120_Series` completely untouched.

## Physical A/B Print Test Guide

1. Confirm both queues exist and point to the same USB device:
   ```bash
   lpstat -v
   swiftepson-cli status --queue EPSON_L120_Swift
   ```
2. Run a nozzle check on the Swift queue:
   ```bash
   swiftepson-cli maintenance nozzle-check --queue EPSON_L120_Swift
   ```
3. Print the same test document (plain A4, 360 dpi, Normal) to both queues and compare margins, color balance, text sharpness, and feed accuracy:
   ```bash
   lp -d EPSON_L120_Series -o PageSize=A4 -o media=A4 sample.pdf
   lp -d EPSON_L120_Swift  -o PageSize=A4 -o Resolution=360x360dpi -o ColorModel=RGB -o PrintQuality=Normal sample.pdf
   ```
4. Repeat with `-o Resolution=720x720dpi` and `-o ColorModel=Gray` to verify high-res weaving and pure-black output.
5. Check CUPS logs if anything looks off:
   ```bash
   tail -n 100 /var/log/cups/error_log
   ```

## Uninstall

Preview removal without `sudo`:

```bash
./scripts/uninstall.sh --dry-run
```

Remove `EPSON_L120_Swift`, `/Library/Printers/SwiftEpson/`, `/usr/local/bin/swiftepson-cli`, and `/Applications/SwiftEpson Utility.app` (preserving `EPSON_L120_Series`):

```bash
sudo ./scripts/uninstall.sh
```

To run `SwiftEpsonDriver` standalone without Epson's official driver, an optional cleanup helper is provided at `scripts/remove-epson-official.sh` (preview or run with `sudo ./scripts/remove-epson-official.sh`).
