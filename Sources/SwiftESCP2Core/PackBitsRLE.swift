/// Errors produced when decoding invalid TIFF PackBits / Epson ESC/P2 RLE streams.
public enum PackBitsError: Error, Sendable, Equatable {
    case truncatedLiteral(expected: Int, available: Int)
    case truncatedRepeat
    case outputOverflow(expected: Int, decoded: Int)
}

/// TIFF PackBits / Epson ESC/P2 compression=1 encoder and decoder.
///
/// Control byte `c` (signed `Int8`):
/// - `0...127`: literal copy of the next `c + 1` bytes (1...128 bytes)
/// - `-127...-1` (`0x81...0xFF`): repeat the next single byte `1 - c` times (2...128 bytes)
/// - `-128` (`0x80`): no-op (skipped on decode, never emitted on encode)
public enum PackBitsRLE: Sendable {
    private static let maxChunk = 128

    /// Encodes raw bytes using TIFF PackBits RLE.
    public static func encode(_ bytes: [UInt8]) -> [UInt8] {
        guard !bytes.isEmpty else { return [] }

        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)

        var i = 0
        let n = bytes.count

        while i < n {
            // Measure identical run starting at i (capped at 128)
            var runLength = 1
            while i + runLength < n && runLength < maxChunk && bytes[i + runLength] == bytes[i] {
                runLength += 1
            }

            if runLength >= 2 {
                // Emit repeat run: control = 1 - runLength (in -127...-1)
                let control = Int8(1 - runLength)
                output.append(UInt8(bitPattern: control))
                output.append(bytes[i])
                i += runLength
            } else {
                // Gather literal run until we hit a repeat of >= 2 bytes or reach 128 bytes
                let literalStart = i
                i += 1
                while i < n && (i - literalStart) < maxChunk {
                    if i + 1 < n && bytes[i] == bytes[i + 1] {
                        // Stop before a repeat run so it can be encoded compactly
                        break
                    }
                    i += 1
                }
                let literalLength = i - literalStart
                output.append(UInt8(literalLength - 1))
                output.append(contentsOf: bytes[literalStart..<i])
            }
        }

        return output
    }

    /// Decodes a TIFF PackBits RLE stream.
    /// If `expectedCount` is non-nil, decoding fails if the output exceeds `expectedCount`.
    public static func decode(_ bytes: [UInt8], expectedCount: Int? = nil) throws -> [UInt8] {
        var output: [UInt8] = []
        if let expectedCount {
            output.reserveCapacity(expectedCount)
        } else {
            output.reserveCapacity(bytes.count)
        }

        var i = 0
        let n = bytes.count

        while i < n {
            let header = Int8(bitPattern: bytes[i])
            i += 1

            if header >= 0 {
                let count = Int(header) + 1
                guard i + count <= n else {
                    throw PackBitsError.truncatedLiteral(expected: count, available: n - i)
                }
                if let expectedCount, output.count + count > expectedCount {
                    throw PackBitsError.outputOverflow(expected: expectedCount, decoded: output.count + count)
                }
                output.append(contentsOf: bytes[i..<(i + count)])
                i += count
            } else if header == -128 {
                // No-op per TIFF PackBits spec
                continue
            } else {
                let count = 1 - Int(header)
                guard i < n else {
                    throw PackBitsError.truncatedRepeat
                }
                if let expectedCount, output.count + count > expectedCount {
                    throw PackBitsError.outputOverflow(expected: expectedCount, decoded: output.count + count)
                }
                let value = bytes[i]
                i += 1
                output.append(contentsOf: repeatElement(value, count: count))
            }
        }

        return output
    }
}
