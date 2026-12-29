import Testing
@testable import SwiftESCP2Core

@Test func printerProfileL120Geometry() {
    let profile = PrinterProfileRegistry.defaultProfile
    #expect(profile.id == "epson-l120")
    #expect(profile.manufacturer == "EPSON")
    #expect(profile.headGeometry.blackNozzles == 180)
    #expect(profile.headGeometry.colorNozzlesPerChannel == 59)
    #expect(profile.headGeometry.channels == 4)
    #expect(profile.marginPoints == 8.40)
    #expect(profile.maxMediaWidthPoints == 612.20)
    #expect(profile.maxMediaHeightPoints == 3402.00)
    #expect(PrinterProfileRegistry.profile(id: "epson-l120") == profile)
    #expect(PrinterProfileRegistry.profile(id: "L120 Series") == profile)
    #expect(PrinterProfileRegistry.profile(id: "unknown") == nil)
}

@Test func ejlHeaderAndJobEndBytes() {
    let header = EJLProtocol.exitPacketModeHeader()
    let expectedPrefix: [UInt8] = [0x00, 0x00, 0x00, 0x1B, 0x01]
    #expect(Array(header.prefix(5)) == expectedPrefix)
    let ascii = String(bytes: header.dropFirst(5), encoding: .ascii)
    #expect(ascii == "@EJL 1284.4\n@EJL     \n")

    let end = EJLProtocol.jobEndSequence(includeRemoteEnd: true)
    #expect(end.starts(with: [0x1B, 0x40]))
    #expect(end.suffix(7) == [0x1B, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
    #expect(!end.suffix(5).starts(with: [0x1B, 0x40]))
}

@Test func escp2CommandBuilders() {
    #expect(ESCP2Commands.reset() == [0x1B, 0x40])
    #expect(ESCP2Commands.enterGraphicsMode() == [0x1B, 0x28, 0x47, 0x01, 0x00, 0x01])
    #expect(ESCP2Commands.setUnit(dpi: 360) == [0x1B, 0x28, 0x55, 0x05, 0x00, 0x01, 0x01, 0x01, 0x68, 0x01])
    #expect(ESCP2Commands.setUnit(dpi: 720) == [0x1B, 0x28, 0x55, 0x05, 0x00, 0x01, 0x01, 0x01, 0xD0, 0x02])
    #expect(ESCP2Commands.setColorMode(.color) == [0x1B, 0x28, 0x4B, 0x02, 0x00, 0x00, 0x02])
    #expect(ESCP2Commands.setColorMode(.monochrome) == [0x1B, 0x28, 0x4B, 0x02, 0x00, 0x00, 0x01])
    #expect(ESCP2Commands.setResolution(baseUnit: 1440, verticalDivisor: 4, horizontalDivisor: 4) == [0x1B, 0x28, 0x44, 0x04, 0x00, 0xA0, 0x05, 0x04, 0x04])
    #expect(ESCP2Commands.setResolution(baseUnit: 1440, verticalDivisor: 2, horizontalDivisor: 2) == [0x1B, 0x28, 0x44, 0x04, 0x00, 0xA0, 0x05, 0x02, 0x02])
    #expect(ESCP2Commands.setDotSize(.defaultAuto) == [0x1B, 0x28, 0x65, 0x02, 0x00, 0x00, 0x00])
    #expect(ESCP2Commands.setDotSize(.variableMicro) == [0x1B, 0x28, 0x65, 0x02, 0x00, 0x00, 0x10])
    #expect(ESCP2Commands.setDotSize(.variableMicro720) == [0x1B, 0x28, 0x65, 0x02, 0x00, 0x00, 0x11])
    #expect(ESCP2Commands.carriageReturn() == [0x0D])
    #expect(ESCP2Commands.setBidirectional(true) == [0x1B, 0x55, 0x00])
    #expect(ESCP2Commands.setBidirectional(false) == [0x1B, 0x55, 0x01])
    #expect(ESCP2Commands.setMicroweave(false) == [0x1B, 0x28, 0x69, 0x01, 0x00, 0x00])
    #expect(ESCP2Commands.setMicroweave(true) == [0x1B, 0x28, 0x69, 0x01, 0x00, 0x01])
    #expect(ESCP2Commands.setPageLength(units: 4209) == [0x1B, 0x28, 0x43, 0x04, 0x00, 0x71, 0x10, 0x00, 0x00])
    #expect(ESCP2Commands.setPageMargins(top: 42, bottom: 4167) == [0x1B, 0x28, 0x63, 0x08, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x47, 0x10, 0x00, 0x00])
    #expect(ESCP2Commands.setPaperDimensions(width: 2976, height: 4209) == [0x1B, 0x28, 0x53, 0x08, 0x00, 0xA0, 0x0B, 0x00, 0x00, 0x71, 0x10, 0x00, 0x00])
    #expect(ESCP2Commands.advanceVertical(units: 10) == [0x1B, 0x28, 0x76, 0x04, 0x00, 0x0A, 0x00, 0x00, 0x00])
    #expect(ESCP2Commands.setAbsoluteVertical(units: 100) == [0x1B, 0x28, 0x56, 0x04, 0x00, 0x64, 0x00, 0x00, 0x00])
    #expect(ESCP2Commands.setAbsoluteHorizontal(units: 20) == [0x1B, 0x28, 0x24, 0x04, 0x00, 0x14, 0x00, 0x00, 0x00])
    #expect(ESCP2Commands.formFeed() == [0x0C])

    let band = ESCP2Commands.rasterBand(
        plane: .cyan,
        compression: .packBits,
        bitsPerPixel: 1,
        bytesPerLine: 4,
        lineCount: 2,
        data: [0xFF, 0x00]
    )
    #expect(band == [0x1B, 0x69, 0x02, 0x01, 0x01, 0x04, 0x00, 0x02, 0x00, 0xFF, 0x00])
}

@Test func remoteModePacketsInspectCleanly() {
    let ncBytes = ESCP2RemoteMode.nozzleCheck()
    #expect(ncBytes.suffix(4) == [0x1B, 0x00, 0x00, 0x00])
    #expect(ncBytes.suffix(2) != [0x1B, 0x40])
    let ncReport = ESCP2Inspector.inspect(ncBytes)
    #expect(ncReport.isValid)
    #expect(ncReport.hasEJLHeader)
    #expect(ncReport.remoteCommands == ["NC"])

    let chBytes = ESCP2RemoteMode.headCleaning(channel: .all)
    #expect(chBytes.suffix(4) == [0x1B, 0x00, 0x00, 0x00])
    #expect(chBytes.suffix(2) != [0x1B, 0x40])
    let chReport = ESCP2Inspector.inspect(chBytes)
    #expect(chReport.isValid)
    #expect(chReport.remoteCommands == ["CH"])

    let alignReport = ESCP2Inspector.inspect(ESCP2RemoteMode.alignmentPattern())
    #expect(alignReport.isValid)
    #expect(alignReport.remoteCommands.contains("LD"))
    #expect(alignReport.remoteCommands.contains("AT"))

    let statusReport = ESCP2Inspector.inspect(ESCP2RemoteMode.statusQuery(enableReply: true))
    #expect(statusReport.isValid)
    #expect(statusReport.remoteCommands == ["ST"])

    let dt = ESCP2RemoteMode.dateTime(year: 2026, month: 12, day: 29, hour: 17, minute: 0, second: 30)
    #expect(dt == [0x44, 0x54, 0x08, 0x00, 0x00, 0x07, 0xEA, 0x0C, 0x1D, 0x11, 0x00, 0x1E])
}

@Test func packBitsEdgeCasesRoundTrip() throws {
    // Empty
    #expect(PackBitsRLE.encode([]) == [])
    #expect(try PackBitsRLE.decode([]) == [])

    // Single byte
    let one: [UInt8] = [0x42]
    #expect(try PackBitsRLE.decode(PackBitsRLE.encode(one)) == one)

    // Exact run of 128
    let run128 = [UInt8](repeating: 0xAA, count: 128)
    let enc128 = PackBitsRLE.encode(run128)
    #expect(enc128.count == 2)
    #expect(try PackBitsRLE.decode(enc128) == run128)

    // Run > 128 (300 identical bytes)
    let run300 = [UInt8](repeating: 0x00, count: 300)
    let enc300 = PackBitsRLE.encode(run300)
    #expect(enc300.count == 6) // 128 + 128 + 44
    #expect(try PackBitsRLE.decode(enc300) == run300)

    // Literal > 128 (250 distinct alternating bytes)
    let lit250: [UInt8] = (0..<250).map { UInt8(($0 * 37 + 13) & 0xFF) }
    let encLit250 = PackBitsRLE.encode(lit250)
    #expect(try PackBitsRLE.decode(encLit250) == lit250)

    // Mixed literals + runs
    var mixed: [UInt8] = [1, 2, 3, 4, 5]
    mixed.append(contentsOf: repeatElement(0xFF, count: 20))
    mixed.append(contentsOf: [9, 8, 7])
    mixed.append(contentsOf: repeatElement(0x11, count: 140))
    mixed.append(contentsOf: [0x55])
    #expect(try PackBitsRLE.decode(PackBitsRLE.encode(mixed)) == mixed)

    // No-op byte 0x80 skipped cleanly on decode
    #expect(try PackBitsRLE.decode([0x80, 0x00, 0x7F]) == [0x7F])

    // Truncated literal throws
    #expect(throws: PackBitsError.self) {
        _ = try PackBitsRLE.decode([0x05, 0x01, 0x02])
    }
    // Truncated repeat throws
    #expect(throws: PackBitsError.self) {
        _ = try PackBitsRLE.decode([0xFF])
    }
}

@Test func colorConversionAndGrayscaleInvariant() {
    let pureBlack = ColorDithering.rgbToCMYK(r: 0, g: 0, b: 0, quality: .normal, media: .plain)
    #expect(pureBlack.c == 0 && pureBlack.m == 0 && pureBlack.y == 0 && pureBlack.k > 0.8)

    let pureRed = ColorDithering.rgbToCMYK(r: 1, g: 0, b: 0, quality: .normal, media: .plain)
    #expect(pureRed.m > 0.7 && pureRed.y > 0.7 && pureRed.c == 0)

    // Create a colorful 32x16 RGB image (red, green, blue, yellow blocks)
    var pixels: [UInt8] = []
    for y in 0..<16 {
        for x in 0..<32 {
            if y < 8 {
                if x < 16 { pixels.append(contentsOf: [255, 0, 0]) } // red
                else { pixels.append(contentsOf: [0, 255, 0]) } // green
            } else {
                if x < 16 { pixels.append(contentsOf: [0, 0, 255]) } // blue
                else { pixels.append(contentsOf: [30, 30, 30]) } // dark gray
            }
        }
    }
    let page = RasterPage(width: 32, height: 16, dpiX: 360, dpiY: 360, colorSpace: .rgb, pixels: pixels)

    // Grayscale mode MUST emit ZERO C, M, Y dots!
    let grayPlanes = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .gray, mediaType: .plain, quality: .normal)
    )
    #expect(grayPlanes.dotCount(for: .cyan) == 0)
    #expect(grayPlanes.dotCount(for: .magenta) == 0)
    #expect(grayPlanes.dotCount(for: .yellow) == 0)
    #expect(grayPlanes.dotCount(for: .black) > 0)

    // Color mode emits dots on all CMYK planes
    let colorPlanes = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .rgb, mediaType: .plain, quality: .normal)
    )
    #expect(colorPlanes.dotCount(for: .cyan) > 0)
    #expect(colorPlanes.dotCount(for: .magenta) > 0)
    #expect(colorPlanes.dotCount(for: .yellow) > 0)
    #expect(colorPlanes.dotCount(for: .black) > 0)
}

@Test func ditheringDensityScalesWithQualityAndMedia() {
    // Mid-gray 48x32 image
    let pixels = [UInt8](repeating: 128, count: 48 * 32 * 3)
    let page = RasterPage(width: 48, height: 32, dpiX: 360, dpiY: 360, colorSpace: .rgb, pixels: pixels)

    let draftPlain = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .gray, mediaType: .plain, quality: .draft)
    ).dotCount(for: .black)
    let normalPlain = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .gray, mediaType: .plain, quality: .normal)
    ).dotCount(for: .black)
    let highPlain = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .gray, mediaType: .plain, quality: .high)
    ).dotCount(for: .black)

    #expect(draftPlain < normalPlain)
    #expect(normalPlain < highPlain)

    let normalMatte = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .gray, mediaType: .matte, quality: .normal)
    ).dotCount(for: .black)
    let normalGlossy = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .gray, mediaType: .glossy, quality: .normal)
    ).dotCount(for: .black)

    #expect(normalPlain < normalMatte)
    #expect(normalMatte < normalGlossy)
}

@Test func fullPageEncodeInspectRoundTrip360And720() {
    let w = 40
    let h = 24
    var pixels: [UInt8] = []
    for y in 0..<h {
        for x in 0..<w {
            if y < 6 {
                // Leave top 6 rows pure white to exercise blank-row skipping
                pixels.append(contentsOf: [255, 255, 255])
            } else if x < 10 {
                pixels.append(contentsOf: [0, 180, 255]) // cyan-ish
            } else if x < 20 {
                pixels.append(contentsOf: [255, 0, 180]) // magenta-ish
            } else if x < 30 {
                pixels.append(contentsOf: [255, 230, 0]) // yellow-ish
            } else {
                pixels.append(contentsOf: [0, 0, 0]) // black
            }
        }
    }

    for dpi in [360, 720] {
        let page = RasterPage(width: w, height: h, dpiX: dpi, dpiY: dpi, colorSpace: .rgb, pixels: pixels)
        let encoder = ESCP2Encoder(options: PrintJobOptions(
            dpiX: dpi,
            dpiY: dpi,
            colorMode: .rgb,
            mediaType: dpi == 720 ? .glossy : .plain,
            quality: dpi == 720 ? .high : .normal
        ))
        let stream = encoder.encode(page: page)
        let report = ESCP2Inspector.inspect(stream)

        #expect(report.isValid)
        #expect(report.hasEJLHeader)
        #expect(report.hasReset)
        #expect(report.hasGraphicsMode)
        #expect(report.hasJobEnd)
        #expect(report.remoteCommands.contains("PM"))
        #expect(report.remoteCommands.contains("JS"))
        #expect(report.remoteCommands.contains("SN"))
        #expect(report.remoteCommands.contains("LD"))
        #expect(report.remoteCommands.contains("JE"))
        #expect(report.commands.contains { $0.contains("bpp=2") })
        #expect(report.pageCount == 1)
        #expect(report.dpiX == dpi)
        #expect(report.dpiY == dpi)
        #expect(report.isMonochromeMode == false)
        #expect(report.totalDots(for: .cyan) > 0)
        #expect(report.totalDots(for: .magenta) > 0)
        #expect(report.totalDots(for: .yellow) > 0)
        #expect(report.totalDots(for: .black) > 0)
        #expect(report.commands.contains { $0.hasPrefix("ESC ( v +") })
    }

    // Grayscale round-trip invariant
    let grayPage = RasterPage(width: w, height: h, dpiX: 360, dpiY: 360, colorSpace: .rgb, pixels: pixels)
    let grayStream = ESCP2Encoder(options: PrintJobOptions(colorMode: .gray, quality: .draft)).encode(page: grayPage)
    let grayReport = ESCP2Inspector.inspect(grayStream)
    #expect(grayReport.isValid)
    #expect(grayReport.isMonochromeMode == true)
    #expect(grayReport.totalDots(for: .cyan) == 0)
    #expect(grayReport.totalDots(for: .magenta) == 0)
    #expect(grayReport.totalDots(for: .yellow) == 0)
    #expect(grayReport.totalDots(for: .black) > 0)
}

@Test func multiPageJobRoundTrip() {
    let w = 16
    let h = 12
    let p1 = RasterPage(width: w, height: h, colorSpace: .rgb, pixels: [UInt8](repeating: 0, count: w * h * 3))
    let p2 = RasterPage(width: w, height: h, colorSpace: .grayscaleWhite, pixels: [UInt8](repeating: 64, count: w * h))
    let p3 = RasterPage(width: w, height: h, colorSpace: .cmyk, pixels: [UInt8](repeating: 128, count: w * h * 4))

    let encoder = ESCP2Encoder(options: PrintJobOptions(includeRemoteJobFraming: true))
    let stream = encoder.encode(pages: [p1, p2, p3])
    let report = ESCP2Inspector.inspect(stream)

    #expect(report.isValid)
    #expect(report.pageCount == 3)
    #expect(report.remoteCommands.contains("JS"))
    #expect(report.remoteCommands.contains("JE"))
    #expect(report.hasJobEnd)
}

@Test func extendedPaperSizesAndLookup() {
    #expect(PaperSizeSpec.named("f4") == .folio)
    #expect(PaperSizeSpec.named("folio") == .folio)
    #expect(PaperSizeSpec.named("215x330mm") == .folio)
    #expect(PaperSizeSpec.named("a5") == .a5)
    #expect(PaperSizeSpec.named("4r") == .photo4R)
    #expect(PaperSizeSpec.named("4x6") == .photo4R)
    #expect(PaperSizeSpec.all.count == 6)
    #expect(abs(PaperSizeSpec.folio.widthPoints - 609.45) < 0.01)
    #expect(abs(PaperSizeSpec.a5.widthPoints - 419.53) < 0.01)
    #expect(abs(PaperSizeSpec.photo4R.widthPoints - 288.0) < 0.01)
}

@Test func colorTuningAdjustsDotCountsAndKeepsGrayscaleZeroCMY() {
    let w = 24
    let h = 16
    let pixels = [UInt8](repeating: 128, count: w * h * 3)
    let page = RasterPage(width: w, height: h, colorSpace: .rgb, pixels: pixels)

    let brighter = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .gray, brightness: 0.20)
    )
    let darker = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .gray, brightness: -0.20)
    )
    #expect(brighter.dotCount(for: .black) < darker.dotCount(for: .black))
    #expect(brighter.dotCount(for: .cyan) == 0)
    #expect(brighter.dotCount(for: .magenta) == 0)
    #expect(brighter.dotCount(for: .yellow) == 0)

    let lowInk = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .rgb, inkDensityScale: 0.70)
    )
    let highInk = ColorDithering.convertAndDither(
        page: page,
        options: PrintJobOptions(colorMode: .rgb, inkDensityScale: 1.25)
    )
    #expect(lowInk.dotCount(for: .black) < highInk.dotCount(for: .black))
}

@Test func softWeaveExpands2BitPixelsAndAppendsCR() {
    let planes = CMYKPlanes(
        width: 8,
        height: 1,
        bytesPerLine: 1,
        cyan: [0x00],
        magenta: [0x00],
        yellow: [0x00],
        black: [0xA5] // 1010_0101 -> 11_00_11_00, 00_11_00_11 = [0xCC, 0x33]
    )
    let bytes = SoftWeave.emitPage(
        planes: planes,
        colorMode: .gray,
        dpiX: 360,
        dpiY: 360,
        baseUnit: 360,
        compression: .none,
        maxBandLines: 1,
        bitsPerPixel: 2
    )
    // ESC ( $ (9B) + ESC i K none 2bpp 2B 1line (9B) + [0xCC, 0x33] (2B) + CR (1B)
    #expect(bytes.suffix(12) == [0x1B, 0x69, 0x00, 0x00, 0x02, 0x02, 0x00, 0x01, 0x00, 0xCC, 0x33, 0x0D])
}

@Test func multiNozzleSoftWeaveInterleavesAndPadsMinNozzles() {
    // 1. Grayscale 360 rows @ 360 dpi -> 180 black nozzles, separation 2 -> exactly 2 bands of 180 lines
    let grayPage = RasterPage(
        width: 8,
        height: 360,
        dpiX: 360,
        dpiY: 360,
        colorSpace: .grayscaleWhite,
        pixels: [UInt8](repeating: 0, count: 8 * 360)
    )
    let grayStream = ESCP2Encoder(options: PrintJobOptions(dpiX: 360, dpiY: 360, colorMode: .gray, mediaType: .glossy, quality: .high)).encode(page: grayPage)
    let grayReport = ESCP2Inspector.inspect(grayStream)
    #expect(grayReport.isValid)
    #expect(grayReport.planeStats[.black]?.bands == 2)
    #expect(grayReport.planeStats[.black]?.lines == 360)
    #expect(grayReport.totalDots(for: .black) == 8 * 360)
    #expect(grayReport.totalDots(for: .cyan) == 0)

    // 2. Color 120 rows @ 360 dpi -> 59 active color nozzles padded to 60 minNozzles
    let colorPixels = [UInt8](repeating: 0, count: 8 * 120 * 3)
    let colorPage = RasterPage(
        width: 8,
        height: 120,
        dpiX: 360,
        dpiY: 360,
        colorSpace: .rgb,
        pixels: colorPixels
    )
    let colorStream = ESCP2Encoder(options: PrintJobOptions(dpiX: 360, dpiY: 360, colorMode: .rgb, mediaType: .glossy, quality: .high)).encode(page: colorPage)
    let colorReport = ESCP2Inspector.inspect(colorStream)
    #expect(colorReport.isValid)
    let colorBandCmds = colorReport.commands.filter { $0.hasPrefix("ESC i plane=K ") }
    #expect(!colorBandCmds.isEmpty)
    #expect(colorBandCmds.allSatisfy { $0.contains("x60 ") })
    #expect(colorReport.totalDots(for: .black) == 8 * 120)
}
