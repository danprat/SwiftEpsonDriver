import Foundation

/// Job-level printing options for `ESCP2Encoder`.
public struct PrintJobOptions: Sendable, Equatable {
    public var profile: PrinterProfile
    public var dpiX: Int
    public var dpiY: Int
    public var colorMode: ColorMode
    public var mediaType: MediaType
    public var quality: PrintQuality
    public var bidirectional: Bool
    public var paperWidthPoints: Double
    public var paperHeightPoints: Double
    public var copies: Int
    public var includeRemoteJobFraming: Bool
    public var brightness: Double
    public var contrast: Double
    public var inkDensityScale: Double

    public init(
        profile: PrinterProfile = .epsonL120,
        dpiX: Int = 360,
        dpiY: Int = 360,
        colorMode: ColorMode = .rgb,
        mediaType: MediaType = .plain,
        quality: PrintQuality = .normal,
        bidirectional: Bool = true,
        paperWidthPoints: Double = PaperSizeSpec.a4.widthPoints,
        paperHeightPoints: Double = PaperSizeSpec.a4.heightPoints,
        copies: Int = 1,
        includeRemoteJobFraming: Bool = true,
        brightness: Double = 0.0,
        contrast: Double = 1.0,
        inkDensityScale: Double = 1.0
    ) {
        self.profile = profile
        self.dpiX = dpiX
        self.dpiY = dpiY
        self.colorMode = colorMode
        self.mediaType = mediaType
        self.quality = quality
        self.bidirectional = bidirectional
        self.paperWidthPoints = paperWidthPoints
        self.paperHeightPoints = paperHeightPoints
        self.copies = max(1, copies)
        self.includeRemoteJobFraming = includeRemoteJobFraming
        self.brightness = max(-0.30, min(0.30, brightness))
        self.contrast = max(0.70, min(1.40, contrast))
        self.inkDensityScale = max(0.60, min(1.30, inkDensityScale))
    }
}

/// A single rasterized page input ready for color conversion, dithering, and ESC/P2 encoding.
public struct RasterPage: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let dpiX: Int
    public let dpiY: Int
    public let colorSpace: InputColorSpace
    public let bitsPerColor: Int
    public let pixels: [UInt8]

    public init(
        width: Int,
        height: Int,
        dpiX: Int = 360,
        dpiY: Int = 360,
        colorSpace: InputColorSpace = .rgb,
        bitsPerColor: Int = 8,
        pixels: [UInt8]
    ) {
        self.width = width
        self.height = height
        self.dpiX = dpiX
        self.dpiY = dpiY
        self.colorSpace = colorSpace
        self.bitsPerColor = bitsPerColor
        self.pixels = pixels
    }
}

/// High-level ESC/P2 byte stream encoder for Epson printers (default: L120 Series).
public struct ESCP2Encoder: Sendable {
    public let options: PrintJobOptions

    public init(options: PrintJobOptions = PrintJobOptions()) {
        self.options = options
    }

    /// Encodes a single page into a complete ESC/P2 byte stream (EJL header, setup, bands, FF, end).
    public func encode(page: RasterPage) -> [UInt8] {
        encode(pages: [page])
    }

    /// Encodes one or more pages into a single complete ESC/P2 byte stream.
    public func encode(pages: [RasterPage]) -> [UInt8] {
        var stream: [UInt8] = []

        // 1. Exit D4 packet mode + reset
        stream.append(contentsOf: EJLProtocol.exitPacketModeHeader())
        stream.append(contentsOf: ESCP2Commands.reset())

        // Optional Remote Mode job start framing (matches Gutenprint model_80 preinitRemoteSequence)
        if options.includeRemoteJobFraming {
            stream.append(contentsOf: ESCP2RemoteMode.enterPacket())
            stream.append(contentsOf: ESCP2RemoteMode.preinitPM())
            stream.append(contentsOf: ESCP2RemoteMode.jobStart())
            stream.append(contentsOf: ESCP2RemoteMode.feedSequence(0x01))
            stream.append(contentsOf: ESCP2RemoteMode.exitPacket())
        }

        // 2. Determine logical unit base (1440) and model_80 ESC ( D divisors (14400 scale)
        let dpiX = options.dpiX > 0 ? options.dpiX : (pages.first?.dpiX ?? options.profile.baseResolution)
        let dpiY = options.dpiY > 0 ? options.dpiY : (pages.first?.dpiY ?? options.profile.baseResolution)
        let unitBase = 1440
        let pageUnit = UInt8(max(1, unitBase / max(1, dpiY)))
        let vUnit = UInt8(max(1, unitBase / max(1, dpiY)))
        let hUnit = UInt8(max(1, unitBase / max(1, dpiX)))
        let resolutionScale = 14400
        let vDiv = 80 // 14400 * 2 / 360 = 180 dpi physical nozzle pitch (model_80)
        let hDiv = max(1, resolutionScale / max(1, dpiX))

        // 3. Global graphics setup
        stream.append(contentsOf: ESCP2Commands.enterGraphicsMode())
        stream.append(contentsOf: ESCP2Commands.setUnit(dpi: unitBase, pageUnit: pageUnit, verticalUnit: vUnit, horizontalUnit: hUnit))
        stream.append(contentsOf: ESCP2Commands.setColorMode(options.colorMode == .gray ? .monochrome : .color))
        if options.profile.supportsMicroweave {
            stream.append(contentsOf: ESCP2Commands.setMicroweave(false))
        }
        if options.profile.supportsBidirectional {
            stream.append(contentsOf: ESCP2Commands.setBidirectional(options.bidirectional))
        }
        stream.append(contentsOf: ESCP2Commands.setDotSize(dpiY >= 720 ? .variableMicro720 : .variableMicro))
        stream.append(contentsOf: ESCP2Commands.setResolution(baseUnit: resolutionScale, verticalDivisor: vDiv, horizontalDivisor: hDiv))

        // 4. Emit each page
        for page in pages {
            let pageDPI = max(1, page.dpiY > 0 ? page.dpiY : dpiY)
            let pageWidthUnits = UInt32(max(1, Int((options.paperWidthPoints / 72.0 * Double(pageDPI)).rounded())))
            let pageHeightUnits = UInt32(max(1, Int((options.paperHeightPoints / 72.0 * Double(pageDPI)).rounded())))
            let marginUnits = UInt32(max(0, Int((options.profile.marginPoints / 72.0 * Double(pageDPI)).rounded())))

            stream.append(contentsOf: ESCP2Commands.setPageLength(units: pageHeightUnits))
            stream.append(contentsOf: ESCP2Commands.setPageMargins(
                top: marginUnits,
                bottom: pageHeightUnits > marginUnits ? pageHeightUnits - marginUnits : 0
            ))
            stream.append(contentsOf: ESCP2Commands.setPaperDimensions(width: pageWidthUnits, height: pageHeightUnits))

            let planes = ColorDithering.convertAndDither(page: page, options: options)
            let head = options.profile.headGeometry
            let activeNozzles = (options.colorMode == .gray) ? head.blackNozzles : head.colorNozzlesPerChannel
            let minNozzles = (options.colorMode == .gray) ? head.blackNozzles : max(60, head.colorNozzlesPerChannel)
            let bandBytes = SoftWeave.emitPage(
                planes: planes,
                colorMode: options.colorMode,
                dpiX: dpiX,
                dpiY: dpiY,
                baseUnit: pageDPI,
                compression: .packBits,
                maxBandLines: activeNozzles,
                bitsPerPixel: UInt8(options.profile.bitsPerPixel),
                activeNozzles: activeNozzles,
                minNozzles: minNozzles,
                nozzlePitchDPI: head.nozzlePitchDPI
            )
            stream.append(contentsOf: bandBytes)

            // Eject page
            stream.append(contentsOf: ESCP2Commands.formFeed())
        }

        // 5. Clean job end
        stream.append(contentsOf: EJLProtocol.jobEndSequence(includeRemoteEnd: options.includeRemoteJobFraming))
        return stream
    }
}
