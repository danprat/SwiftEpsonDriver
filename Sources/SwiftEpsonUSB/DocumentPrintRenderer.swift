import AppKit
import CoreGraphics
import Foundation
import PDFKit
import SwiftESCP2Core

public enum DocumentKind: String, Sendable, Equatable {
    case pdf = "PDF"
    case image = "Image"
}

public struct LoadedDocumentInfo: Sendable, Equatable {
    public let url: URL
    public let fileName: String
    public let kind: DocumentKind
    public let pageCount: Int
    public let widthPoints: Double
    public let heightPoints: Double
    public let thumbnailPNG: Data?

    public init(
        url: URL,
        fileName: String,
        kind: DocumentKind,
        pageCount: Int,
        widthPoints: Double,
        heightPoints: Double,
        thumbnailPNG: Data?
    ) {
        self.url = url
        self.fileName = fileName
        self.kind = kind
        self.pageCount = pageCount
        self.widthPoints = widthPoints
        self.heightPoints = heightPoints
        self.thumbnailPNG = thumbnailPNG
    }
}

public enum DocumentRenderError: Error, LocalizedError, Sendable, Equatable {
    case unsupportedFile(String)
    case failedToLoad(String)
    case invalidPageRange
    case contextCreationFailed

    public var errorDescription: String? {
        switch self {
        case .unsupportedFile(let ext):
            return "Unsupported file type '\(ext)'. Choose a PDF, PNG, JPEG, TIFF, or HEIC file."
        case .failedToLoad(let name):
            return "Could not open '\(name)'. Verify the file is valid and readable."
        case .invalidPageRange:
            return "Selected page range is outside the document's pages."
        case .contextCreationFailed:
            return "Could not allocate graphics context for raster rendering."
        }
    }
}

/// Renders PDF documents, raster images, and ultra-low-ink anti-clog strips to ESC/P2 streams.
public enum DocumentPrintRenderer: Sendable {
    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "tif", "tiff", "heic", "bmp", "webp"
    ]

    public static func detectKind(for url: URL) throws -> DocumentKind {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            return .pdf
        }
        if supportedImageExtensions.contains(ext) {
            return .image
        }
        throw DocumentRenderError.unsupportedFile(ext.isEmpty ? "unknown" : ext)
    }

    /// Loads metadata and renders a PNG thumbnail preview for page 1.
    public static func inspectDocument(at url: URL) throws -> LoadedDocumentInfo {
        let kind = try detectKind(for: url)
        let fileName = url.lastPathComponent

        switch kind {
        case .pdf:
            guard let document = PDFDocument(url: url),
                  document.pageCount > 0,
                  let firstPage = document.page(at: 0) else {
                throw DocumentRenderError.failedToLoad(fileName)
            }
            let bounds = firstPage.bounds(for: .mediaBox)
            let thumbnailImage = firstPage.thumbnail(of: NSSize(width: 420, height: 420), for: .mediaBox)
            return LoadedDocumentInfo(
                url: url,
                fileName: fileName,
                kind: .pdf,
                pageCount: document.pageCount,
                widthPoints: Double(bounds.width),
                heightPoints: Double(bounds.height),
                thumbnailPNG: encodePNG(from: thumbnailImage)
            )

        case .image:
            guard let image = NSImage(contentsOf: url),
                  let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw DocumentRenderError.failedToLoad(fileName)
            }
            let widthPt = Double(image.size.width > 0 ? image.size.width : CGFloat(cgImage.width))
            let heightPt = Double(image.size.height > 0 ? image.size.height : CGFloat(cgImage.height))
            return LoadedDocumentInfo(
                url: url,
                fileName: fileName,
                kind: .image,
                pageCount: 1,
                widthPoints: widthPt,
                heightPoints: heightPt,
                thumbnailPNG: makeThumbnailPNG(from: cgImage, maxEdge: 420)
            )
        }
    }

    /// Renders a PDF (with optional 1-based page range) or image into a complete ESC/P2 byte stream.
    public static func renderDocumentToESCP2(
        url: URL,
        options: PrintJobOptions,
        pageRange: ClosedRange<Int>? = nil,
        scaleToFit: Bool = true
    ) throws -> (bytes: [UInt8], renderedPages: Int) {
        let kind = try detectKind(for: url)
        let dpiX = max(180, options.dpiX)
        let dpiY = max(180, options.dpiY)
        let margin = options.profile.marginPoints
        let printableWidthPt = max(72.0, options.paperWidthPoints - margin * 2.0)
        let printableHeightPt = max(72.0, options.paperHeightPoints - margin * 2.0)

        let targetWidth = max(64, Int((printableWidthPt / 72.0 * Double(dpiX)).rounded()))
        let targetHeight = max(64, Int((printableHeightPt / 72.0 * Double(dpiY)).rounded()))

        var rasterPages: [RasterPage] = []

        switch kind {
        case .pdf:
            guard let document = PDFDocument(url: url), document.pageCount > 0 else {
                throw DocumentRenderError.failedToLoad(url.lastPathComponent)
            }
            let range = pageRange ?? (1...document.pageCount)
            guard range.lowerBound >= 1, range.upperBound <= document.pageCount else {
                throw DocumentRenderError.invalidPageRange
            }
            for pageNumber in range {
                guard let page = document.page(at: pageNumber - 1) else { continue }
                let raster = try renderPDFPage(
                    page,
                    width: targetWidth,
                    height: targetHeight,
                    dpiX: dpiX,
                    dpiY: dpiY,
                    colorMode: options.colorMode,
                    scaleToFit: scaleToFit
                )
                rasterPages.append(raster)
            }

        case .image:
            guard let nsImage = NSImage(contentsOf: url),
                  let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw DocumentRenderError.failedToLoad(url.lastPathComponent)
            }
            let raster = try renderCGImage(
                cgImage,
                width: targetWidth,
                height: targetHeight,
                dpiX: dpiX,
                dpiY: dpiY,
                colorMode: options.colorMode,
                scaleToFit: scaleToFit
            )
            rasterPages.append(raster)
        }

        guard !rasterPages.isEmpty else {
            throw DocumentRenderError.invalidPageRange
        }

        let encoder = ESCP2Encoder(options: options)
        return (encoder.encode(pages: rasterPages), rasterPages.count)
    }

    /// Renders an ultra-low-ink 4-channel maintenance strip to keep all L120 nozzles wet
    /// without consuming the ink volume of a full head cleaning cycle.
    public static func renderAntiClogStrip(options: PrintJobOptions = PrintJobOptions()) -> [UInt8] {
        var stripOptions = options
        stripOptions.colorMode = .rgb
        stripOptions.quality = .normal

        let dpiX = max(180, stripOptions.dpiX)
        let dpiY = max(180, stripOptions.dpiY)
        let width = dpiX * 2
        let height = max(36, dpiY / 5) // ~0.2 inch tall strip

        var pixels = [UInt8](repeating: 255, count: width * height * 3)
        let barColors: [(UInt8, UInt8, UInt8)] = [
            (0, 0, 0),       // K
            (0, 255, 255),   // C
            (255, 0, 255),   // M
            (255, 255, 0)    // Y
        ]
        let gap = max(8, width / 40)
        let segmentWidth = max(16, (width - gap * (barColors.count - 1)) / barColors.count)
        let barTop = height / 4
        let barBottom = (height * 3) / 4

        for y in barTop..<barBottom {
            for (index, color) in barColors.enumerated() {
                let startX = index * (segmentWidth + gap)
                let endX = min(width, startX + segmentWidth)
                for x in startX..<endX {
                    let offset = (y * width + x) * 3
                    pixels[offset] = color.0
                    pixels[offset + 1] = color.1
                    pixels[offset + 2] = color.2
                }
            }
        }

        let page = RasterPage(
            width: width,
            height: height,
            dpiX: dpiX,
            dpiY: dpiY,
            colorSpace: .rgb,
            bitsPerColor: 8,
            pixels: pixels
        )
        return ESCP2Encoder(options: stripOptions).encode(page: page)
    }

    // MARK: - Private Rendering Helpers

    private static func renderPDFPage(
        _ page: PDFPage,
        width: Int,
        height: Int,
        dpiX: Int,
        dpiY: Int,
        colorMode: ColorMode,
        scaleToFit: Bool
    ) throws -> RasterPage {
        let bounds = page.bounds(for: .mediaBox)
        let srcW = max(1.0, bounds.width)
        let srcH = max(1.0, bounds.height)

        return try renderIntoRaster(
            width: width,
            height: height,
            dpiX: dpiX,
            dpiY: dpiY,
            colorMode: colorMode
        ) { context in
            let dstW = CGFloat(width)
            let dstH = CGFloat(height)
            let scale: CGFloat
            if scaleToFit {
                scale = min(dstW / srcW, dstH / srcH)
            } else {
                scale = min(CGFloat(dpiX) / 72.0, CGFloat(dpiY) / 72.0)
            }
            let drawW = srcW * scale
            let drawH = srcH * scale
            let originX = (dstW - drawW) * 0.5
            let originY = dstH - drawH

            context.saveGState()
            context.translateBy(x: originX, y: originY)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
            page.draw(with: .mediaBox, to: context)
            context.restoreGState()
        }
    }

    private static func renderCGImage(
        _ image: CGImage,
        width: Int,
        height: Int,
        dpiX: Int,
        dpiY: Int,
        colorMode: ColorMode,
        scaleToFit: Bool
    ) throws -> RasterPage {
        let srcW = CGFloat(max(1, image.width))
        let srcH = CGFloat(max(1, image.height))

        return try renderIntoRaster(
            width: width,
            height: height,
            dpiX: dpiX,
            dpiY: dpiY,
            colorMode: colorMode
        ) { context in
            let dstW = CGFloat(width)
            let dstH = CGFloat(height)
            let scale: CGFloat
            if scaleToFit {
                scale = min(dstW / srcW, dstH / srcH)
            } else {
                scale = 1.0
            }
            let drawW = srcW * scale
            let drawH = srcH * scale
            let originX = (dstW - drawW) * 0.5
            let originY = dstH - drawH
            context.draw(image, in: CGRect(x: originX, y: originY, width: drawW, height: drawH))
        }
    }

    private static func renderIntoRaster(
        width: Int,
        height: Int,
        dpiX: Int,
        dpiY: Int,
        colorMode: ColorMode,
        draw: (CGContext) -> Void
    ) throws -> RasterPage {
        if colorMode == .gray {
            let bytesPerRow = width
            var buffer = [UInt8](repeating: 255, count: bytesPerRow * height)
            guard let context = CGContext(
                data: &buffer,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                throw DocumentRenderError.contextCreationFailed
            }
            context.setFillColor(gray: 1.0, alpha: 1.0)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            draw(context)
            return RasterPage(
                width: width,
                height: height,
                dpiX: dpiX,
                dpiY: dpiY,
                colorSpace: .grayscaleWhite,
                bitsPerColor: 8,
                pixels: buffer
            )
        }

        let bytesPerRow = width * 4
        var rgba = [UInt8](repeating: 255, count: bytesPerRow * height)
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            throw DocumentRenderError.contextCreationFailed
        }
        context.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)

        var rgb = [UInt8](repeating: 255, count: width * height * 3)
        let totalPixels = width * height
        for i in 0..<totalPixels {
            rgb[i * 3] = rgba[i * 4]
            rgb[i * 3 + 1] = rgba[i * 4 + 1]
            rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }

        return RasterPage(
            width: width,
            height: height,
            dpiX: dpiX,
            dpiY: dpiY,
            colorSpace: .rgb,
            bitsPerColor: 8,
            pixels: rgb
        )
    }

    private static func makeThumbnailPNG(from image: CGImage, maxEdge: CGFloat) -> Data? {
        let srcW = CGFloat(max(1, image.width))
        let srcH = CGFloat(max(1, image.height))
        let scale = min(1.0, maxEdge / max(srcW, srcH))
        let dstW = max(1, Int((srcW * scale).rounded()))
        let dstH = max(1, Int((srcH * scale).rounded()))

        guard let context = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: dstW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        guard let scaled = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: scaled)
        return rep.representation(using: .png, properties: [:])
    }

    private static func encodePNG(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }
}
