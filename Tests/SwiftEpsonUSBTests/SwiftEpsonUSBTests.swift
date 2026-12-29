import Foundation
import Testing
@testable import SwiftESCP2Core
@testable import SwiftEpsonUSB

@Suite("SwiftEpsonUSB Tests")
struct SwiftEpsonUSBTests {

    // MARK: - BDCStatusParser

    @Test("BDCStatusParser decodes binary ST2 idle packet")
    func bdcBinaryIdle() {
        var packet = Array("@BDC ST2\r\n".utf8)
        // TLV length = 3 (tag 0x01, len 0x01, value 0x04 idle)
        packet.append(contentsOf: [0x03, 0x00, 0x01, 0x01, 0x04])
        let status = BDCStatusParser.parse(data: packet)
        #expect(status.state == .idle)
        #expect(status.rawStateCode == 0x04)
        #expect(status.errorCode == nil)
        #expect(status.alerts.isEmpty)
    }

    @Test("BDCStatusParser decodes binary ST2 printing packet")
    func bdcBinaryPrinting() {
        var packet = Array("@BDC ST2\r\n".utf8)
        packet.append(contentsOf: [0x03, 0x00, 0x01, 0x01, 0x02])
        let status = BDCStatusParser.parse(data: packet)
        #expect(status.state == .printing)
        #expect(status.rawStateCode == 0x02)
    }

    @Test("BDCStatusParser decodes binary ST2 paper-out error")
    func bdcBinaryPaperOut() {
        var packet = Array("@BDC ST2\r\n".utf8)
        packet.append(contentsOf: [0x06, 0x00, 0x01, 0x01, 0x00, 0x02, 0x01, 0x06])
        let status = BDCStatusParser.parse(data: packet)
        #expect(status.state == .paperOut)
        #expect(status.errorCode == 0x06)
        #expect(status.alerts.contains { $0.reasonCode == "media-empty" && $0.severity == .critical })
    }

    @Test("BDCStatusParser decodes binary ST2 cover-open error")
    func bdcBinaryCoverOpen() {
        var packet = Array("@BDC ST2\r\n".utf8)
        packet.append(contentsOf: [0x06, 0x00, 0x01, 0x01, 0x00, 0x02, 0x01, 0x10])
        let status = BDCStatusParser.parse(data: packet)
        #expect(status.state == .coverOpen)
        #expect(status.alerts.contains { $0.reasonCode == "cover-open" && $0.severity == .critical })
    }

    @Test("BDCStatusParser decodes binary ST2 low-ink warning")
    func bdcBinaryWarning() {
        var packet = Array("@BDC ST2\r\n".utf8)
        packet.append(contentsOf: [0x06, 0x00, 0x01, 0x01, 0x04, 0x04, 0x01, 0x11])
        let status = BDCStatusParser.parse(data: packet)
        #expect(status.state == .inkLow)
        #expect(status.alerts.contains { $0.severity == .warning })
    }

    @Test("BDCStatusParser decodes ASCII ST reply")
    func bdcASCIIFallback() {
        let status = BDCStatusParser.parse(responseString: "@BDC ST\r\nST:04;ER:06;")
        #expect(status.state == .paperOut)
        #expect(status.rawStateCode == 0x04)
        #expect(status.errorCode == 0x06)
    }

    @Test("BDCStatusParser handles empty input cleanly")
    func bdcEmpty() {
        let status = BDCStatusParser.parse(data: [])
        #expect(status.state == .unknown)
        #expect(status.alerts.isEmpty)
    }

    // MARK: - CUPSQueueService Parsing

    @Test("CUPSQueueService parses IPP state codes")
    func cupsStateParsing() {
        #expect(CUPSQueueService.parseState(raw: "3") == .idle)
        #expect(CUPSQueueService.parseState(raw: "4") == .printing)
        #expect(CUPSQueueService.parseState(raw: "5") == .stopped)
        #expect(CUPSQueueService.parseState(raw: nil) == .unknown)
        #expect(CUPSQueueService.parseState(raw: "99") == .unknown)
    }

    @Test("CUPSQueueService parses state reasons and ignores none")
    func cupsStateReasonsParsing() {
        #expect(CUPSQueueService.parseStateReasons(raw: "none").isEmpty)
        #expect(CUPSQueueService.parseStateReasons(raw: nil).isEmpty)
        let parsed = CUPSQueueService.parseStateReasons(raw: "media-empty-error, marker-supply-low-warning, none, ")
        #expect(parsed == ["media-empty-error", "marker-supply-low-warning"])
    }

    @Test("CUPSQueueService parses job ID from lp output")
    func cupsJobIDParsing() {
        #expect(CUPSQueueService.parseJobID(fromLPOutput: "request id is EPSON_L120_Swift-42 (1 file(s))") == 42)
        #expect(CUPSQueueService.parseJobID(fromLPOutput: "request id is EPSON_L120_Series-108 (1 file(s))\n") == 108)
        #expect(CUPSQueueService.parseJobID(fromLPOutput: "unexpected output") == nil)
    }

    // MARK: - Alert Classification

    @Test("PrinterStatusMonitor classifies USB disconnected and CUPS alerts")
    func alertClassification() {
        let disconnectedAlerts = PrinterStatusMonitor.classifyAlerts(queue: nil, usbDevices: [])
        #expect(disconnectedAlerts.contains { $0.id == "usb-disconnected" })
        #expect(disconnectedAlerts.contains { $0.id == "queue-missing" })

        let device = USBPrinterDevice(
            vendorID: 0x04B8,
            productID: 0x005E,
            vendorName: "EPSON",
            productName: "L120 Series",
            serialNumber: "TEST123",
            locationID: 0x00100000
        )
        let queue = CUPSQueueInfo(
            name: "EPSON_L120_Swift",
            displayName: "EPSON L120 (Swift)",
            deviceURI: device.usbDeviceURI,
            model: "EPSON L120 Series (Swift)",
            state: .stopped,
            stateReasons: ["media-empty-error", "cover-open-error", "marker-supply-low-warning"],
            isAcceptingJobs: true,
            isDefault: false,
            isSwiftEpsonQueue: true,
            activeJobs: []
        )

        let alerts = PrinterStatusMonitor.classifyAlerts(queue: queue, usbDevices: [device])
        #expect(!alerts.contains { $0.id == "usb-disconnected" })
        #expect(alerts.contains { $0.id == "queue-stopped" })
        #expect(alerts.contains { $0.title == "Paper Out" && $0.severity == .critical })
        #expect(alerts.contains { $0.title == "Cover Open" && $0.severity == .critical })
        #expect(alerts.contains { $0.title == "Low Ink Notice" && $0.severity == .warning })
    }

    // MARK: - Maintenance Actions

    @Test("MaintenanceAction payloads pass ESCP2Inspector with expected remote commands")
    func maintenancePayloadInspection() {
        let actions: [MaintenanceAction] = [
            .nozzleCheck,
            .headCleaning(.all),
            .headCleaning(.black),
            .headCleaning(.color),
            .alignmentPattern
        ]

        for action in actions {
            let bytes = CUPSQueueService.generateMaintenanceBytes(action)
            #expect(!bytes.isEmpty)
            let report = ESCP2Inspector.inspect(bytes)
            #expect(report.isValid, "Inspection failed for \(action.title): \(report.errors)")
            #expect(report.hasEJLHeader)
            #expect(report.remoteCommands.contains { $0.hasPrefix(action.remoteCommandCode) })
        }
    }

    // MARK: - renderTestPage

    @Test("renderTestPage RGB emits valid ESC/P2 with CMYK dots")
    func renderTestPageRGB() {
        let options = PrintJobOptions(
            profile: .epsonL120,
            dpiX: 360,
            dpiY: 360,
            colorMode: .rgb,
            mediaType: .plain,
            quality: .normal
        )
        let bytes = CUPSQueueService.renderTestPage(options: options)
        let report = ESCP2Inspector.inspect(bytes)
        #expect(report.isValid, "RGB test page invalid: \(report.errors)")
        #expect(report.hasEJLHeader)
        #expect(report.hasGraphicsMode)
        #expect(report.pageCount == 1)
        #expect(report.totalDots(for: .black) > 0)
        #expect(report.totalDots(for: .cyan) > 0)
        #expect(report.totalDots(for: .magenta) > 0)
        #expect(report.totalDots(for: .yellow) > 0)
    }

    @Test("renderTestPage Grayscale emits valid ESC/P2 with zero CMY dots")
    func renderTestPageGrayscaleZeroCMY() {
        let options = PrintJobOptions(
            profile: .epsonL120,
            dpiX: 360,
            dpiY: 360,
            colorMode: .gray,
            mediaType: .plain,
            quality: .normal
        )
        let bytes = CUPSQueueService.renderTestPage(options: options)
        let report = ESCP2Inspector.inspect(bytes)
        #expect(report.isValid, "Grayscale test page invalid: \(report.errors)")
        #expect(report.isMonochromeMode == true)
        #expect(report.totalDots(for: .black) > 0)
        #expect(report.totalDots(for: .cyan) == 0)
        #expect(report.totalDots(for: .magenta) == 0)
        #expect(report.totalDots(for: .yellow) == 0)
    }

    // MARK: - USB Device URI

    @Test("USBPrinterDevice builds stable ID and encoded URI")
    func usbDeviceURI() {
        let device = USBPrinterDevice(
            vendorID: 0x04B8,
            productID: 0x005E,
            vendorName: "EPSON",
            productName: "L120 Series",
            serialNumber: "ABC 123",
            locationID: 0x01234567
        )
        #expect(device.id == "04B8:005E:ABC 123")
        #expect(device.usbDeviceURI == "usb://EPSON/L120%20Series?serial=ABC%20123")
    }

    @Test("USBPrinterDevice deduplicates redundant vendor prefix in displayName and URI")
    func usbDeviceDeduplicatesVendorPrefix() {
        let device = USBPrinterDevice(
            vendorID: 0x04B8,
            productID: 0x005E,
            vendorName: "EPSON",
            productName: "EPSON L120 Series",
            serialNumber: "SAMPLE000123456789",
            locationID: 0x01110000
        )
        #expect(device.displayName == "EPSON L120 Series")
        #expect(device.usbDeviceURI == "usb://EPSON/L120%20Series?serial=SAMPLE000123456789")
    }

    // MARK: - DriverInstallerBridge

    @Test("DriverInstallerBridge locates scripts in workspace root")
    func installerScriptDetection() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("swiftepson-test-\(UUID().uuidString)")
        let scriptsDir = tempRoot.appendingPathComponent("scripts")
        try fm.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let installFile = scriptsDir.appendingPathComponent("install.sh")
        let uninstallFile = scriptsDir.appendingPathComponent("uninstall.sh")
        try Data("#!/bin/sh\n".utf8).write(to: installFile)
        try Data("#!/bin/sh\n".utf8).write(to: uninstallFile)

        let status = DriverInstallerBridge.checkInstallation(workspaceRoot: tempRoot, bundle: Bundle(for: BundleAnchor.self))
        #expect(status.canRunInstall)
        #expect(status.canRunUninstall)
        #expect(status.installScriptURL?.lastPathComponent == "install.sh")
        #expect(status.uninstallScriptURL?.lastPathComponent == "uninstall.sh")
    }

    // MARK: - MaintenanceScheduleStore

    @Test("MaintenanceScheduleStore evaluates overdue, disabled, and CUPS job dates")
    func antiClogScheduleEvaluation() {
        let suiteName = "com.swiftepson.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MaintenanceScheduleStore(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        store.recordPrintActivity(date: now.addingTimeInterval(-3 * 86_400))
        let notOverdue = store.evaluateStatus(now: now)
        #expect(notOverdue.daysSinceLastPrint == 3)
        #expect(notOverdue.isOverdue == false)

        store.lastPrintDate = now.addingTimeInterval(-8 * 86_400)
        let overdue = store.evaluateStatus(now: now)
        #expect(overdue.daysSinceLastPrint == 8)
        #expect(overdue.isOverdue == true)

        // Newer CUPS completed job clears overdue status
        let clearedByCUPS = store.evaluateStatus(now: now, completedJobDate: now.addingTimeInterval(-1 * 86_400))
        #expect(clearedByCUPS.daysSinceLastPrint == 1)
        #expect(clearedByCUPS.isOverdue == false)

        store.reminderEnabled = false
        let disabled = store.evaluateStatus(now: now)
        #expect(disabled.isOverdue == false)
    }

    // MARK: - USBBidirectionalProbe

    @Test("USBBidirectionalProbe decodes GET_PORT_STATUS flags")
    func usbPortStatusDecoding() {
        let idleOK = USBBidirectionalProbe.decodePortStatus(0x18)
        #expect(idleOK.isOnlineSelected == true)
        #expect(idleOK.isPaperEmpty == false)
        #expect(idleOK.hasNoError == true)
        #expect(idleOK.hasHardwareError == false)

        let paperEmpty = USBBidirectionalProbe.decodePortStatus(0x38)
        #expect(paperEmpty.isOnlineSelected == true)
        #expect(paperEmpty.isPaperEmpty == true)
        #expect(paperEmpty.hasNoError == true)

        let errorSet = USBBidirectionalProbe.decodePortStatus(0x10)
        #expect(errorSet.isOnlineSelected == true)
        #expect(errorSet.hasHardwareError == true)
    }

    // MARK: - DocumentPrintRenderer

    @Test("DocumentPrintRenderer renders anti-clog strip with all 4 CMYK planes")
    func antiClogStripInspection() {
        let bytes = DocumentPrintRenderer.renderAntiClogStrip()
        let report = ESCP2Inspector.inspect(bytes)
        #expect(report.isValid, "Anti-clog strip invalid: \(report.errors)")
        #expect(report.pageCount == 1)
        #expect(report.totalDots(for: .black) > 0)
        #expect(report.totalDots(for: .cyan) > 0)
        #expect(report.totalDots(for: .magenta) > 0)
        #expect(report.totalDots(for: .yellow) > 0)
    }

    @Test("DocumentPrintRenderer inspects and renders a generated PDF")
    func pdfDocumentRenderRoundTrip() throws {
        let pdf = """
        %PDF-1.4
        1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
        2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
        3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R >> endobj
        4 0 obj << /Length 44 >> stream
        0 0 0 rg
        72 700 120 60 re f
        endstream endobj
        xref
        0 5
        0000000000 65535 f 
        0000000009 00000 n 
        0000000058 00000 n 
        0000000115 00000 n 
        0000000198 00000 n 
        trailer << /Size 5 /Root 1 0 R >>
        startxref
        292
        %%EOF
        """
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftepson-doc-test-\(UUID().uuidString).pdf")
        try Data(pdf.utf8).write(to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let info = try DocumentPrintRenderer.inspectDocument(at: tempURL)
        #expect(info.kind == .pdf)
        #expect(info.pageCount == 1)
        #expect(info.thumbnailPNG != nil)

        let options = PrintJobOptions(dpiX: 180, dpiY: 180, colorMode: .gray, paperWidthPoints: 288, paperHeightPoints: 432)
        let result = try DocumentPrintRenderer.renderDocumentToESCP2(url: tempURL, options: options)
        #expect(result.renderedPages == 1)
        let report = ESCP2Inspector.inspect(result.bytes)
        #expect(report.isValid, "Rendered PDF invalid: \(report.errors)")
        #expect(report.pageCount == 1)
        #expect(report.totalDots(for: .black) > 0)
        #expect(report.totalDots(for: .cyan) == 0)
        #expect(report.totalDots(for: .magenta) == 0)
        #expect(report.totalDots(for: .yellow) == 0)
    }
}

private final class BundleAnchor {}
