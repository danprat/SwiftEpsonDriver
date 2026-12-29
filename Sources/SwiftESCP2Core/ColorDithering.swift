import Foundation

public enum PrintQuality: String, Sendable, CaseIterable, Equatable {
    case draft
    case normal
    case high

    /// Ink density multiplier for this print quality level.
    public var inkDensityMultiplier: Double {
        switch self {
        case .draft: return 0.72
        case .normal: return 0.95
        case .high: return 1.15
        }
    }
}

public enum MediaType: String, Sendable, CaseIterable, Equatable {
    case plain
    case matte
    case glossy

    /// Ink density multiplier tailored to media absorption.
    public var inkDensityMultiplier: Double {
        switch self {
        case .plain: return 0.92
        case .matte: return 1.05
        case .glossy: return 1.18
        }
    }
}

public enum ColorMode: String, Sendable, CaseIterable, Equatable {
    case rgb
    case gray
}

public enum InputColorSpace: String, Sendable, Equatable {
    case rgb
    case srgb
    case grayscaleWhite
    case grayscaleBlack
    case cmyk

    public var channelsPerPixel: Int {
        switch self {
        case .rgb, .srgb: return 3
        case .grayscaleWhite, .grayscaleBlack: return 1
        case .cmyk: return 4
        }
    }
}

/// 1-bit MSB-first packed raster planes (one bit per pixel, `1` = ink dot, `0` = blank).
public struct CMYKPlanes: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let bytesPerLine: Int
    public let cyan: [UInt8]
    public let magenta: [UInt8]
    public let yellow: [UInt8]
    public let black: [UInt8]

    public init(
        width: Int,
        height: Int,
        bytesPerLine: Int,
        cyan: [UInt8],
        magenta: [UInt8],
        yellow: [UInt8],
        black: [UInt8]
    ) {
        self.width = width
        self.height = height
        self.bytesPerLine = bytesPerLine
        self.cyan = cyan
        self.magenta = magenta
        self.yellow = yellow
        self.black = black
    }

    public func planeBytes(for plane: ESCP2ColorPlane) -> [UInt8] {
        switch plane {
        case .black: return black
        case .magenta: return magenta
        case .cyan: return cyan
        case .yellow: return yellow
        }
    }

    public func dotCount(for plane: ESCP2ColorPlane) -> Int {
        planeBytes(for: plane).reduce(0) { $0 + $1.nonzeroBitCount }
    }
}

/// RGB/Gray/CMYK color conversion with UCR/GCR and Floyd-Steinberg error-diffusion dithering.
public enum ColorDithering: Sendable {
    @inline(__always)
    private static func clamp01(_ value: Double) -> Double {
        if value <= 0.0 { return 0.0 }
        if value >= 1.0 { return 1.0 }
        return value
    }

    /// Applies contrast and brightness adjustment to a normalized `[0, 1]` channel.
    @inline(__always)
    public static func adjustChannel(_ value: Double, brightness: Double, contrast: Double) -> Double {
        clamp01((value - 0.5) * contrast + 0.5 + brightness)
    }

    /// Converts normalized RGB `[0, 1]` to CMYK `[0, 1]` with Under Color Removal / Gray Component Replacement
    /// and quality/media ink density multipliers.
    public static func rgbToCMYK(
        r: Double,
        g: Double,
        b: Double,
        quality: PrintQuality = .normal,
        media: MediaType = .plain,
        inkDensityScale: Double = 1.0
    ) -> (c: Double, m: Double, y: Double, k: Double) {
        let rc = clamp01(r)
        let gc = clamp01(g)
        let bc = clamp01(b)

        // Base CMY
        let c0 = 1.0 - rc
        let m0 = 1.0 - gc
        let y0 = 1.0 - bc

        let kRaw = min(c0, min(m0, y0))
        let density = quality.inkDensityMultiplier * media.inkDensityMultiplier * inkDensityScale
        if kRaw >= 0.9999 {
            return (0.0, 0.0, 0.0, clamp01(density))
        }

        // GCR / UCR blend: push neutral component strongly into K for cleaner text & lower ink use
        let gcrFactor = 0.85
        let kGCR = kRaw * gcrFactor
        let denom = max(1e-6, 1.0 - kGCR)
        var c = (c0 - kGCR) / denom
        var m = (m0 - kGCR) / denom
        var y = (y0 - kGCR) / denom
        var k = kGCR

        c = clamp01(c * density)
        m = clamp01(m * density)
        y = clamp01(y * density)
        k = clamp01(k * density)

        return (c, m, y, k)
    }

    /// Converts normalized RGB `[0, 1]` to pure black ink coverage `[0, 1]` using Rec. 709 luminance.
    public static func rgbToGrayscaleInk(
        r: Double,
        g: Double,
        b: Double,
        quality: PrintQuality = .normal,
        media: MediaType = .plain,
        inkDensityScale: Double = 1.0
    ) -> Double {
        let luminance = 0.2126 * clamp01(r) + 0.7152 * clamp01(g) + 0.0722 * clamp01(b)
        let ink = 1.0 - luminance
        let density = quality.inkDensityMultiplier * media.inkDensityMultiplier * inkDensityScale
        return clamp01(ink * density)
    }

    /// Runs 1-bit Floyd-Steinberg error-diffusion dithering on a single continuous-tone plane `[0, 1]`.
    /// Returns MSB-first packed bytes (`bytesPerLine * height`).
    public static func floydSteinbergDither(
        values: [Double],
        width: Int,
        height: Int
    ) -> [UInt8] {
        let bytesPerLine = (width + 7) / 8
        guard width > 0, height > 0 else { return [] }

        var buffer = values
        var output = [UInt8](repeating: 0, count: bytesPerLine * height)

        for y in 0..<height {
            let rowStart = y * width
            let outRowStart = y * bytesPerLine

            for x in 0..<width {
                let idx = rowStart + x
                let oldVal = clamp01(buffer[idx])
                let newVal = oldVal >= 0.5 ? 1.0 : 0.0
                let err = oldVal - newVal

                if newVal > 0.5 {
                    let byteIdx = outRowStart + (x >> 3)
                    let bitMask = UInt8(0x80 >> (x & 7))
                    output[byteIdx] |= bitMask
                }

                // Distribute quantization error:
                //        *  7/16
                //  3/16 5/16 1/16
                if x + 1 < width {
                    buffer[idx + 1] += err * (7.0 / 16.0)
                }
                if y + 1 < height {
                    let nextRow = idx + width
                    if x > 0 {
                        buffer[nextRow - 1] += err * (3.0 / 16.0)
                    }
                    buffer[nextRow] += err * (5.0 / 16.0)
                    if x + 1 < width {
                        buffer[nextRow + 1] += err * (1.0 / 16.0)
                    }
                }
            }
        }

        return output
    }

    /// Converts a `RasterPage` into 1-bit packed `CMYKPlanes` using `options`.
    /// When `options.colorMode == .gray`, C/M/Y planes are strictly all zeros.
    public static func convertAndDither(page: RasterPage, options: PrintJobOptions) -> CMYKPlanes {
        let width = max(0, page.width)
        let height = max(0, page.height)
        let bytesPerLine = (width + 7) / 8
        let pixelCount = width * height
        let zeroPlane = [UInt8](repeating: 0, count: bytesPerLine * height)

        guard pixelCount > 0 else {
            return CMYKPlanes(
                width: width,
                height: height,
                bytesPerLine: bytesPerLine,
                cyan: [],
                magenta: [],
                yellow: [],
                black: []
            )
        }

        let channels = page.colorSpace.channelsPerPixel
        let densityScale = options.inkDensityScale
        let density = options.quality.inkDensityMultiplier * options.mediaType.inkDensityMultiplier * densityScale
        let brightness = options.brightness
        let contrast = options.contrast
        let pixels = page.pixels

        if options.colorMode == .gray {
            var kBuf = [Double](repeating: 0.0, count: pixelCount)
            for i in 0..<pixelCount {
                let base = i * channels
                guard base + channels <= pixels.count else { break }
                let k: Double
                switch page.colorSpace {
                case .rgb, .srgb:
                    let r = adjustChannel(Double(pixels[base]) / 255.0, brightness: brightness, contrast: contrast)
                    let g = adjustChannel(Double(pixels[base + 1]) / 255.0, brightness: brightness, contrast: contrast)
                    let b = adjustChannel(Double(pixels[base + 2]) / 255.0, brightness: brightness, contrast: contrast)
                    k = rgbToGrayscaleInk(
                        r: r,
                        g: g,
                        b: b,
                        quality: options.quality,
                        media: options.mediaType,
                        inkDensityScale: densityScale
                    )
                case .grayscaleWhite:
                    let lum = adjustChannel(Double(pixels[base]) / 255.0, brightness: brightness, contrast: contrast)
                    let ink = 1.0 - lum
                    k = clamp01(ink * density)
                case .grayscaleBlack:
                    let lum = adjustChannel(1.0 - (Double(pixels[base]) / 255.0), brightness: brightness, contrast: contrast)
                    let ink = 1.0 - lum
                    k = clamp01(ink * density)
                case .cmyk:
                    let c = Double(pixels[base]) / 255.0
                    let m = Double(pixels[base + 1]) / 255.0
                    let y = Double(pixels[base + 2]) / 255.0
                    let bk = Double(pixels[base + 3]) / 255.0
                    let ink = min(1.0, bk + 0.2126 * c + 0.7152 * m + 0.0722 * y)
                    k = clamp01(ink * density)
                }
                kBuf[i] = k
            }

            let kBits = floydSteinbergDither(values: kBuf, width: width, height: height)
            return CMYKPlanes(
                width: width,
                height: height,
                bytesPerLine: bytesPerLine,
                cyan: zeroPlane,
                magenta: zeroPlane,
                yellow: zeroPlane,
                black: kBits
            )
        }

        // Color (CMYK) path
        var cBuf = [Double](repeating: 0.0, count: pixelCount)
        var mBuf = [Double](repeating: 0.0, count: pixelCount)
        var yBuf = [Double](repeating: 0.0, count: pixelCount)
        var kBuf = [Double](repeating: 0.0, count: pixelCount)

        for i in 0..<pixelCount {
            let base = i * channels
            guard base + channels <= pixels.count else { break }

            switch page.colorSpace {
            case .rgb, .srgb:
                let r = adjustChannel(Double(pixels[base]) / 255.0, brightness: brightness, contrast: contrast)
                let g = adjustChannel(Double(pixels[base + 1]) / 255.0, brightness: brightness, contrast: contrast)
                let b = adjustChannel(Double(pixels[base + 2]) / 255.0, brightness: brightness, contrast: contrast)
                let (c, m, y, k) = rgbToCMYK(
                    r: r,
                    g: g,
                    b: b,
                    quality: options.quality,
                    media: options.mediaType,
                    inkDensityScale: densityScale
                )
                cBuf[i] = c
                mBuf[i] = m
                yBuf[i] = y
                kBuf[i] = k

            case .grayscaleWhite:
                let lum = adjustChannel(Double(pixels[base]) / 255.0, brightness: brightness, contrast: contrast)
                kBuf[i] = clamp01((1.0 - lum) * density)

            case .grayscaleBlack:
                let lum = adjustChannel(1.0 - (Double(pixels[base]) / 255.0), brightness: brightness, contrast: contrast)
                kBuf[i] = clamp01((1.0 - lum) * density)

            case .cmyk:
                cBuf[i] = clamp01((Double(pixels[base]) / 255.0) * density)
                mBuf[i] = clamp01((Double(pixels[base + 1]) / 255.0) * density)
                yBuf[i] = clamp01((Double(pixels[base + 2]) / 255.0) * density)
                kBuf[i] = clamp01((Double(pixels[base + 3]) / 255.0) * density)
            }
        }

        let cBits = floydSteinbergDither(values: cBuf, width: width, height: height)
        let mBits = floydSteinbergDither(values: mBuf, width: width, height: height)
        let yBits = floydSteinbergDither(values: yBuf, width: width, height: height)
        let kBits = floydSteinbergDither(values: kBuf, width: width, height: height)

        return CMYKPlanes(
            width: width,
            height: height,
            bytesPerLine: bytesPerLine,
            cyan: cBits,
            magenta: mBits,
            yellow: yBits,
            black: kBits
        )
    }
}
