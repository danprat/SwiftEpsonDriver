import Foundation

public struct HeadGeometry: Sendable, Equatable {
    public let blackNozzles: Int
    public let colorNozzlesPerChannel: Int
    public let nozzlePitchDPI: Int
    public let channels: Int

    public init(
        blackNozzles: Int,
        colorNozzlesPerChannel: Int,
        nozzlePitchDPI: Int,
        channels: Int
    ) {
        self.blackNozzles = blackNozzles
        self.colorNozzlesPerChannel = colorNozzlesPerChannel
        self.nozzlePitchDPI = nozzlePitchDPI
        self.channels = channels
    }
}

public struct PaperSizeSpec: Sendable, Equatable {
    public let name: String
    public let widthPoints: Double
    public let heightPoints: Double
    public let widthAt360DPI: Int
    public let heightAt360DPI: Int

    public init(
        name: String,
        widthPoints: Double,
        heightPoints: Double,
        widthAt360DPI: Int,
        heightAt360DPI: Int
    ) {
        self.name = name
        self.widthPoints = widthPoints
        self.heightPoints = heightPoints
        self.widthAt360DPI = widthAt360DPI
        self.heightAt360DPI = heightAt360DPI
    }

    public static let a4 = PaperSizeSpec(
        name: "A4",
        widthPoints: 595.28,
        heightPoints: 841.89,
        widthAt360DPI: 2976,
        heightAt360DPI: 4209
    )

    public static let folio = PaperSizeSpec(
        name: "Folio",
        widthPoints: 609.45,
        heightPoints: 935.43,
        widthAt360DPI: 3047,
        heightAt360DPI: 4677
    )

    public static let a5 = PaperSizeSpec(
        name: "A5",
        widthPoints: 419.53,
        heightPoints: 595.28,
        widthAt360DPI: 2098,
        heightAt360DPI: 2976
    )

    public static let photo4R = PaperSizeSpec(
        name: "4x6",
        widthPoints: 288.0,
        heightPoints: 432.0,
        widthAt360DPI: 1440,
        heightAt360DPI: 2160
    )

    public static let letter = PaperSizeSpec(
        name: "Letter",
        widthPoints: 612.0,
        heightPoints: 792.0,
        widthAt360DPI: 3060,
        heightAt360DPI: 3960
    )

    public static let legal = PaperSizeSpec(
        name: "Legal",
        widthPoints: 612.0,
        heightPoints: 1008.0,
        widthAt360DPI: 3060,
        heightAt360DPI: 5040
    )

    public static let all: [PaperSizeSpec] = [.a4, .folio, .a5, .photo4R, .letter, .legal]

    public static func named(_ name: String) -> PaperSizeSpec? {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "a4", "iso_a4": return .a4
        case "folio", "f4", "f4/folio", "215x330mm": return .folio
        case "a5", "iso_a5": return .a5
        case "4x6", "4r", "photo4r", "photo4x6", "w288h432", "na_index-4x6": return .photo4R
        case "letter", "na_letter", "na_letter_8.5x11in": return .letter
        case "legal", "na_legal", "na_legal_8.5x14in": return .legal
        default: return nil
        }
    }
}

public struct PrinterProfile: Sendable, Equatable {
    public let id: String
    public let manufacturer: String
    public let modelName: String
    public let displayName: String
    public let ieee1284Commands: [String]
    public let supportedResolutions: [(x: Int, y: Int)]
    public let baseResolution: Int
    public let headGeometry: HeadGeometry
    public let marginPoints: Double
    public let maxMediaWidthPoints: Double
    public let maxMediaHeightPoints: Double
    public let bitsPerPixel: Int
    public let supportsMicroweave: Bool
    public let supportsRemoteMode: Bool
    public let supportsBidirectional: Bool

    public init(
        id: String,
        manufacturer: String,
        modelName: String,
        displayName: String,
        ieee1284Commands: [String],
        supportedResolutions: [(x: Int, y: Int)],
        baseResolution: Int,
        headGeometry: HeadGeometry,
        marginPoints: Double,
        maxMediaWidthPoints: Double,
        maxMediaHeightPoints: Double,
        bitsPerPixel: Int = 1,
        supportsMicroweave: Bool = true,
        supportsRemoteMode: Bool = true,
        supportsBidirectional: Bool = true
    ) {
        self.id = id
        self.manufacturer = manufacturer
        self.modelName = modelName
        self.displayName = displayName
        self.ieee1284Commands = ieee1284Commands
        self.supportedResolutions = supportedResolutions
        self.baseResolution = baseResolution
        self.headGeometry = headGeometry
        self.marginPoints = marginPoints
        self.maxMediaWidthPoints = maxMediaWidthPoints
        self.maxMediaHeightPoints = maxMediaHeightPoints
        self.bitsPerPixel = bitsPerPixel
        self.supportsMicroweave = supportsMicroweave
        self.supportsRemoteMode = supportsRemoteMode
        self.supportsBidirectional = supportsBidirectional
    }

    public static func == (lhs: PrinterProfile, rhs: PrinterProfile) -> Bool {
        guard lhs.supportedResolutions.count == rhs.supportedResolutions.count else { return false }
        for (a, b) in zip(lhs.supportedResolutions, rhs.supportedResolutions) {
            if a.x != b.x || a.y != b.y { return false }
        }
        return lhs.id == rhs.id
            && lhs.manufacturer == rhs.manufacturer
            && lhs.modelName == rhs.modelName
            && lhs.displayName == rhs.displayName
            && lhs.ieee1284Commands == rhs.ieee1284Commands
            && lhs.baseResolution == rhs.baseResolution
            && lhs.headGeometry == rhs.headGeometry
            && lhs.marginPoints == rhs.marginPoints
            && lhs.maxMediaWidthPoints == rhs.maxMediaWidthPoints
            && lhs.maxMediaHeightPoints == rhs.maxMediaHeightPoints
            && lhs.bitsPerPixel == rhs.bitsPerPixel
            && lhs.supportsMicroweave == rhs.supportsMicroweave
            && lhs.supportsRemoteMode == rhs.supportsRemoteMode
            && lhs.supportsBidirectional == rhs.supportsBidirectional
    }

    /// Epson L120 Series profile derived from hardware IEEE-1284 ID and macOS reference bundles.
    public static let epsonL120 = PrinterProfile(
        id: "epson-l120",
        manufacturer: "EPSON",
        modelName: "L120 Series",
        displayName: "EPSON L120 Series (Swift)",
        ieee1284Commands: ["ESCPL2", "BDC", "D4", "D4PX", "END4"],
        supportedResolutions: [(x: 360, y: 360), (x: 720, y: 720)],
        baseResolution: 360,
        headGeometry: HeadGeometry(
            blackNozzles: 180,
            colorNozzlesPerChannel: 59,
            nozzlePitchDPI: 180,
            channels: 4
        ),
        marginPoints: 8.40,
        maxMediaWidthPoints: 612.20,
        maxMediaHeightPoints: 3402.00,
        bitsPerPixel: 2,
        supportsMicroweave: true,
        supportsRemoteMode: true,
        supportsBidirectional: true
    )
}

public enum PrinterProfileRegistry: Sendable {
    public static let all: [PrinterProfile] = [.epsonL120]

    public static let defaultProfile: PrinterProfile = .epsonL120

    public static func profile(id: String) -> PrinterProfile? {
        let needle = id.lowercased()
        return all.first {
            $0.id.lowercased() == needle || $0.modelName.lowercased() == needle
        }
    }
}
