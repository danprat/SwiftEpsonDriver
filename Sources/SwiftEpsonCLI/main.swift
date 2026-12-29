import CCups
import Darwin
import Foundation
import SwiftESCP2Core

private func printError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func printUsage() {
    let text = """
    swiftepson-cli — Native Swift ESC/P2 driver toolkit for Epson L120

    Usage:
      swiftepson-cli profiles
      swiftepson-cli render-test --output <path.prn> [--dpi 360|720] [--color rgb|gray] [--quality draft|normal|high] [--media plain|matte|glossy] [--paper a4|letter|legal]
      swiftepson-cli maintenance <nozzle-check|clean|alignment|status-cmd> [--output <path.prn>] [--queue <name>]
      swiftepson-cli inspect <path.prn> [--verbose]
      swiftepson-cli status [--queue EPSON_L120_Swift]
    """
    print(text)
}

private func parseFlagValue(_ args: [String], flag: String) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else {
        return nil
    }
    return args[idx + 1]
}

private func runProfiles() -> Int32 {
    let profiles = PrinterProfileRegistry.all
    if profiles.isEmpty {
        print("No printer profiles registered.")
        return 0
    }
    print("Supported Printer Profiles (\(profiles.count)):")
    for profile in profiles {
        let resList = profile.supportedResolutions
            .map { "\($0.x)x\($0.y)dpi" }
            .joined(separator: ", ")
        print("  - \(profile.id): \(profile.displayName)")
        print("      Manufacturer : \(profile.manufacturer)")
        print("      Model        : \(profile.modelName)")
        print("      IEEE 1284    : \(profile.ieee1284Commands)")
        print("      Base DPI     : \(profile.baseResolution)")
        print("      Resolutions  : \(resList)")
        print("      Bits/Pixel   : \(profile.bitsPerPixel)")
        print("      Margins (pt) : \(profile.marginPoints)")
        print("      Max Media    : \(profile.maxMediaWidthPoints)x\(profile.maxMediaHeightPoints) pt")
        print("      Head Geom    : \(profile.headGeometry)")
        print("      Capabilities : microweave=\(profile.supportsMicroweave), remoteMode=\(profile.supportsRemoteMode), bidirectional=\(profile.supportsBidirectional)")
    }
    return 0
}

private func generateTestPage(width: Int, height: Int, colorMode: ColorMode) -> RasterPage {
    if colorMode == .gray {
        var pixels = [UInt8](repeating: 255, count: width * height)
        for y in 0..<height {
            let section = (y * 3) / max(1, height)
            for x in 0..<width {
                let value: UInt8
                switch section {
                case 0:
                    // Grayscale stepped bars
                    let step = (x * 8) / max(1, width)
                    value = UInt8(max(0, min(255, 255 - step * 36)))
                case 1:
                    // Smooth horizontal gradient
                    let t = Double(x) / Double(max(1, width - 1))
                    value = UInt8(max(0, min(255, Int((1.0 - t) * 255.0))))
                default:
                    // Alignment grid
                    let isGrid = (x % 36 == 0) || (y % 36 == 0)
                    let isBorder = x < 4 || x >= width - 4 || y < 4 || y >= height - 4
                    value = (isGrid || isBorder) ? 0 : 255
                }
                pixels[y * width + x] = value
            }
        }
        return RasterPage(
            width: width,
            height: height,
            dpiX: 360,
            dpiY: 360,
            colorSpace: .grayscaleWhite,
            bitsPerColor: 8,
            pixels: pixels
        )
    }

    // RGB synthetic test page: color bars (R, G, B, C, M, Y, K) + grayscale gradient + alignment grid
    let barColors: [(UInt8, UInt8, UInt8)] = [
        (0, 255, 255),   // Cyan
        (255, 0, 255),   // Magenta
        (255, 255, 0),   // Yellow
        (0, 0, 0),       // Black
        (255, 0, 0),     // Red
        (0, 255, 0),     // Green
        (0, 0, 255)      // Blue
    ]

    var pixels = [UInt8](repeating: 255, count: width * height * 3)
    for y in 0..<height {
        let section = (y * 3) / max(1, height)
        for x in 0..<width {
            let r: UInt8
            let g: UInt8
            let b: UInt8
            switch section {
            case 0:
                let barIndex = min(barColors.count - 1, (x * barColors.count) / max(1, width))
                let color = barColors[barIndex]
                r = color.0
                g = color.1
                b = color.2
            case 1:
                let t = Double(x) / Double(max(1, width - 1))
                let gray = UInt8(max(0, min(255, Int((1.0 - t) * 255.0))))
                r = gray
                g = gray
                b = gray
            default:
                let isGrid = (x % 36 == 0) || (y % 36 == 0)
                let isBorder = x < 4 || x >= width - 4 || y < 4 || y >= height - 4
                if isGrid || isBorder {
                    r = 0
                    g = 0
                    b = 0
                } else {
                    r = 255
                    g = 255
                    b = 255
                }
            }
            let offset = (y * width + x) * 3
            pixels[offset] = r
            pixels[offset + 1] = g
            pixels[offset + 2] = b
        }
    }

    return RasterPage(
        width: width,
        height: height,
        dpiX: 360,
        dpiY: 360,
        colorSpace: .rgb,
        bitsPerColor: 8,
        pixels: pixels
    )
}

private func runRenderTest(_ args: [String]) -> Int32 {
    guard let outputPath = parseFlagValue(args, flag: "--output") else {
        printError("Error: --output <path.prn> is required.")
        return 1
    }

    let dpiStr = parseFlagValue(args, flag: "--dpi") ?? "360"
    let dpi: Int
    switch dpiStr {
    case "360": dpi = 360
    case "720": dpi = 720
    default:
        printError("Error: Invalid --dpi value '\(dpiStr)' (expected 360 or 720).")
        return 1
    }

    let colorStr = (parseFlagValue(args, flag: "--color") ?? "rgb").lowercased()
    guard let colorMode = ColorMode(rawValue: colorStr) else {
        printError("Error: Invalid --color value '\(colorStr)' (expected rgb or gray).")
        return 1
    }

    let qualityStr = (parseFlagValue(args, flag: "--quality") ?? "normal").lowercased()
    guard let quality = PrintQuality(rawValue: qualityStr) else {
        printError("Error: Invalid --quality value '\(qualityStr)' (expected draft, normal, or high).")
        return 1
    }

    let mediaStr = (parseFlagValue(args, flag: "--media") ?? "plain").lowercased()
    guard let mediaType = MediaType(rawValue: mediaStr) else {
        printError("Error: Invalid --media value '\(mediaStr)' (expected plain, matte, or glossy).")
        return 1
    }

    let paperStr = (parseFlagValue(args, flag: "--paper") ?? "a4").lowercased()
    guard let paperSpec = PaperSizeSpec.named(paperStr) else {
        printError("Error: Invalid --paper value '\(paperStr)' (expected a4, folio, f4, a5, 4x6, 4r, letter, or legal).")
        return 1
    }
    let paperSize = (width: paperSpec.widthPoints, height: paperSpec.heightPoints)

    // Compact 2" x 1" synthetic test pattern scaled to DPI for fast rendering & crisp bars
    let width = dpi * 2
    let height = dpi
    let basePage = generateTestPage(width: width, height: height, colorMode: colorMode)
    let page = RasterPage(
        width: basePage.width,
        height: basePage.height,
        dpiX: dpi,
        dpiY: dpi,
        colorSpace: basePage.colorSpace,
        bitsPerColor: basePage.bitsPerColor,
        pixels: basePage.pixels
    )

    let jobOptions = PrintJobOptions(
        profile: .epsonL120,
        dpiX: dpi,
        dpiY: dpi,
        colorMode: colorMode,
        mediaType: mediaType,
        quality: quality,
        bidirectional: true,
        paperWidthPoints: paperSize.width,
        paperHeightPoints: paperSize.height,
        copies: 1,
        includeRemoteJobFraming: false
    )

    let encoder = ESCP2Encoder(options: jobOptions)
    let bytes = encoder.encode(page: page)

    do {
        try Data(bytes).write(to: URL(fileURLWithPath: outputPath))
        print("Wrote \(bytes.count) bytes to \(outputPath) (\(width)x\(height) @ \(dpi)dpi, \(colorMode.rawValue), \(quality.rawValue), \(mediaType.rawValue), \(paperStr)).")
        return 0
    } catch {
        printError("Error: Failed writing '\(outputPath)': \(error.localizedDescription)")
        return 1
    }
}

private func runMaintenance(_ args: [String]) -> Int32 {
    guard let subcommand = args.first else {
        printError("Error: maintenance requires one of: nozzle-check, clean, alignment, status-cmd")
        return 1
    }

    let bytes: [UInt8]
    switch subcommand.lowercased() {
    case "nozzle-check":
        bytes = ESCP2RemoteMode.nozzleCheck()
    case "clean":
        bytes = ESCP2RemoteMode.headCleaning(channel: .all)
    case "alignment":
        bytes = ESCP2RemoteMode.alignmentPattern()
    case "status-cmd":
        bytes = ESCP2RemoteMode.statusQuery(enableReply: true)
    default:
        printError("Error: Unknown maintenance command '\(subcommand)' (expected nozzle-check, clean, alignment, or status-cmd).")
        return 1
    }

    let outputPath = parseFlagValue(args, flag: "--output")
    let queueName = parseFlagValue(args, flag: "--queue")

    if let outputPath {
        do {
            try Data(bytes).write(to: URL(fileURLWithPath: outputPath))
            print("Wrote \(bytes.count) bytes of '\(subcommand)' ESC/P2 data to \(outputPath).")
        } catch {
            printError("Error: Failed writing '\(outputPath)': \(error.localizedDescription)")
            return 1
        }
    }

    if let queueName {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftepson-\(subcommand)-\(UUID().uuidString).prn")
        do {
            try Data(bytes).write(to: tempURL)
            defer {
                try? FileManager.default.removeItem(at: tempURL)
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/lp")
            process.arguments = ["-d", queueName, "-o", "raw", tempURL.path]
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                printError("Error: lp exited with status \(process.terminationStatus).")
                return process.terminationStatus
            }
            print("Submitted '\(subcommand)' (\(bytes.count) bytes) to queue '\(queueName)'.")
        } catch {
            printError("Error: Failed submitting to queue '\(queueName)': \(error.localizedDescription)")
            return 1
        }
    }

    if outputPath == nil && queueName == nil {
        FileHandle.standardOutput.write(Data(bytes))
    }

    return 0
}

private func runInspect(_ args: [String]) -> Int32 {
    guard let filePath = args.first(where: { !$0.hasPrefix("--") }) else {
        printError("Error: inspect requires <path.prn>.")
        return 1
    }
    let verbose = args.contains("--verbose")

    let data: Data
    do {
        data = try Data(contentsOf: URL(fileURLWithPath: filePath))
    } catch {
        printError("Error: Unable to read '\(filePath)': \(error.localizedDescription)")
        return 1
    }

    let report = ESCP2Inspector.inspect([UInt8](data))
    print(report.summary(verbose: verbose))
    return report.isValid ? 0 : 1
}

private func printerStateDescription(_ raw: String?) -> String {
    switch raw {
    case "3": return "idle"
    case "4": return "processing"
    case "5": return "stopped"
    default: return raw ?? "unknown"
    }
}

private func checkUSBPresence() -> (found: Bool, details: String) {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
    process.arguments = ["-p", "IOUSB", "-l", "-w", "0"]
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else {
            return (false, "unable to decode ioreg output")
        }
        let matchingLines = output.components(separatedBy: .newlines).filter { line in
            let lowered = line.lowercased()
            return lowered.contains("epson") || lowered.contains("l120")
        }
        if matchingLines.isEmpty {
            return (false, "not detected on USB bus")
        }
        return (true, matchingLines.prefix(3).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " | "))
    } catch {
        return (false, "ioreg failed: \(error.localizedDescription)")
    }
}

private func runStatus(_ args: [String]) -> Int32 {
    let targetQueue = parseFlagValue(args, flag: "--queue") ?? "EPSON_L120_Swift"

    var dests: UnsafeMutablePointer<cups_dest_t>?
    let numDests = cupsGetDests(&dests)
    defer {
        if numDests > 0, let dests {
            cupsFreeDests(numDests, dests)
        }
    }

    var foundTarget = false
    var foundOfficial = false

    if let dests {
        for i in 0..<Int(numDests) {
            let dest = dests[i]
            guard let namePtr = dest.name else { continue }
            let name = String(cString: namePtr)
            if name == "EPSON_L120_Series" {
                foundOfficial = true
            }
            if name == targetQueue {
                foundTarget = true
                let state = cupsGetOption("printer-state", dest.num_options, dest.options).map { String(cString: $0) }
                let reasons = cupsGetOption("printer-state-reasons", dest.num_options, dest.options).map { String(cString: $0) } ?? "none"
                let deviceURI = cupsGetOption("device-uri", dest.num_options, dest.options).map { String(cString: $0) } ?? "unknown"
                let model = cupsGetOption("printer-make-and-model", dest.num_options, dest.options).map { String(cString: $0) } ?? "unknown"
                let accepting = cupsGetOption("printer-is-accepting-jobs", dest.num_options, dest.options).map { String(cString: $0) } ?? "unknown"

                print("Queue        : \(name)")
                print("State        : \(printerStateDescription(state)) (\(reasons))")
                print("Accepting    : \(accepting)")
                print("Model        : \(model)")
                print("Device URI   : \(deviceURI)")
            }
        }
    }

    if !foundTarget {
        print("Queue        : \(targetQueue) (not installed in CUPS)")
    }
    print("Epson Series : \(foundOfficial ? "present (untouched)" : "not found")")

    let usb = checkUSBPresence()
    print("USB Device   : \(usb.found ? "connected" : "not connected") — \(usb.details)")
    return 0
}

private func main() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first else {
        printUsage()
        return 1
    }
    let rest = Array(args.dropFirst())

    switch command {
    case "profiles":
        return runProfiles()
    case "render-test":
        return runRenderTest(rest)
    case "maintenance":
        return runMaintenance(rest)
    case "inspect":
        return runInspect(rest)
    case "status":
        return runStatus(rest)
    case "help", "--help", "-h":
        printUsage()
        return 0
    default:
        printError("Error: Unknown command '\(command)'.")
        printUsage()
        return 1
    }
}

exit(main())
