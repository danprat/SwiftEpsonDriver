import CUSBProbe
import Foundation

/// Decoded USB Printer Class `GET_PORT_STATUS` byte flags (USB Printer Class 1.1 section 4.2.2).
public struct USBPortStatusFlags: Sendable, Equatable {
    public let rawByte: UInt8
    public let isPaperEmpty: Bool
    public let isOnlineSelected: Bool
    public let hasNoError: Bool

    public var hasHardwareError: Bool { !hasNoError }

    public init(rawByte: UInt8, isPaperEmpty: Bool, isOnlineSelected: Bool, hasNoError: Bool) {
        self.rawByte = rawByte
        self.isPaperEmpty = isPaperEmpty
        self.isOnlineSelected = isOnlineSelected
        self.hasNoError = hasNoError
    }
}

/// Result data from a read-only idle hardware probe against the connected Epson USB printer.
public struct USBHardwareStatus: Sendable, Equatable {
    public let deviceName: String
    public let ieee1284DeviceID: String?
    public let portStatus: USBPortStatusFlags?
    public let probedAt: Date
    public let notes: [String]

    public init(
        deviceName: String,
        ieee1284DeviceID: String?,
        portStatus: USBPortStatusFlags?,
        probedAt: Date = Date(),
        notes: [String] = []
    ) {
        self.deviceName = deviceName
        self.ieee1284DeviceID = ieee1284DeviceID
        self.portStatus = portStatus
        self.probedAt = probedAt
        self.notes = notes
    }
}

/// Outcome of an idle-only USB hardware probe.
public enum USBHardwareProbeResult: Sendable, Equatable {
    case available(USBHardwareStatus)
    case skippedBusy(String)
    case disconnected
    case unavailable(String)
}

/// Idle-only read-only USB Printer Class control request probe (`GET_DEVICE_ID` and `GET_PORT_STATUS`).
public enum USBBidirectionalProbe: Sendable {
    /// Decodes the standard 1-byte USB Printer Class port status register.
    /// Bit 5 (`0x20`): Paper Empty, Bit 4 (`0x10`): Selected/Online, Bit 3 (`0x08`): Not Error.
    public static func decodePortStatus(_ byte: UInt8) -> USBPortStatusFlags {
        USBPortStatusFlags(
            rawByte: byte,
            isPaperEmpty: (byte & 0x20) != 0,
            isOnlineSelected: (byte & 0x10) != 0,
            hasNoError: (byte & 0x08) != 0
        )
    }

    /// Probes the Epson USB device only when no CUPS print job is currently active.
    public static func probeIfIdle(queues: [CUPSQueueInfo]? = nil) -> USBHardwareProbeResult {
        let currentQueues = queues ?? CUPSQueueService.listEpsonQueues()
        if let busyQueue = currentQueues.first(where: { $0.state == .printing || !$0.activeJobs.isEmpty }) {
            return .skippedBusy("Queue '\(busyQueue.name)' is busy with an active job. Probe skipped to avoid USB contention.")
        }

        let devices = USBPrinterDiscovery.discoverEpsonPrinters()
        guard let device = devices.first else {
            return .disconnected
        }

        let raw = swiftepson_usb_probe_epson(device.vendorID, device.productID)
        if raw.found == 0 {
            return .disconnected
        }

        var deviceIDString: String?
        if raw.device_id_status == 0 {
            var copy = raw.device_id
            let decoded = withUnsafePointer(to: &copy) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: 1024) {
                    String(cString: $0)
                }
            }.trimmingCharacters(in: .whitespacesAndNewlines)
            if !decoded.isEmpty {
                deviceIDString = decoded
            }
        }

        var portFlags: USBPortStatusFlags?
        if raw.port_status_status == 0 {
            portFlags = decodePortStatus(raw.port_status_byte)
        }

        if deviceIDString == nil && portFlags == nil {
            let reason = String(
                format: "USB control transfer unavailable (open=0x%08X, id=0x%08X, status=0x%08X). macOS USB printer driver may hold exclusive access.",
                UInt32(bitPattern: raw.open_status),
                UInt32(bitPattern: raw.device_id_status),
                UInt32(bitPattern: raw.port_status_status)
            )
            return .unavailable(reason)
        }

        var notes: [String] = []
        if deviceIDString == nil {
            notes.append(String(format: "GET_DEVICE_ID returned 0x%08X.", UInt32(bitPattern: raw.device_id_status)))
        }
        if portFlags == nil {
            notes.append(String(format: "GET_PORT_STATUS returned 0x%08X.", UInt32(bitPattern: raw.port_status_status)))
        }

        return .available(USBHardwareStatus(
            deviceName: device.displayName,
            ieee1284DeviceID: deviceIDString,
            portStatus: portFlags,
            probedAt: Date(),
            notes: notes
        ))
    }
}
