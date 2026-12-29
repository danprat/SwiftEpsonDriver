import Foundation

/// Aggregated statistics for a single color plane parsed from `ESC i` bands.
public struct InspectionBandStat: Sendable, Equatable {
    public var plane: ESCP2ColorPlane
    public var bands: Int
    public var lines: Int
    public var dots: Int
    public var rawBytes: Int
    public var compressedBytes: Int

    public init(
        plane: ESCP2ColorPlane,
        bands: Int = 0,
        lines: Int = 0,
        dots: Int = 0,
        rawBytes: Int = 0,
        compressedBytes: Int = 0
    ) {
        self.plane = plane
        self.bands = bands
        self.lines = lines
        self.dots = dots
        self.rawBytes = rawBytes
        self.compressedBytes = compressedBytes
    }
}

/// Structural validation report returned by `ESCP2Inspector.inspect(_:)`.
public struct InspectionReport: Sendable, Equatable {
    public var totalBytes: Int
    public var hasEJLHeader: Bool
    public var hasGraphicsMode: Bool
    public var hasReset: Bool
    public var hasJobEnd: Bool
    public var pageCount: Int
    public var dpiX: Int?
    public var dpiY: Int?
    public var isMonochromeMode: Bool?
    public var commands: [String]
    public var remoteCommands: [String]
    public var planeStats: [ESCP2ColorPlane: InspectionBandStat]
    public var errors: [String]
    public var warnings: [String]

    public var isValid: Bool {
        errors.isEmpty
    }

    public func totalDots(for plane: ESCP2ColorPlane) -> Int {
        planeStats[plane]?.dots ?? 0
    }

    public var totalDotsAllPlanes: Int {
        ESCP2ColorPlane.allCases.reduce(0) { $0 + totalDots(for: $1) }
    }

    public init(
        totalBytes: Int = 0,
        hasEJLHeader: Bool = false,
        hasGraphicsMode: Bool = false,
        hasReset: Bool = false,
        hasJobEnd: Bool = false,
        pageCount: Int = 0,
        dpiX: Int? = nil,
        dpiY: Int? = nil,
        isMonochromeMode: Bool? = nil,
        commands: [String] = [],
        remoteCommands: [String] = [],
        planeStats: [ESCP2ColorPlane: InspectionBandStat] = [:],
        errors: [String] = [],
        warnings: [String] = []
    ) {
        self.totalBytes = totalBytes
        self.hasEJLHeader = hasEJLHeader
        self.hasGraphicsMode = hasGraphicsMode
        self.hasReset = hasReset
        self.hasJobEnd = hasJobEnd
        self.pageCount = pageCount
        self.dpiX = dpiX
        self.dpiY = dpiY
        self.isMonochromeMode = isMonochromeMode
        self.commands = commands
        self.remoteCommands = remoteCommands
        self.planeStats = planeStats
        self.errors = errors
        self.warnings = warnings
    }

    /// Formats a human-readable report suitable for CLI output.
    public func summary(verbose: Bool = false) -> String {
        var lines: [String] = []
        lines.append("ESCP2 Inspection Report")
        lines.append("  Verdict:       \(isValid ? "PASS" : "FAIL")")
        lines.append("  Total Bytes:   \(totalBytes)")
        lines.append("  EJL Header:    \(hasEJLHeader ? "yes" : "no")")
        lines.append("  Reset (ESC @): \(hasReset ? "yes" : "no")")
        lines.append("  Graphics Mode: \(hasGraphicsMode ? "yes" : "no")")
        if let dx = dpiX, let dy = dpiY {
            lines.append("  Resolution:    \(dx)x\(dy) dpi")
        }
        if let mono = isMonochromeMode {
            lines.append("  Color Mode:    \(mono ? "Monochrome (Gray)" : "Color (CMYK)")")
        }
        lines.append("  Pages (FF):    \(pageCount)")
        lines.append("  Remote Cmds:   \(remoteCommands.isEmpty ? "none" : remoteCommands.joined(separator: ", "))")
        lines.append("  Plane Stats:")
        for plane in ESCP2ColorPlane.allCases {
            if let stat = planeStats[plane] {
                lines.append("    \(plane.name): bands=\(stat.bands) lines=\(stat.lines) dots=\(stat.dots) raw=\(stat.rawBytes)B comp=\(stat.compressedBytes)B")
            } else {
                lines.append("    \(plane.name): bands=0 lines=0 dots=0")
            }
        }
        if !warnings.isEmpty {
            lines.append("  Warnings:")
            for w in warnings { lines.append("    - \(w)") }
        }
        if !errors.isEmpty {
            lines.append("  Errors:")
            for e in errors { lines.append("    - \(e)") }
        }
        if verbose {
            lines.append("  Command Stream (\(commands.count) items):")
            for cmd in commands.prefix(200) {
                lines.append("    \(cmd)")
            }
            if commands.count > 200 {
                lines.append("    ... (\(commands.count - 200) more)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Byte-level decoder and structural validator for Epson ESC/P2 streams.
public enum ESCP2Inspector: Sendable {
    @inline(__always)
    private static func readU16LE(_ data: [UInt8], at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    @inline(__always)
    private static func readU32LE(_ data: [UInt8], at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    /// Decodes a PackBits-compressed ESC i band buffer byte-by-byte until `expectedBytes` decoded bytes are reached.
    /// Returns `(decoded, bytesConsumed)`.
    private static func decodePackBitsExact(
        _ data: [UInt8],
        startingAt start: Int,
        expectedBytes: Int
    ) throws -> (decoded: [UInt8], consumed: Int) {
        var decoded: [UInt8] = []
        decoded.reserveCapacity(expectedBytes)

        var i = start
        let n = data.count

        while decoded.count < expectedBytes {
            guard i < n else {
                throw PackBitsError.truncatedLiteral(expected: expectedBytes - decoded.count, available: 0)
            }
            let header = Int8(bitPattern: data[i])
            i += 1

            if header >= 0 {
                let count = Int(header) + 1
                guard i + count <= n else {
                    throw PackBitsError.truncatedLiteral(expected: count, available: n - i)
                }
                guard decoded.count + count <= expectedBytes else {
                    throw PackBitsError.outputOverflow(expected: expectedBytes, decoded: decoded.count + count)
                }
                decoded.append(contentsOf: data[i..<(i + count)])
                i += count
            } else if header == -128 {
                continue
            } else {
                let count = 1 - Int(header)
                guard i < n else {
                    throw PackBitsError.truncatedRepeat
                }
                guard decoded.count + count <= expectedBytes else {
                    throw PackBitsError.outputOverflow(expected: expectedBytes, decoded: decoded.count + count)
                }
                let val = data[i]
                i += 1
                decoded.append(contentsOf: repeatElement(val, count: count))
            }
        }

        return (decoded, i - start)
    }

    /// Parses and validates an ESC/P2 byte stream.
    public static func inspect(_ data: [UInt8]) -> InspectionReport {
        var report = InspectionReport(totalBytes: data.count)
        guard !data.isEmpty else {
            report.errors.append("Empty stream")
            return report
        }

        var i = 0
        let n = data.count

        // Check EJL exit packet mode header
        let ejl = EJLProtocol.exitPacketModeBytes
        if n >= ejl.count && Array(data[0..<ejl.count]) == ejl {
            report.hasEJLHeader = true
            report.commands.append("EJL 1284.4 exit packet mode")
            i = ejl.count
        } else {
            report.warnings.append("Missing EJL 1284.4 exit-packet-mode header at stream start")
        }

        var lastCommandWasReset = false

        while i < n {
            let b = data[i]

            if b == 0x00 || b == 0x0D {
                // Flush / padding NUL or CR band terminator
                i += 1
                continue
            }

            if b == 0x0C {
                report.pageCount += 1
                report.commands.append("FF (page \(report.pageCount))")
                lastCommandWasReset = false
                i += 1
                continue
            }

            guard b == 0x1B else {
                report.errors.append(String(format: "Unexpected byte 0x%02X at offset %d", b, i))
                break
            }

            guard i + 1 < n else {
                report.errors.append("Truncated ESC sequence at offset \(i)")
                break
            }

            let next = data[i + 1]

            // ESC @ (reset)
            if next == 0x40 {
                report.hasReset = true
                report.commands.append("ESC @")
                lastCommandWasReset = true
                i += 2
                continue
            }

            // ESC U <dir>
            if next == 0x55 {
                guard i + 2 < n else {
                    report.errors.append("Truncated ESC U at offset \(i)")
                    break
                }
                let dir = data[i + 2]
                report.commands.append("ESC U \(dir == 0 ? "bi" : "uni")")
                lastCommandWasReset = false
                i += 3
                continue
            }

            // ESC i <color> <comp> <bits> <bytes_lo> <bytes_hi> <lines_lo> <lines_hi> <data>
            if next == 0x69 {
                guard i + 9 <= n else {
                    report.errors.append("Truncated ESC i header at offset \(i)")
                    break
                }
                let colorByte = data[i + 2]
                let compByte = data[i + 3]
                let bitsByte = data[i + 4]
                let bytesPerLine = Int(readU16LE(data, at: i + 5))
                let lineCount = Int(readU16LE(data, at: i + 7))
                let expectedBytes = bytesPerLine * lineCount

                guard let plane = ESCP2ColorPlane(rawValue: colorByte) else {
                    report.errors.append(String(format: "Unknown ESC i color plane 0x%02X at offset %d", colorByte, i))
                    break
                }

                let dataStart = i + 9
                let decoded: [UInt8]
                let consumed: Int

                if compByte == ESCP2Compression.none.rawValue {
                    guard dataStart + expectedBytes <= n else {
                        report.errors.append("Truncated uncompressed ESC i data at offset \(dataStart)")
                        break
                    }
                    decoded = Array(data[dataStart..<(dataStart + expectedBytes)])
                    consumed = expectedBytes
                } else if compByte == ESCP2Compression.packBits.rawValue {
                    do {
                        let result = try decodePackBitsExact(data, startingAt: dataStart, expectedBytes: expectedBytes)
                        decoded = result.decoded
                        consumed = result.consumed
                    } catch {
                        report.errors.append("Invalid PackBits RLE in ESC i band at offset \(dataStart): \(error)")
                        break
                    }
                } else {
                    report.errors.append(String(format: "Unsupported ESC i compression 0x%02X at offset %d", compByte, i))
                    break
                }

                let dots: Int
                if bitsByte == 2 {
                    dots = decoded.reduce(0) { sum, byte in
                        var count = 0
                        if (byte & 0xC0) != 0 { count += 1 }
                        if (byte & 0x30) != 0 { count += 1 }
                        if (byte & 0x0C) != 0 { count += 1 }
                        if (byte & 0x03) != 0 { count += 1 }
                        return sum + count
                    }
                } else {
                    dots = decoded.reduce(0) { $0 + $1.nonzeroBitCount }
                }
                var stat = report.planeStats[plane] ?? InspectionBandStat(plane: plane)
                stat.bands += 1
                stat.lines += lineCount
                stat.dots += dots
                stat.rawBytes += expectedBytes
                stat.compressedBytes += consumed
                report.planeStats[plane] = stat

                report.commands.append("ESC i plane=\(plane.name) comp=\(compByte) bpp=\(bitsByte) \(bytesPerLine)x\(lineCount) dots=\(dots)")
                lastCommandWasReset = false
                i = dataStart + consumed
                continue
            }

            // ESC ( <cmd> <len_lo> <len_hi> <payload>
            if next == 0x28 {
                guard i + 5 <= n else {
                    report.errors.append("Truncated ESC ( header at offset \(i)")
                    break
                }
                let cmd = data[i + 2]
                let len = Int(readU16LE(data, at: i + 3))
                let payloadStart = i + 5
                let payloadEnd = payloadStart + len
                guard payloadEnd <= n else {
                    report.errors.append("Truncated ESC ( \(UnicodeScalar(cmd)) payload at offset \(i)")
                    break
                }

                lastCommandWasReset = false

                switch cmd {
                case 0x47: // G - Graphics mode
                    report.hasGraphicsMode = true
                    report.commands.append("ESC ( G")

                case 0x55: // U - Unit
                    if len == 5 {
                        let vUnit = Int(data[payloadStart + 1])
                        let hUnit = Int(data[payloadStart + 2])
                        let base = Int(readU16LE(data, at: payloadStart + 3))
                        if vUnit > 0 && hUnit > 0 {
                            report.dpiX = base / hUnit
                            report.dpiY = base / vUnit
                        }
                        report.commands.append("ESC ( U base=\(base)")
                    } else {
                        report.commands.append("ESC ( U len=\(len)")
                    }

                case 0x4B: // K - Color mode
                    if len >= 2 {
                        let mono = data[payloadStart + 1] == 0x01
                        report.isMonochromeMode = mono
                        report.commands.append("ESC ( K \(mono ? "mono" : "color")")
                    }

                case 0x44: // D - Resolution
                    if len == 4 {
                        let base = Int(readU16LE(data, at: payloadStart))
                        let vDiv = Int(data[payloadStart + 2])
                        let hDiv = Int(data[payloadStart + 3])
                        if vDiv > 0 && hDiv > 0 && report.dpiX == nil && report.dpiY == nil {
                            report.dpiX = base / hDiv
                            report.dpiY = base / vDiv
                        }
                        report.commands.append("ESC ( D \(base)/(\(hDiv)x\(vDiv))")
                    }

                case 0x65: // e - Dot size
                    report.commands.append("ESC ( e")

                case 0x69: // i - Microweave
                    report.commands.append("ESC ( i")

                case 0x43: // C - Page length
                    if len == 4 {
                        let units = readU32LE(data, at: payloadStart)
                        report.commands.append("ESC ( C \(units)")
                    } else {
                        report.commands.append("ESC ( C len=\(len)")
                    }

                case 0x63: // c - Margins
                    report.commands.append("ESC ( c")

                case 0x53: // S - Paper dimensions
                    if len == 8 {
                        let w = readU32LE(data, at: payloadStart)
                        let h = readU32LE(data, at: payloadStart + 4)
                        report.commands.append("ESC ( S \(w)x\(h)")
                    } else {
                        report.commands.append("ESC ( S len=\(len)")
                    }

                case 0x76: // v - Relative vertical advance
                    if len == 4 {
                        let units = readU32LE(data, at: payloadStart)
                        report.commands.append("ESC ( v +\(units)")
                    } else if len == 2 {
                        let units = readU16LE(data, at: payloadStart)
                        report.commands.append("ESC ( v +\(units)")
                    }

                case 0x56: // V - Absolute vertical position
                    if len == 4 {
                        let y = readU32LE(data, at: payloadStart)
                        report.commands.append("ESC ( V \(y)")
                    }

                case 0x24: // $ - Absolute horizontal position
                    if len == 4 {
                        let x = readU32LE(data, at: payloadStart)
                        report.commands.append("ESC ( $ \(x)")
                    }

                case 0x52: // R - Enter Remote Mode
                    let nameBytes = Array(data[payloadStart..<payloadEnd])
                    let label = String(bytes: nameBytes.dropFirst(), encoding: .ascii) ?? ""
                    report.commands.append("ESC ( R \(label)")
                    i = payloadEnd

                    // Parse inner remote mode commands until ESC 00 00 00
                    var closed = false
                    var sawJobEnd = false
                    while i < n {
                        if i + 4 <= n && data[i] == 0x1B && data[i + 1] == 0x00 && data[i + 2] == 0x00 && data[i + 3] == 0x00 {
                            report.commands.append("ESC 00 00 00 (exit remote)")
                            i += 4
                            closed = true
                            break
                        }
                        guard i + 4 <= n else {
                            report.errors.append("Truncated remote command header at offset \(i)")
                            break
                        }
                        let rCode = String(bytes: [data[i], data[i + 1]], encoding: .ascii) ?? "??"
                        let rLen = Int(readU16LE(data, at: i + 2))
                        guard i + 4 + rLen <= n else {
                            report.errors.append("Truncated remote command \(rCode) payload at offset \(i)")
                            break
                        }
                        if rCode == "JE" {
                            sawJobEnd = true
                        }
                        report.remoteCommands.append(rCode)
                        report.commands.append("REMOTE \(rCode) (len=\(rLen))")
                        i += 4 + rLen
                    }
                    if closed && sawJobEnd {
                        lastCommandWasReset = true
                    }
                    if !closed {
                        report.errors.append("Unterminated Remote Mode packet (missing ESC 00 00 00)")
                    }
                    continue

                default:
                    let char = UnicodeScalar(cmd)
                    report.commands.append("ESC ( \(char) len=\(len)")
                }

                i = payloadEnd
                continue
            }

            report.errors.append(String(format: "Unsupported ESC sequence 1B %02X at offset %d", next, i))
            break
        }

        report.hasJobEnd = lastCommandWasReset

        if report.hasGraphicsMode && report.pageCount == 0 {
            report.warnings.append("Graphics mode stream contains no FF page eject")
        }
        if !report.hasReset {
            report.warnings.append("Stream contains no ESC @ reset command")
        }

        return report
    }
}
