import Foundation

/// Severity level for printer status and CUPS queue alerts.
public enum PrinterAlertSeverity: String, Sendable, Equatable {
    case info
    case warning
    case critical
}

/// Structured alert surfaced in the UI from CUPS state reasons, USB presence, or BDC status packets.
public struct PrinterAlert: Sendable, Equatable, Identifiable {
    public let id: String
    public let severity: PrinterAlertSeverity
    public let title: String
    public let detail: String
    public let reasonCode: String

    public init(
        id: String,
        severity: PrinterAlertSeverity,
        title: String,
        detail: String,
        reasonCode: String
    ) {
        self.id = id
        self.severity = severity
        self.title = title
        self.detail = detail
        self.reasonCode = reasonCode
    }
}

/// High-level printer state decoded from an Epson `BDC ST2` status reply.
public enum BDCPrinterState: String, Sendable, Equatable {
    case idle
    case printing
    case busy
    case error
    case paperOut
    case coverOpen
    case inkLow
    case offline
    case unknown
}

/// Parsed representation of an Epson `BDC ST2` status packet.
public struct BDCStatus: Sendable, Equatable {
    public let state: BDCPrinterState
    public let rawStateCode: UInt8?
    public let errorCode: UInt8?
    public let alerts: [PrinterAlert]
    public let rawDescription: String

    public init(
        state: BDCPrinterState,
        rawStateCode: UInt8?,
        errorCode: UInt8?,
        alerts: [PrinterAlert],
        rawDescription: String
    ) {
        self.state = state
        self.rawStateCode = rawStateCode
        self.errorCode = errorCode
        self.alerts = alerts
        self.rawDescription = rawDescription
    }
}

/// Parser for Epson `BDC ST2` status reply packets.
/// Operates purely on already-captured bytes/strings so it never locks the USB interface while CUPS prints.
public enum BDCStatusParser: Sendable {
    /// Parses a raw binary or ASCII `BDC ST2` response buffer.
    /// Binary ST2 format after header `"@BDC ST2\r\n"` contains a 2-byte little-endian payload length followed by TLV records:
    /// - Tag `0x01`: State code (`0x00` error, `0x02` busy, `0x03` waiting, `0x04` idle, `0x07` cleaning, `0x0A` offline)
    /// - Tag `0x02`: Error code (`0x01` fatal, `0x04` paper jam, `0x06` paper out, `0x05` ink out, `0x10` cover open)
    /// - Tag `0x04`: Warning code (`0x10`–`0x1F` low ink warning)
    public static func parse(data: [UInt8]) -> BDCStatus {
        guard !data.isEmpty else {
            return BDCStatus(
                state: .unknown,
                rawStateCode: nil,
                errorCode: nil,
                alerts: [],
                rawDescription: "Empty BDC response"
            )
        }

        // Check for "@BDC ST2\r\n" prefix
        let prefixBytes = Array("@BDC ST2\r\n".utf8)
        if data.starts(with: prefixBytes) {
            let payloadStart = prefixBytes.count
            if payloadStart + 2 <= data.count {
                let len = Int(data[payloadStart]) | (Int(data[payloadStart + 1]) << 8)
                let tlvStart = payloadStart + 2
                let tlvEnd = min(data.count, tlvStart + len)
                if tlvStart < tlvEnd {
                    return parseST2TLV(Array(data[tlvStart..<tlvEnd]))
                }
            }
        }

        // Fallback to ASCII key-value parsing (e.g. "@BDC ST\r\nST:04;ER:06;")
        if let text = String(bytes: data, encoding: .ascii) ?? String(bytes: data, encoding: .utf8) {
            return parse(responseString: text)
        }

        return BDCStatus(
            state: .unknown,
            rawStateCode: nil,
            errorCode: nil,
            alerts: [],
            rawDescription: "Unrecognized BDC packet (\(data.count) bytes)"
        )
    }

    /// Parses an ASCII Epson BDC status reply string such as `"@BDC ST\r\nST:04;ER:06;"`.
    public static func parse(responseString: String) -> BDCStatus {
        let cleaned = responseString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return BDCStatus(
                state: .unknown,
                rawStateCode: nil,
                errorCode: nil,
                alerts: [],
                rawDescription: "Empty BDC response"
            )
        }

        var fields: [String: String] = [:]
        let separators = CharacterSet(charactersIn: ";\r\n")
        for segment in cleaned.components(separatedBy: separators) {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).uppercased()
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces).uppercased()
            if !key.isEmpty && !value.isEmpty {
                fields[key] = value
            }
        }

        let stCode = fields["ST"].flatMap { UInt8($0, radix: 16) }
        let erCode = fields["ER"].flatMap { UInt8($0, radix: 16) }

        return classify(stateCode: stCode, errorCode: erCode, warningCode: nil, rawDescription: cleaned)
    }

    private static func parseST2TLV(_ tlv: [UInt8]) -> BDCStatus {
        var index = 0
        var stateCode: UInt8?
        var errorCode: UInt8?
        var warningCode: UInt8?

        while index + 2 <= tlv.count {
            let tag = tlv[index]
            let length = Int(tlv[index + 1])
            let valueStart = index + 2
            let valueEnd = min(tlv.count, valueStart + length)
            if length > 0 && valueStart < valueEnd {
                let firstByte = tlv[valueStart]
                switch tag {
                case 0x01:
                    stateCode = firstByte
                case 0x02:
                    errorCode = firstByte
                case 0x04:
                    warningCode = firstByte
                default:
                    break
                }
            }
            index = valueStart + length
        }

        let hexSummary = tlv.map { String(format: "%02X", $0) }.joined(separator: " ")
        return classify(stateCode: stateCode, errorCode: errorCode, warningCode: warningCode, rawDescription: "BDC ST2 [\(hexSummary)]")
    }

    private static func classify(
        stateCode: UInt8?,
        errorCode: UInt8?,
        warningCode: UInt8?,
        rawDescription: String
    ) -> BDCStatus {
        var alerts: [PrinterAlert] = []
        var state: BDCPrinterState = .unknown

        if let st = stateCode {
            switch st {
            case 0x04:
                state = .idle
            case 0x02:
                state = .printing
            case 0x03, 0x07:
                state = .busy
            case 0x00:
                state = .error
            case 0x0A:
                state = .offline
                alerts.append(PrinterAlert(
                    id: "bdc-offline",
                    severity: .warning,
                    title: "Printer Offline",
                    detail: "The printer reported an offline state.",
                    reasonCode: "bdc-offline"
                ))
            default:
                state = .unknown
            }
        }

        if let er = errorCode, er != 0x00 {
            switch er {
            case 0x06:
                state = .paperOut
                alerts.append(PrinterAlert(
                    id: "bdc-paper-out",
                    severity: .critical,
                    title: "Paper Out",
                    detail: "Load paper in the rear tray and press Resume.",
                    reasonCode: "media-empty"
                ))
            case 0x04:
                state = .error
                alerts.append(PrinterAlert(
                    id: "bdc-paper-jam",
                    severity: .critical,
                    title: "Paper Jam",
                    detail: "Clear any jammed paper inside the feed path.",
                    reasonCode: "media-jam"
                ))
            case 0x10:
                state = .coverOpen
                alerts.append(PrinterAlert(
                    id: "bdc-cover-open",
                    severity: .critical,
                    title: "Cover Open",
                    detail: "Close the printer cover before continuing.",
                    reasonCode: "cover-open"
                ))
            case 0x05:
                state = .inkLow
                alerts.append(PrinterAlert(
                    id: "bdc-ink-empty",
                    severity: .critical,
                    title: "Ink Depleted",
                    detail: "Check physical ink tank levels on the printer.",
                    reasonCode: "marker-supply-empty"
                ))
            default:
                if state == .idle || state == .unknown {
                    state = .error
                }
                alerts.append(PrinterAlert(
                    id: String(format: "bdc-error-%02X", er),
                    severity: .critical,
                    title: "Printer Error",
                    detail: String(format: "Device reported error code 0x%02X.", er),
                    reasonCode: String(format: "bdc-er-%02x", er)
                ))
            }
        }

        if let warn = warningCode, warn != 0x00 {
            if state == .idle {
                state = .inkLow
            }
            alerts.append(PrinterAlert(
                id: String(format: "bdc-warning-%02X", warn),
                severity: .warning,
                title: "Printer Warning",
                detail: String(format: "Device reported warning code 0x%02X.", warn),
                reasonCode: String(format: "bdc-wr-%02x", warn)
            ))
        }

        return BDCStatus(
            state: state,
            rawStateCode: stateCode,
            errorCode: errorCode,
            alerts: alerts,
            rawDescription: rawDescription
        )
    }
}

/// Combined USB + CUPS status snapshot for the UI.
public struct PrinterSnapshot: Sendable, Equatable {
    public let usbDevices: [USBPrinterDevice]
    public let queues: [CUPSQueueInfo]
    public let selectedQueue: CUPSQueueInfo?
    public let alerts: [PrinterAlert]
    public let timestamp: Date

    public init(
        usbDevices: [USBPrinterDevice],
        queues: [CUPSQueueInfo],
        selectedQueue: CUPSQueueInfo?,
        alerts: [PrinterAlert],
        timestamp: Date = Date()
    ) {
        self.usbDevices = usbDevices
        self.queues = queues
        self.selectedQueue = selectedQueue
        self.alerts = alerts
        self.timestamp = timestamp
    }
}

/// Aggregates non-blocking IOKit USB discovery and CUPS queue status.
public enum PrinterStatusMonitor: Sendable {
    /// Captures a live snapshot without opening or claiming the USB printer interface.
    public static func captureSnapshot(preferredQueueName: String? = nil) -> PrinterSnapshot {
        let usbDevices = USBPrinterDiscovery.discoverEpsonPrinters()
        let queues = CUPSQueueService.listEpsonQueues()
        let selected: CUPSQueueInfo?
        if let preferredQueueName,
           let match = queues.first(where: { $0.name == preferredQueueName }) {
            selected = match
        } else {
            selected = queues.first(where: { $0.isSwiftEpsonQueue }) ?? queues.first
        }

        let alerts = classifyAlerts(queue: selected, usbDevices: usbDevices)
        return PrinterSnapshot(
            usbDevices: usbDevices,
            queues: queues,
            selectedQueue: selected,
            alerts: alerts,
            timestamp: Date()
        )
    }

    /// Converts CUPS state reasons and USB presence into structured alerts.
    public static func classifyAlerts(queue: CUPSQueueInfo?, usbDevices: [USBPrinterDevice]) -> [PrinterAlert] {
        var alerts: [PrinterAlert] = []

        if usbDevices.isEmpty {
            alerts.append(PrinterAlert(
                id: "usb-disconnected",
                severity: .warning,
                title: "USB Printer Disconnected",
                detail: "No Epson USB printer was detected on this Mac. Check the cable and power.",
                reasonCode: "offline-report"
            ))
        }

        guard let queue else {
            alerts.append(PrinterAlert(
                id: "queue-missing",
                severity: .info,
                title: "No Epson CUPS Queue",
                detail: "Install the SwiftEpson driver or add an Epson printer queue in System Settings.",
                reasonCode: "queue-missing"
            ))
            return alerts
        }

        if queue.state == .stopped {
            alerts.append(PrinterAlert(
                id: "queue-stopped",
                severity: .warning,
                title: "Queue Paused",
                detail: "Queue '\(queue.name)' is currently stopped.",
                reasonCode: "paused"
            ))
        }

        for rawReason in queue.stateReasons {
            let reason = rawReason.lowercased()
            let baseReason = reason
                .replacingOccurrences(of: "-error", with: "")
                .replacingOccurrences(of: "-warning", with: "")
                .replacingOccurrences(of: "-report", with: "")
            let severity: PrinterAlertSeverity
            if reason.hasSuffix("-error") {
                severity = .critical
            } else if reason.hasSuffix("-warning") {
                severity = .warning
            } else {
                severity = .info
            }

            switch baseReason {
            case "media-empty", "media-needed":
                alerts.append(PrinterAlert(
                    id: "cups-\(reason)",
                    severity: severity == .info ? .critical : severity,
                    title: "Paper Out",
                    detail: "CUPS reported '\(rawReason)' on '\(queue.name)'.",
                    reasonCode: rawReason
                ))
            case "media-jam":
                alerts.append(PrinterAlert(
                    id: "cups-\(reason)",
                    severity: .critical,
                    title: "Paper Jam",
                    detail: "CUPS reported '\(rawReason)' on '\(queue.name)'.",
                    reasonCode: rawReason
                ))
            case "cover-open", "door-open":
                alerts.append(PrinterAlert(
                    id: "cups-\(reason)",
                    severity: .critical,
                    title: "Cover Open",
                    detail: "CUPS reported '\(rawReason)' on '\(queue.name)'.",
                    reasonCode: rawReason
                ))
            case "offline", "connecting-to-device":
                alerts.append(PrinterAlert(
                    id: "cups-\(reason)",
                    severity: baseReason == "offline" ? .warning : .info,
                    title: baseReason == "offline" ? "Printer Offline" : "Connecting",
                    detail: "CUPS reported '\(rawReason)' on '\(queue.name)'.",
                    reasonCode: rawReason
                ))
            case "marker-supply-low", "toner-low":
                alerts.append(PrinterAlert(
                    id: "cups-\(reason)",
                    severity: .warning,
                    title: "Low Ink Notice",
                    detail: "CUPS reported '\(rawReason)'. Inspect the physical tanks on the L120.",
                    reasonCode: rawReason
                ))
            case "paused":
                if queue.state != .stopped {
                    alerts.append(PrinterAlert(
                        id: "cups-\(reason)",
                        severity: .warning,
                        title: "Queue Paused",
                        detail: "CUPS reported '\(rawReason)' on '\(queue.name)'.",
                        reasonCode: rawReason
                    ))
                }
            default:
                alerts.append(PrinterAlert(
                    id: "cups-\(reason)",
                    severity: severity,
                    title: rawReason,
                    detail: "Reported by CUPS queue '\(queue.name)'.",
                    reasonCode: rawReason
                ))
            }
        }

        return alerts
    }
}
