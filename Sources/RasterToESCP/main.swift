import CCups
import Darwin
import Foundation
import SwiftESCP2Core

private func logStderr(_ message: String) {
    let line = message.hasSuffix("\n") ? message : message + "\n"
    line.withCString { ptr in
        var remaining = strlen(ptr)
        var offset = 0
        while remaining > 0 {
            let written = Darwin.write(STDERR_FILENO, ptr + offset, remaining)
            if written < 0 {
                if errno == EINTR { continue }
                break
            }
            offset += written
            remaining -= written
        }
    }
}

private func writeAllStdout(_ bytes: [UInt8]) -> Bool {
    guard !bytes.isEmpty else { return true }
    return bytes.withUnsafeBytes { rawBuffer in
        guard let baseAddress = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
            return true
        }
        var offset = 0
        var remaining = rawBuffer.count
        while remaining > 0 {
            let written = Darwin.write(STDOUT_FILENO, baseAddress + offset, remaining)
            if written < 0 {
                if errno == EINTR { continue }
                logStderr("ERROR: Failed writing to stdout: \(String(cString: strerror(errno)))")
                return false
            }
            offset += written
            remaining -= written
        }
        return true
    }
}

private func parseOptionsDictionary(_ rawOptions: String) -> [String: String] {
    var result: [String: String] = [:]
    var cupsOptions: UnsafeMutablePointer<cups_option_t>?
    let count = rawOptions.withCString { cStr in
        cupsParseOptions(cStr, 0, &cupsOptions)
    }
    guard count > 0, let optionsPtr = cupsOptions else {
        return result
    }
    defer {
        cupsFreeOptions(count, optionsPtr)
    }
    for i in 0..<Int(count) {
        let opt = optionsPtr[i]
        if let namePtr = opt.name, let valPtr = opt.value {
            let name = String(cString: namePtr)
            let value = String(cString: valPtr)
            result[name] = value
        }
    }
    return result
}

private func parseResolution(_ value: String?) -> (x: Int, y: Int)? {
    guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return nil
    }
    let lowered = raw.lowercased()
        .replacingOccurrences(of: "dpi", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = lowered.split(separator: "x")
    if parts.count == 2, let x = Int(parts[0]), let y = Int(parts[1]), x > 0, y > 0 {
        return (x, y)
    }
    if parts.count == 1, let d = Int(parts[0]), d > 0 {
        return (d, d)
    }
    return nil
}

private func parseColorMode(_ value: String?) -> ColorMode {
    guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
        return .rgb
    }
    switch raw {
    case "gray", "grey", "grayscale", "greyscale", "black", "k", "monochrome", "mono":
        return .gray
    case "rgb", "color", "colour", "cmyk":
        return .rgb
    default:
        return .rgb
    }
}

private func parseMediaType(_ value: String?) -> MediaType {
    guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
        return .plain
    }
    switch raw {
    case "matte", "mattepaper", "photo-matte":
        return .matte
    case "glossy", "glossypaper", "photo-glossy", "photographic":
        return .glossy
    default:
        return .plain
    }
}

private func parsePrintQuality(_ value: String?) -> PrintQuality {
    guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
        return .normal
    }
    switch raw {
    case "draft", "3", "economy", "fast":
        return .draft
    case "high", "5", "best", "fine", "photo":
        return .high
    default:
        return .normal
    }
}

private func parseBidirectional(_ value: String?) -> Bool {
    guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
        return true
    }
    switch raw {
    case "off", "false", "no", "0", "unidirectional":
        return false
    default:
        return true
    }
}

private func parsePageSize(_ value: String?) -> (width: Double, height: Double)? {
    guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return nil
    }
    if let spec = PaperSizeSpec.named(raw) {
        return (spec.widthPoints, spec.heightPoints)
    }
    let lowered = raw.lowercased()
    if lowered.hasPrefix("custom.") {
        let spec = String(lowered.dropFirst("custom.".count))
        return parseCustomDimension(spec)
    }
    return nil
}

private func parseCustomDimension(_ spec: String) -> (width: Double, height: Double)? {
    let unitScale: Double
    let numericPart: String
    if spec.hasSuffix("mm") {
        unitScale = 72.0 / 25.4
        numericPart = String(spec.dropLast(2))
    } else if spec.hasSuffix("cm") {
        unitScale = 72.0 / 2.54
        numericPart = String(spec.dropLast(2))
    } else if spec.hasSuffix("in") {
        unitScale = 72.0
        numericPart = String(spec.dropLast(2))
    } else if spec.hasSuffix("pt") {
        unitScale = 1.0
        numericPart = String(spec.dropLast(2))
    } else {
        unitScale = 1.0
        numericPart = spec
    }
    let parts = numericPart.split(separator: "x")
    guard parts.count == 2,
          let w = Double(parts[0]),
          let h = Double(parts[1]),
          w > 0, h > 0 else {
        return nil
    }
    return (w * unitScale, h * unitScale)
}

private func mapColorSpace(_ cupsSpace: cups_cspace_t) -> (space: InputColorSpace, channels: Int)? {
    switch cupsSpace {
    case CUPS_CSPACE_RGB:
        return (.rgb, 3)
    case CUPS_CSPACE_SRGB:
        return (.srgb, 3)
    case CUPS_CSPACE_W, CUPS_CSPACE_SW:
        return (.grayscaleWhite, 1)
    case CUPS_CSPACE_K:
        return (.grayscaleBlack, 1)
    case CUPS_CSPACE_CMYK:
        return (.cmyk, 4)
    default:
        return nil
    }
}

private func colorSpaceName(_ cupsSpace: cups_cspace_t) -> String {
    switch cupsSpace {
    case CUPS_CSPACE_RGB: return "RGB"
    case CUPS_CSPACE_SRGB: return "sRGB"
    case CUPS_CSPACE_W: return "W (Gray)"
    case CUPS_CSPACE_SW: return "SW (sGray)"
    case CUPS_CSPACE_K: return "K (DeviceK)"
    case CUPS_CSPACE_CMYK: return "CMYK"
    default: return "Unknown(\(cupsSpace.rawValue))"
    }
}

private func runFilter() -> Int32 {
    let args = CommandLine.arguments
    if args.count < 6 || args.count > 7 {
        logStderr("Usage: \(args[0]) job-id user title copies options [filename]")
        return 1
    }

    let copies = max(1, Int(args[4]) ?? 1)
    let options = parseOptionsDictionary(args[5])

    let optionResolution = parseResolution(options["Resolution"])
    let optionColorMode = parseColorMode(options["ColorModel"])
    let optionMediaType = parseMediaType(options["MediaType"])
    let optionQuality = parsePrintQuality(options["PrintQuality"])
    let optionBidirectional = parseBidirectional(options["Bidirectional"])
    let optionPageSize = parsePageSize(options["PageSize"])

    var inputFD: Int32 = STDIN_FILENO
    var shouldCloseFD = false
    if args.count == 7 {
        let filename = args[6]
        let fd = filename.withCString { Darwin.open($0, O_RDONLY) }
        if fd < 0 {
            logStderr("ERROR: Unable to open raster file '\(filename)': \(String(cString: strerror(errno)))")
            return 1
        }
        inputFD = fd
        shouldCloseFD = true
    }
    defer {
        if shouldCloseFD {
            Darwin.close(inputFD)
        }
    }

    guard let raster = cupsRasterOpen(inputFD, CUPS_RASTER_READ) else {
        logStderr("ERROR: Unable to open CUPS raster stream.")
        return 1
    }
    defer {
        cupsRasterClose(raster)
    }

    var header = cups_page_header2_t()
    var pageNumber = 0
    let profile = PrinterProfile.epsonL120

    while cupsRasterReadHeader2(raster, &header) != 0 {
        pageNumber += 1

        let width = Int(header.cupsWidth)
        let height = Int(header.cupsHeight)
        let bytesPerLine = Int(header.cupsBytesPerLine)
        let bitsPerColor = Int(header.cupsBitsPerColor)

        guard width > 0, height > 0, bytesPerLine > 0 else {
            logStderr("ERROR: Invalid raster dimensions on page \(pageNumber): \(width)x\(height), bpl=\(bytesPerLine)")
            return 1
        }

        guard bitsPerColor == 8 else {
            logStderr("ERROR: Unsupported cupsBitsPerColor=\(bitsPerColor) on page \(pageNumber) (expected 8).")
            return 1
        }

        guard let mapped = mapColorSpace(header.cupsColorSpace) else {
            logStderr("ERROR: Unsupported CUPS color space \(colorSpaceName(header.cupsColorSpace)) on page \(pageNumber).")
            return 1
        }

        let expectedLineBytes = width * mapped.channels
        guard bytesPerLine >= expectedLineBytes else {
            logStderr("ERROR: cupsBytesPerLine (\(bytesPerLine)) is smaller than width*channels (\(expectedLineBytes)) on page \(pageNumber).")
            return 1
        }

        let dpiX: Int
        let dpiY: Int
        if header.HWResolution.0 > 0 && header.HWResolution.1 > 0 {
            dpiX = Int(header.HWResolution.0)
            dpiY = Int(header.HWResolution.1)
        } else if let res = optionResolution {
            dpiX = res.x
            dpiY = res.y
        } else {
            dpiX = 360
            dpiY = 360
        }

        let paperWidthPoints: Double
        let paperHeightPoints: Double
        if header.cupsPageSize.0 > 0 && header.cupsPageSize.1 > 0 {
            paperWidthPoints = Double(header.cupsPageSize.0)
            paperHeightPoints = Double(header.cupsPageSize.1)
        } else if header.PageSize.0 > 0 && header.PageSize.1 > 0 {
            paperWidthPoints = Double(header.PageSize.0)
            paperHeightPoints = Double(header.PageSize.1)
        } else if let ps = optionPageSize {
            paperWidthPoints = ps.width
            paperHeightPoints = ps.height
        } else {
            paperWidthPoints = 595.28
            paperHeightPoints = 841.89
        }

        let effectiveColorMode: ColorMode
        if mapped.space == .grayscaleWhite || mapped.space == .grayscaleBlack {
            effectiveColorMode = .gray
        } else {
            effectiveColorMode = optionColorMode
        }

        var pixels = [UInt8]()
        pixels.reserveCapacity(expectedLineBytes * height)
        var lineBuffer = [UInt8](repeating: 0, count: bytesPerLine)

        for row in 0..<height {
            let bytesRead = lineBuffer.withUnsafeMutableBytes { buf -> UInt32 in
                guard let ptr = buf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return 0
                }
                return cupsRasterReadPixels(raster, ptr, UInt32(bytesPerLine))
            }
            if Int(bytesRead) != bytesPerLine {
                logStderr("ERROR: Unexpected EOF reading raster row \(row)/\(height) on page \(pageNumber) (got \(bytesRead)/\(bytesPerLine) bytes).")
                return 1
            }
            pixels.append(contentsOf: lineBuffer[0..<expectedLineBytes])
        }

        let jobOptions = PrintJobOptions(
            profile: profile,
            dpiX: dpiX,
            dpiY: dpiY,
            colorMode: effectiveColorMode,
            mediaType: optionMediaType,
            quality: optionQuality,
            bidirectional: optionBidirectional,
            paperWidthPoints: paperWidthPoints,
            paperHeightPoints: paperHeightPoints,
            copies: copies,
            includeRemoteJobFraming: false
        )

        let rasterPage = RasterPage(
            width: width,
            height: height,
            dpiX: dpiX,
            dpiY: dpiY,
            colorSpace: mapped.space,
            bitsPerColor: bitsPerColor,
            pixels: pixels
        )

        logStderr("DEBUG: Page \(pageNumber): \(width)x\(height) @ \(dpiX)x\(dpiY)dpi, cspace=\(colorSpaceName(header.cupsColorSpace)), mode=\(effectiveColorMode.rawValue), media=\(optionMediaType.rawValue), quality=\(optionQuality.rawValue), bidir=\(optionBidirectional)")

        let encoder = ESCP2Encoder(options: jobOptions)
        let escp2Bytes = encoder.encode(page: rasterPage)

        logStderr("DEBUG: Page \(pageNumber): encoded \(escp2Bytes.count) bytes of ESC/P2 data.")

        if !writeAllStdout(escp2Bytes) {
            return 1
        }

        logStderr("PAGE: \(pageNumber) \(copies)")
    }

    if pageNumber == 0 {
        logStderr("DEBUG: No raster pages found in input stream.")
    } else {
        logStderr("DEBUG: Completed \(pageNumber) page(s) successfully.")
    }

    return 0
}

exit(runFilter())
