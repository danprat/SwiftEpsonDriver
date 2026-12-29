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

    /// Expands each 4-bit MSB-first nibble to 8 bits (4 x 2-bit large droplets: `1` -> `0b11`, `0` -> `0b00`).
    private static let nibbleTo2BitLarge: [UInt8] = [
        0x00, 0x03, 0x0C, 0x0F,
        0x30, 0x33, 0x3C, 0x3F,
        0xC0, 0xC3, 0xCC, 0xCF,
        0xF0, 0xF3, 0xFC, 0xFF
    ]

    /// Expands a 1-bit MSB-first packed row into 2-bit MSB-first packed bytes (`b * 2` bytes).
    private static func expand1BitRowTo2Bit(_ row: ArraySlice<UInt8>) -> [UInt8] {
        var expanded: [UInt8] = []
        expanded.reserveCapacity(row.count * 2)
        for b in row {
            expanded.append(nibbleTo2BitLarge[Int(b >> 4)])
            expanded.append(nibbleTo2BitLarge[Int(b & 0x0F)])
        }
        return expanded
    }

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
    /// When `activeNozzles` is provided, emits interleaved multi-nozzle SoftWeave bands padded to `minNozzles`.
    public static func emitPage(
        planes: CMYKPlanes,
        colorMode: ColorMode,
        dpiX: Int,
        dpiY: Int,
        baseUnit: Int,
        compression: ESCP2Compression = .packBits,
        maxBandLines: Int = 1,
        bitsPerPixel: UInt8 = 2,
        activeNozzles: Int? = nil,
        minNozzles: Int? = nil,
        nozzlePitchDPI: Int = 180
    ) -> [UInt8] {
        guard planes.width > 0, planes.height > 0, planes.bytesPerLine > 0 else {
            return []
        }

        let activePlanes: [ESCP2ColorPlane] = (colorMode == .gray) ? [.black] : colorPlaneOrder
        let bpl = planes.bytesPerLine
        let stepY = max(1, baseUnit / max(1, dpiY))
        let outBPL = (bitsPerPixel == 2) ? (bpl * 2) : bpl

        var output: [UInt8] = []
        var currentY = 0

        if let requestedNozzles = activeNozzles {
            let headNozzles = max(1, requestedNozzles)
            let nozzleSeparation = max(1, dpiY / max(1, nozzlePitchDPI))
            let bandLineCount = max(headNozzles, minNozzles ?? headNozzles)
            let zeroRow = [UInt8](repeating: 0, count: outBPL)
            let zeroRowCompressed = PackBitsRLE.encode(zeroRow)

            var blockY = 0
            while blockY < planes.height {
                // Skip leading blank rows before starting a new multi-nozzle block
                while blockY < planes.height {
                    let rowStart = blockY * bpl
                    var anyInk = false
                    for plane in activePlanes {
                        if rowHasInk(planes.planeBytes(for: plane), rowStart: rowStart, bytesPerLine: bpl) {
                            anyInk = true
                            break
                        }
                    }
                    if anyInk { break }
                    blockY += 1
                }
                guard blockY < planes.height else { break }

                for subPass in 0..<nozzleSeparation {
                    let passStartY = blockY + subPass
                    guard passStartY < planes.height else { break }

                    // Find active planes that have ink on at least one nozzle row in this pass
                    var planesWithInk: [ESCP2ColorPlane] = []
                    for plane in activePlanes {
                        let data = planes.planeBytes(for: plane)
                        var hasInk = false
                        for k in 0..<headNozzles {
                            let rowY = passStartY + k * nozzleSeparation
                            if rowY >= planes.height { break }
                            if rowHasInk(data, rowStart: rowY * bpl, bytesPerLine: bpl) {
                                hasInk = true
                                break
                            }
                        }
                        if hasInk {
                            planesWithInk.append(plane)
                        }
                    }
                    guard !planesWithInk.isEmpty else { continue }

                    if passStartY > currentY {
                        let advanceUnits = UInt32((passStartY - currentY) * stepY)
                        output.append(contentsOf: ESCP2Commands.advanceVertical(units: advanceUnits))
                        currentY = passStartY
                    }

                    for plane in planesWithInk {
                        let data = planes.planeBytes(for: plane)
                        var payload: [UInt8] = []
                        payload.reserveCapacity(bandLineCount * (compression == .packBits ? max(4, outBPL / 2) : outBPL))

                        for k in 0..<bandLineCount {
                            let rowY = passStartY + k * nozzleSeparation
                            let isValidImageRow = (k < headNozzles) && (rowY < planes.height)
                            if isValidImageRow {
                                let ls = rowY * bpl
                                let le = ls + bpl
                                let rowBytes = (bitsPerPixel == 2) ? expand1BitRowTo2Bit(data[ls..<le]) : Array(data[ls..<le])
                                switch compression {
                                case .none:
                                    payload.append(contentsOf: rowBytes)
                                case .packBits:
                                    payload.append(contentsOf: PackBitsRLE.encode(rowBytes))
                                }
                            } else {
                                switch compression {
                                case .none:
                                    payload.append(contentsOf: zeroRow)
                                case .packBits:
                                    payload.append(contentsOf: zeroRowCompressed)
                                }
                            }
                        }

                        output.append(contentsOf: ESCP2Commands.setAbsoluteHorizontal(units: 0))
                        output.append(contentsOf: ESCP2Commands.rasterBand(
                            plane: plane,
                            compression: compression,
                            bitsPerPixel: bitsPerPixel,
                            bytesPerLine: UInt16(outBPL),
                            lineCount: UInt16(bandLineCount),
                            data: payload
                        ))
                        output.append(contentsOf: ESCP2Commands.carriageReturn())
                    }
                }

                blockY += headNozzles * nozzleSeparation
            }

            return output
        }

        let maxLines = max(1, maxBandLines)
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
                    if bitsPerPixel == 2 {
                        var expanded: [UInt8] = []
                        expanded.reserveCapacity(outBPL * bandLines)
                        for line in 0..<bandLines {
                            let ls = (y + line) * bpl
                            let le = ls + bpl
                            expanded.append(contentsOf: expand1BitRowTo2Bit(data[ls..<le]))
                        }
                        payload = expanded
                    } else {
                        payload = Array(data[bandStart..<bandEnd])
                    }
                case .packBits:
                    // Encode each raster line independently per Epson ESC/P2 spec
                    var encoded: [UInt8] = []
                    for line in 0..<bandLines {
                        let ls = (y + line) * bpl
                        let le = ls + bpl
                        let rowBytes = (bitsPerPixel == 2) ? expand1BitRowTo2Bit(data[ls..<le]) : Array(data[ls..<le])
                        encoded.append(contentsOf: PackBitsRLE.encode(rowBytes))
                    }
                    payload = encoded
                }

                output.append(contentsOf: ESCP2Commands.setAbsoluteHorizontal(units: 0))
                output.append(contentsOf: ESCP2Commands.rasterBand(
                    plane: plane,
                    compression: compression,
                    bitsPerPixel: bitsPerPixel,
                    bytesPerLine: UInt16(outBPL),
                    lineCount: UInt16(bandLines),
                    data: payload
                ))
                output.append(contentsOf: ESCP2Commands.carriageReturn())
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
