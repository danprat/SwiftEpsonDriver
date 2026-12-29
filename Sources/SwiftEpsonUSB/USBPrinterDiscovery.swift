import CoreFoundation
import Foundation
import IOKit
import IOKit.usb

/// A physical Epson USB printer discovered via IOKit.
public struct USBPrinterDevice: Sendable, Equatable, Identifiable {
    public let id: String
    public let vendorID: UInt16
    public let productID: UInt16
    public let vendorName: String
    public let productName: String
    public let serialNumber: String?
    public let locationID: UInt32
    public let isConnected: Bool
    public let usbDeviceURI: String

    public init(
        vendorID: UInt16,
        productID: UInt16,
        vendorName: String,
        productName: String,
        serialNumber: String?,
        locationID: UInt32,
        isConnected: Bool = true
    ) {
        self.vendorID = vendorID
        self.productID = productID
        self.vendorName = vendorName
        self.productName = productName
        self.serialNumber = serialNumber
        self.locationID = locationID
        self.isConnected = isConnected

        let serialKey = serialNumber ?? String(format: "loc-%08X", locationID)
        self.id = String(format: "%04X:%04X:%@", vendorID, productID, serialKey)
        self.usbDeviceURI = Self.buildDeviceURI(
            vendorName: vendorName,
            productName: productName,
            serialNumber: serialNumber
        )
    }

    public var displayName: String {
        let vendorPrefix = vendorName + " "
        if productName.lowercased().hasPrefix(vendorPrefix.lowercased())
            || productName.caseInsensitiveCompare(vendorName) == .orderedSame {
            return productName
        }
        return "\(vendorName) \(productName)"
    }

    public static func normalizedModelName(vendorName: String, productName: String) -> String {
        let trimmedProduct = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        let vendorPrefix = vendorName.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        if trimmedProduct.lowercased().hasPrefix(vendorPrefix.lowercased()) {
            let stripped = String(trimmedProduct.dropFirst(vendorPrefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                return stripped
            }
        }
        return trimmedProduct
    }

    public static func buildDeviceURI(
        vendorName: String,
        productName: String,
        serialNumber: String?
    ) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let modelName = normalizedModelName(vendorName: vendorName, productName: productName)
        let encodedVendor = vendorName.addingPercentEncoding(withAllowedCharacters: allowed) ?? "EPSON"
        let encodedProduct = modelName.addingPercentEncoding(withAllowedCharacters: allowed) ?? "Printer"
        if let serialNumber, !serialNumber.isEmpty {
            let encodedSerial = serialNumber.addingPercentEncoding(withAllowedCharacters: allowed) ?? serialNumber
            return "usb://\(encodedVendor)/\(encodedProduct)?serial=\(encodedSerial)"
        }
        return "usb://\(encodedVendor)/\(encodedProduct)"
    }
}

/// Native IOKit USB discovery for Epson printers (`idVendor == 0x04B8`).
public enum USBPrinterDiscovery: Sendable {
    public static let epsonVendorID: UInt16 = 0x04B8
    public static let l120ProductID: UInt16 = 0x005E

    /// Queries the IORegistry for connected Epson USB devices without claiming or locking the USB interface.
    public static func discoverEpsonPrinters() -> [USBPrinterDevice] {
        guard let matching = IOServiceMatching(kIOUSBDeviceClassName) else {
            return []
        }

        var iterator: io_iterator_t = 0
        // IOServiceGetMatchingServices consumes one reference to `matching`.
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard status == KERN_SUCCESS, iterator != 0 else {
            return []
        }
        defer {
            IOObjectRelease(iterator)
        }

        var devices: [USBPrinterDevice] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            guard let vidNumber = readUInt16Property(kUSBVendorID, from: service),
                  vidNumber == epsonVendorID else {
                continue
            }

            let pidNumber = readUInt16Property(kUSBProductID, from: service) ?? 0
            let vendorName = readStringProperty(kUSBVendorString, from: service) ?? "EPSON"
            let productName = readStringProperty(kUSBProductString, from: service)
                ?? (pidNumber == l120ProductID ? "L120 Series" : String(format: "USB Printer 0x%04X", pidNumber))
            let serialNumber = readStringProperty(kUSBSerialNumberString, from: service)
            let locationID = readUInt32Property("locationID", from: service) ?? 0

            devices.append(USBPrinterDevice(
                vendorID: vidNumber,
                productID: pidNumber,
                vendorName: vendorName,
                productName: productName,
                serialNumber: serialNumber,
                locationID: locationID,
                isConnected: true
            ))
        }

        return devices.sorted { lhs, rhs in
            if lhs.productID != rhs.productID {
                return lhs.productID == l120ProductID
            }
            return lhs.id < rhs.id
        }
    }

    private static func readStringProperty(_ key: String, from service: io_registry_entry_t) -> String? {
        guard let cfRef = IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        ) else {
            return nil
        }
        let value = cfRef.takeRetainedValue()
        guard let string = value as? String else {
            return nil
        }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func readUInt16Property(_ key: String, from service: io_registry_entry_t) -> UInt16? {
        guard let cfRef = IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        ) else {
            return nil
        }
        let value = cfRef.takeRetainedValue()
        guard let number = value as? NSNumber else {
            return nil
        }
        return UInt16(truncatingIfNeeded: number.intValue)
    }

    private static func readUInt32Property(_ key: String, from service: io_registry_entry_t) -> UInt32? {
        guard let cfRef = IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        ) else {
            return nil
        }
        let value = cfRef.takeRetainedValue()
        guard let number = value as? NSNumber else {
            return nil
        }
        return number.uint32Value
    }
}
