/// Represents a single emitted raster band for one color plane.
public struct SoftWeaveBand: Sendable, Equatable {
    public let yOffset: Int
    public let plane: ESCP2ColorPlane
    public let lineCount: Int
    public let bytesPerLine: Int
    public let rawBytes: [UInt8]

    public init(
        yOffset: Int,
        plane: ESCP2ColorPlane,
        lineCount: Int,
        bytesPerLine: Int,
        rawBytes: [UInt8]
    ) {
        self.yOffset = yOffset
        self.plane = plane
        self.lineCount = lineCount
        self.bytesPerLine = bytesPerLine
        self.rawBytes = rawBytes
    }
}

/// Raster band emitter for CMYK / K planes with blank-row skipping, vertical advance (`ESC ( v`),
/// and PackBits RLE-compressed `ESC i` plane emission.
public enum SoftWeave: Sendable {
    /// Default plane emission order for ESC/P2 pages.
    public static let colorPlaneOrder: [ESCP2ColorPlane] = [.black, .cyan, .magenta, .yellow]

    /// Returns true if the given slice contains at least one non-zero byte (ink dot).
    @inline(__always)
    private static func rowHasInk(_ planeData: [UInt8], rowStart: Int, bytesPerLine: Int) -> Bool {
        let rowEnd = rowStart + bytesPerLine
        guard rowStart >= 0, rowEnd <= planeData.count else { return false }
        for i in rowStart..<rowEnd {
            if planeData[i] != 0 { return true }
        }
        return false
    }

    /// Emits `ESC ( v` vertical advances and `ESC i` raster bands for all active planes in `planes`.
    public static func emitPage(
        planes: CMYKPlanes,
        colorMode: ColorMode,
        dpiX: Int,
        dpiY: Int,
        baseUnit: Int,
        compression: ESCP2Compression = .packBits,
        maxBandLines: Int = 1,
        bitsPerPixel: UInt8 = 1
    ) -> [UInt8] {
        guard planes.width > 0, planes.height > 0, planes.bytesPerLine > 0 else {
            return []
        }

        let activePlanes: [ESCP2ColorPlane] = (colorMode == .gray) ? [.black] : colorPlaneOrder
        let bpl = planes.bytesPerLine
        let stepY = max(1, baseUnit / max(1, dpiY))
        let maxLines = max(1, maxBandLines)

        var output: [UInt8] = []
        var currentY = 0
        var y = 0

        while y < planes.height {
            let rowStart = y * bpl

            // Check if any active plane has ink on row `y`
            var anyInk = false
            for plane in activePlanes {
                let data = planes.planeBytes(for: plane)
                if rowHasInk(data, rowStart: rowStart, bytesPerLine: bpl) {
                    anyInk = true
                    break
                }
            }

            if !anyInk {
                y += 1
                continue
            }

            // Advance vertically from currentY to y (in base units)
            if y > currentY {
                let advanceUnits = UInt32((y - currentY) * stepY)
                output.append(contentsOf: ESCP2Commands.advanceVertical(units: advanceUnits))
                currentY = y
            }

            // Group contiguous non-empty lines up to `maxLines`
            var bandLines = 1
            while bandLines < maxLines && (y + bandLines) < planes.height {
                let nextRowStart = (y + bandLines) * bpl
                var nextHasInk = false
                for plane in activePlanes {
                    let data = planes.planeBytes(for: plane)
                    if rowHasInk(data, rowStart: nextRowStart, bytesPerLine: bpl) {
                        nextHasInk = true
                        break
                    }
                }
                if !nextHasInk { break }
                bandLines += 1
            }

            // Emit each active plane that has ink in [y, y + bandLines)
            for plane in activePlanes {
                let data = planes.planeBytes(for: plane)
                let bandStart = y * bpl
                let bandEnd = (y + bandLines) * bpl
                guard bandEnd <= data.count else { continue }

                var planeHasInk = false
                for idx in bandStart..<bandEnd {
                    if data[idx] != 0 {
                        planeHasInk = true
                        break
                    }
                }
                guard planeHasInk else { continue }

                let payload: [UInt8]
                switch compression {
                case .none:
                    payload = Array(data[bandStart..<bandEnd])
                case .packBits:
                    // Encode each raster line independently per Epson ESC/P2 spec
                    var encoded: [UInt8] = []
                    for line in 0..<bandLines {
                        let ls = (y + line) * bpl
                        let le = ls + bpl
                        encoded.append(contentsOf: PackBitsRLE.encode(Array(data[ls..<le])))
                    }
                    payload = encoded
                }

                output.append(contentsOf: ESCP2Commands.setAbsoluteHorizontal(units: 0))
                output.append(contentsOf: ESCP2Commands.rasterBand(
                    plane: plane,
                    compression: compression,
                    bitsPerPixel: bitsPerPixel,
                    bytesPerLine: UInt16(bpl),
                    lineCount: UInt16(bandLines),
                    data: payload
                ))
            }

            y += bandLines
        }

        // Advance remaining height to stay synchronized with page coordinates
        if planes.height > currentY {
            // Avoid an unnecessary giant advance if not needed; form feed ejects the page.
        }

        return output
    }
}
