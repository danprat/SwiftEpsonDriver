public enum ESCP2ColorPlane: UInt8, Sendable, CaseIterable, Hashable {
    case black = 0x00
    case magenta = 0x01
    case cyan = 0x02
    case yellow = 0x04

    public var name: String {
        switch self {
        case .black: return "K"
        case .magenta: return "M"
        case .cyan: return "C"
        case .yellow: return "Y"
        }
    }
}

public enum ESCP2ColorMode: UInt8, Sendable, Equatable {
    case color = 0x02
    case monochrome = 0x01
}

public enum ESCP2DotSize: UInt8, Sendable, Equatable {
    case defaultAuto = 0x00
    case variableMicro = 0x10
    case variableMicro720 = 0x11
}

public enum ESCP2Compression: UInt8, Sendable, Equatable {
    case none = 0x00
    case packBits = 0x01
}

/// Typed builders for Epson ESC/P2 commands (all multi-byte integers are little-endian).
public enum ESCP2Commands: Sendable {
    public static func uint16LE(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    public static func uint32LE(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ]
    }

    /// `ESC @` (`1B 40`): Initialize/reset printer.
    public static func reset() -> [UInt8] {
        [0x1B, 0x40]
    }

    /// `ESC ( G` (`1B 28 47 01 00 01`): Enter graphics mode.
    public static func enterGraphicsMode() -> [UInt8] {
        [0x1B, 0x28, 0x47, 0x01, 0x00, 0x01]
    }

    /// `ESC ( U` (`1B 28 55 05 00 page v h base_lo base_hi`): Set extended unit.
    public static func setUnit(dpi: Int, pageUnit: UInt8 = 1, verticalUnit: UInt8 = 1, horizontalUnit: UInt8 = 1) -> [UInt8] {
        let clamped = UInt16(max(1, min(dpi, Int(UInt16.max))))
        var bytes: [UInt8] = [0x1B, 0x28, 0x55, 0x05, 0x00, pageUnit, verticalUnit, horizontalUnit]
        bytes.append(contentsOf: uint16LE(clamped))
        return bytes
    }

    /// `ESC ( K` (`1B 28 4B 02 00 00 mode`): Set color (0x02) or monochrome (0x01) mode.
    public static func setColorMode(_ mode: ESCP2ColorMode) -> [UInt8] {
        [0x1B, 0x28, 0x4B, 0x02, 0x00, 0x00, mode.rawValue]
    }

    /// `ESC ( D` (`1B 28 44 04 00 r_lo r_hi v h`): Set raster resolution `r/v` x `r/h` dpi.
    public static func setResolution(baseUnit: Int, verticalDivisor: Int, horizontalDivisor: Int) -> [UInt8] {
        let base = UInt16(max(1, min(baseUnit, Int(UInt16.max))))
        let v = UInt8(max(1, min(verticalDivisor, 255)))
        let h = UInt8(max(1, min(horizontalDivisor, 255)))
        var bytes: [UInt8] = [0x1B, 0x28, 0x44, 0x04, 0x00]
        bytes.append(contentsOf: uint16LE(base))
        bytes.append(v)
        bytes.append(h)
        return bytes
    }

    /// `ESC ( e` (`1B 28 65 02 00 00 dot`): Select dot size.
    public static func setDotSize(_ dotSize: ESCP2DotSize) -> [UInt8] {
        [0x1B, 0x28, 0x65, 0x02, 0x00, 0x00, dotSize.rawValue]
    }

    /// `ESC ( i` (`1B 28 69 01 00 m`): Enable/disable printer microweave.
    public static func setMicroweave(_ enabled: Bool) -> [UInt8] {
        [0x1B, 0x28, 0x69, 0x01, 0x00, enabled ? 0x01 : 0x00]
    }

    /// `ESC U` (`1B 55 dir`): `0x00` bidirectional, `0x01` unidirectional.
    public static func setBidirectional(_ enabled: Bool) -> [UInt8] {
        [0x1B, 0x55, enabled ? 0x00 : 0x01]
    }

    /// `ESC ( C` (`1B 28 43 04 00 len_4B_LE`): Set page length in base units.
    public static func setPageLength(units: UInt32) -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x28, 0x43, 0x04, 0x00]
        bytes.append(contentsOf: uint32LE(units))
        return bytes
    }

    /// `ESC ( c` (`1B 28 63 08 00 top_4B_LE bottom_4B_LE`): Set top & bottom margins in base units.
    public static func setPageMargins(top: UInt32, bottom: UInt32) -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x28, 0x63, 0x08, 0x00]
        bytes.append(contentsOf: uint32LE(top))
        bytes.append(contentsOf: uint32LE(bottom))
        return bytes
    }

    /// `ESC ( S` (`1B 28 53 08 00 w_4B_LE h_4B_LE`): Set paper dimensions in base units.
    public static func setPaperDimensions(width: UInt32, height: UInt32) -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x28, 0x53, 0x08, 0x00]
        bytes.append(contentsOf: uint32LE(width))
        bytes.append(contentsOf: uint32LE(height))
        return bytes
    }

    /// `ESC ( v` (`1B 28 76 04 00 n_4B_LE`): Relative vertical advance in base units.
    public static func advanceVertical(units: UInt32) -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x28, 0x76, 0x04, 0x00]
        bytes.append(contentsOf: uint32LE(units))
        return bytes
    }

    /// `ESC ( V` (`1B 28 56 04 00 y_4B_LE`): Absolute vertical position in base units.
    public static func setAbsoluteVertical(units: UInt32) -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x28, 0x56, 0x04, 0x00]
        bytes.append(contentsOf: uint32LE(units))
        return bytes
    }

    /// `ESC ( $` (`1B 28 24 04 00 x_4B_LE`): Absolute horizontal position in base units.
    public static func setAbsoluteHorizontal(units: UInt32) -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x28, 0x24, 0x04, 0x00]
        bytes.append(contentsOf: uint32LE(units))
        return bytes
    }

    /// `ESC i` (`1B 69 color comp bits bytes_lo bytes_hi lines_lo lines_hi <data>`).
    public static func rasterBand(
        plane: ESCP2ColorPlane,
        compression: ESCP2Compression,
        bitsPerPixel: UInt8,
        bytesPerLine: UInt16,
        lineCount: UInt16,
        data: [UInt8]
    ) -> [UInt8] {
        var bytes: [UInt8] = [0x1B, 0x69, plane.rawValue, compression.rawValue, bitsPerPixel]
        bytes.reserveCapacity(9 + data.count)
        bytes.append(contentsOf: uint16LE(bytesPerLine))
        bytes.append(contentsOf: uint16LE(lineCount))
        bytes.append(contentsOf: data)
        return bytes
    }

    /// `CR` (`0x0D`): Carriage return terminator following each `ESC i` raster band.
    public static func carriageReturn() -> [UInt8] {
        [0x0D]
    }

    /// `FF` (`0x0C`): Form feed / eject current page.
    public static func formFeed() -> [UInt8] {
        [0x0C]
    }
}
