import AppKit
import Foundation
import Observation
import SwiftESCP2Core
import SwiftEpsonUSB
import UniformTypeIdentifiers

enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case overview
    case quickPrint
    case maintenance
    case inspector
    case setup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Printer & Queue"
        case .quickPrint: return "Quick Print"
        case .maintenance: return "Maintenance"
        case .inspector: return "ESC/P2 Inspector"
        case .setup: return "Driver & Setup"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "printer"
        case .quickPrint: return "doc.badge.plus"
        case .maintenance: return "wrench.and.screwdriver"
        case .inspector: return "doc.text.magnifyingglass"
        case .setup: return "shippingbox"
        }
    }
}

enum PaperChoice: String, CaseIterable, Identifiable, Sendable {
    case a4 = "A4"
    case folio = "F4 / Folio"
    case a5 = "A5"
    case photo4R = "4 x 6 in (4R)"
    case letter = "Letter"
    case legal = "Legal"

    var id: String { rawValue }

    var spec: PaperSizeSpec {
        switch self {
        case .a4: return .a4
        case .folio: return .folio
        case .a5: return .a5
        case .photo4R: return .photo4R
        case .letter: return .letter
        case .legal: return .legal
        }
    }
}

enum QuickPrintPreset: String, CaseIterable, Identifiable, Sendable {
    case inkSaver = "Ink Saver Draft"
    case sharpText = "Sharp Text"
    case standardColor = "Standard Color"
    case photoGlossy = "Photo Glossy"

    var id: String { rawValue }
}

enum GuidedFixStep: Equatable, Sendable {
    case idle
    case checkPrinted
    case settling(remainingSeconds: Int)
    case readyToRecheck
}

enum GuidedIssueChoice: String, CaseIterable, Identifiable, Sendable {
    case allClear = "All Lines Complete"
    case blackOnly = "Black Has Gaps"
    case colorOnly = "Color Has Gaps"
    case both = "Both Have Gaps"

    var id: String { rawValue }

    var channel: ESCP2RemoteMode.CleaningChannel? {
        switch self {
        case .allClear: return nil
        case .blackOnly: return .black
        case .colorOnly: return .color
        case .both: return .all
        }
    }
}

@Observable
@MainActor
final class AppState {
    var selectedSection: AppSection = .overview

    // Snapshot & polling state
    var snapshot: PrinterSnapshot?
    var driverStatus: DriverInstallationStatus?
    var selectedQueueName: String?
    var isRefreshing: Bool = false
    var hasCompletedInitialLoad: Bool = false
    var lastRefreshError: String?

    // Hardware probe & CUPS logs
    var hardwareProbeResult: USBHardwareProbeResult?
    var isProbingHardware: Bool = false
    var cupsLogSnapshot: CUPSLogSnapshot?

    // Anti-clog schedule
    var antiClogStatus: AntiClogStatus = AntiClogStatus(
        lastPrintDate: nil,
        daysSinceLastPrint: nil,
        intervalDays: 7,
        reminderEnabled: true,
        isOverdue: false,
        sourceDescription: "Checking print history..."
    )

    // Action execution state
    var isRunningAction: Bool = false
    var actionProgressMessage: String?
    var lastActionBanner: ActionBanner?
    var lastGeneratedPRN: [UInt8]?
    var lastGeneratedLabel: String?

    // Maintenance choices & Guided Nozzle Fix
    var cleaningChannel: ESCP2RemoteMode.CleaningChannel = .all
    var guidedFixStep: GuidedFixStep = .idle
    var guidedIssueChoice: GuidedIssueChoice = .blackOnly
    var testDPI: Int = 360
    var testColorMode: ColorMode = .rgb
    var testQuality: PrintQuality = .normal
    var testMediaType: MediaType = .plain
    var testPaper: PaperChoice = .a4

    // Quick Print state
    var loadedDocument: LoadedDocumentInfo?
    var quickPrintError: String?
    var isLoadingDocument: Bool = false
    var quickPrintPreset: QuickPrintPreset = .standardColor
    var quickPrintPaper: PaperChoice = .a4
    var quickPrintDPI: Int = 360
    var quickPrintColorMode: ColorMode = .rgb
    var quickPrintQuality: PrintQuality = .normal
    var quickPrintMediaType: MediaType = .plain
    var quickPrintCopies: Int = 1
    var quickPrintUsePageRange: Bool = false
    var quickPrintFromPage: Int = 1
    var quickPrintToPage: Int = 1
    var quickPrintScaleToFit: Bool = true
    var quickPrintBrightness: Double = 0.0
    var quickPrintContrast: Double = 1.0
    var quickPrintInkDensity: Double = 1.0

    // Inspector state
    var inspectedReport: InspectionReport?
    var inspectedSourceName: String?
    var inspectedError: String?
    var commandSearchText: String = ""

    // Driver Setup state
    var installerOutput: String?
    var installerError: String?
    var didCopyInstallCommand: Bool = false

    @ObservationIgnored
    private var refreshLoopTask: Task<Void, Never>?
    @ObservationIgnored
    private var settleTimerTask: Task<Void, Never>?
    @ObservationIgnored
    private let scheduleStore = MaintenanceScheduleStore()

    var selectedQueue: CUPSQueueInfo? {
        guard let queues = snapshot?.queues, !queues.isEmpty else {
            return nil
        }
        if let name = selectedQueueName,
           let match = queues.first(where: { $0.name == name }) {
            return match
        }
        return Self.pickPreferredQueue(from: queues)
    }

    var primaryUSBDevice: USBPrinterDevice? {
        snapshot?.usbDevices.first
    }

    var isUSBConnected: Bool {
        !(snapshot?.usbDevices.isEmpty ?? true)
    }

    var filteredCommands: [String] {
        guard let report = inspectedReport else { return [] }
        let query = commandSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return report.commands }
        return report.commands.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var installCommandString: String {
        if let scriptURL = driverStatus?.installScriptURL {
            return "sudo \"\(scriptURL.path)\" --with-app"
        }
        return "sudo ./scripts/install.sh --with-app"
    }

    init() {
        startAutoRefresh()
    }

    deinit {
        refreshLoopTask?.cancel()
        settleTimerTask?.cancel()
    }

    private static func pickPreferredQueue(from queues: [CUPSQueueInfo]) -> CUPSQueueInfo? {
        if let swift = queues.first(where: { $0.name == DriverInstallerBridge.swiftQueueName }) {
            return swift
        }
        if let series = queues.first(where: { $0.name == DriverInstallerBridge.officialQueueName }) {
            return series
        }
        return queues.first
    }

    func startAutoRefresh() {
        guard refreshLoopTask == nil else { return }
        refreshLoopTask = Task { [weak self] in
            await self?.refreshStatus()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if Task.isCancelled { break }
                await self?.refreshStatus(silent: true)
            }
        }
    }

    func stopAutoRefresh() {
        refreshLoopTask?.cancel()
        refreshLoopTask = nil
    }

    func refreshStatus(silent: Bool = false) async {
        if isRefreshing { return }
        if !silent {
            isRefreshing = true
        }
        let currentPreferred = selectedQueueName

        let result = await Task.detached(priority: .utility) { () -> (PrinterSnapshot, DriverInstallationStatus, Date?) in
            let snap = PrinterStatusMonitor.captureSnapshot(preferredQueueName: currentPreferred)
            let status = DriverInstallerBridge.checkInstallation()
            let lastCompleted = CUPSQueueService.lastCompletedEpsonJobDate()
            return (snap, status, lastCompleted)
        }.value

        snapshot = result.0
        driverStatus = result.1
        antiClogStatus = scheduleStore.evaluateStatus(now: Date(), completedJobDate: result.2)
        lastRefreshError = nil
        hasCompletedInitialLoad = true
        isRefreshing = false

        if let current = selectedQueueName,
           result.0.queues.contains(where: { $0.name == current }) {
            return
        }
        selectedQueueName = Self.pickPreferredQueue(from: result.0.queues)?.name
    }

    // MARK: - Hardware Probe & Queue Recovery

    func probeHardwareStatus() async {
        guard !isProbingHardware else { return }
        isProbingHardware = true
        defer { isProbingHardware = false }

        let currentQueues = snapshot?.queues
        let result = await Task.detached(priority: .userInitiated) {
            USBBidirectionalProbe.probeIfIdle(queues: currentQueues)
        }.value
        hardwareProbeResult = result
    }

    func pauseSelectedQueue() async {
        guard let queue = selectedQueue, !isRunningAction else { return }
        isRunningAction = true
        actionProgressMessage = "Pausing queue \(queue.name)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                try CUPSQueueService.pauseQueue(queue.name)
            }.value
            lastActionBanner = ActionBanner(
                kind: .info,
                title: "Queue paused",
                detail: "\(queue.name) is paused. Select Resume Queue when ready to print again."
            )
            await refreshStatus()
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Could not pause queue",
                detail: error.localizedDescription
            )
        }
    }

    func resumeSelectedQueue() async {
        guard let queue = selectedQueue, !isRunningAction else { return }
        isRunningAction = true
        actionProgressMessage = "Resuming queue \(queue.name)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                try CUPSQueueService.resumeQueue(queue.name)
            }.value
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Queue resumed",
                detail: "\(queue.name) is enabled and ready to accept print jobs."
            )
            await refreshStatus()
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Could not resume queue",
                detail: error.localizedDescription
            )
        }
    }

    func clearAllJobsOnSelectedQueue() async {
        guard let queue = selectedQueue, !isRunningAction else { return }
        isRunningAction = true
        actionProgressMessage = "Clearing all jobs from \(queue.name)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                try CUPSQueueService.clearAllJobs(queueName: queue.name)
            }.value
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Queue cleared",
                detail: "Removed all pending jobs from \(queue.name)."
            )
            await refreshStatus()
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Could not clear jobs",
                detail: error.localizedDescription
            )
        }
    }

    func loadCUPSLogs() async {
        let logSnap = await Task.detached(priority: .userInitiated) {
            CUPSQueueService.readRecentCUPSLogs(maxLines: 150)
        }.value
        cupsLogSnapshot = logSnap
    }

    func cancelJob(_ job: CUPSJobInfo) async {
        guard !isRunningAction else { return }
        isRunningAction = true
        actionProgressMessage = "Canceling job #\(job.id)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            try await Task.detached(priority: .userInitiated) {
                try CUPSQueueService.cancelJob(queueName: job.queueName, jobID: job.id)
            }.value
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Canceled job #\(job.id)",
                detail: "Removed \(job.title) from \(job.queueName)."
            )
            await refreshStatus()
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Could not cancel job #\(job.id)",
                detail: error.localizedDescription
            )
        }
    }

    // MARK: - Anti-Clog Reminder & Maintenance

    func setAntiClogEnabled(_ enabled: Bool) {
        scheduleStore.reminderEnabled = enabled
        antiClogStatus = scheduleStore.evaluateStatus(now: Date(), completedJobDate: antiClogStatus.lastPrintDate)
    }

    func setAntiClogIntervalDays(_ days: Int) {
        scheduleStore.reminderIntervalDays = days
        antiClogStatus = scheduleStore.evaluateStatus(now: Date(), completedJobDate: antiClogStatus.lastPrintDate)
    }

    func printAntiClogStrip() async {
        guard let queue = selectedQueue else {
            lastActionBanner = ActionBanner(
                kind: .warning,
                title: "No print queue selected",
                detail: "Select a CUPS queue in Printer & Queue before printing the anti-clog strip."
            )
            return
        }
        guard !isRunningAction else { return }

        isRunningAction = true
        actionProgressMessage = "Printing anti-clog strip to \(queue.name)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            let options = PrintJobOptions(profile: .epsonL120, dpiX: 360, dpiY: 360, colorMode: .rgb, mediaType: .plain, quality: .normal)
            let (jobID, bytes) = try await Task.detached(priority: .userInitiated) { () -> (Int32, [UInt8]) in
                let rendered = DocumentPrintRenderer.renderAntiClogStrip(options: options)
                let id = try CUPSQueueService.submitRawESCP2(rendered, toQueue: queue.name, title: "SwiftEpson Anti-Clog Strip")
                return (id, rendered)
            }.value

            scheduleStore.recordPrintActivity()
            lastGeneratedPRN = bytes
            lastGeneratedLabel = "Anti-Clog Strip (\(formatBytes(bytes.count)))"
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Anti-clog strip submitted",
                detail: "Job #\(jobID) sent to \(queue.name) (\(formatBytes(bytes.count))). Reset anti-clog timer."
            )
            await refreshStatus()
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Anti-clog strip failed",
                detail: error.localizedDescription
            )
        }
    }

    func dryRunAntiClogStrip() async {
        let options = PrintJobOptions(profile: .epsonL120, dpiX: 360, dpiY: 360, colorMode: .rgb, mediaType: .plain, quality: .normal)
        let (bytes, report) = await Task.detached(priority: .userInitiated) { () -> ([UInt8], InspectionReport) in
            let rendered = DocumentPrintRenderer.renderAntiClogStrip(options: options)
            return (rendered, ESCP2Inspector.inspect(rendered))
        }.value

        lastGeneratedPRN = bytes
        lastGeneratedLabel = "Anti-Clog Strip (Dry-Run)"
        inspectedReport = report
        inspectedSourceName = "Anti-Clog Strip (Dry-Run)"
        inspectedError = nil
        commandSearchText = ""
        selectedSection = .inspector
        lastActionBanner = ActionBanner(
            kind: .info,
            title: "Anti-clog dry-run ready",
            detail: "Generated \(formatBytes(bytes.count)). Nothing was sent to the printer."
        )
    }

    func runMaintenance(_ action: MaintenanceAction) async {
        guard let queue = selectedQueue else {
            lastActionBanner = ActionBanner(
                kind: .warning,
                title: "No print queue selected",
                detail: "Connect the Epson L120 and confirm a CUPS queue is available in Printer & Queue."
            )
            return
        }
        guard !isRunningAction else { return }

        isRunningAction = true
        actionProgressMessage = "Sending \(action.title) to \(queue.name)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try CUPSQueueService.submitMaintenance(action, toQueue: queue.name)
            }.value
            if case .nozzleCheck = action {
                scheduleStore.recordPrintActivity()
            }
            lastGeneratedPRN = result.bytes
            lastGeneratedLabel = "\(action.title) (\(result.byteCount) B)"
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "\(action.title) submitted",
                detail: "Job #\(result.jobID) sent to \(result.queueName) (\(result.byteCount) bytes)."
            )
            await refreshStatus()
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "\(action.title) failed",
                detail: error.localizedDescription
            )
        }
    }

    // MARK: - Guided Nozzle Fix

    func guidedPrintNozzleCheck() async {
        await runMaintenance(.nozzleCheck)
        if lastActionBanner?.kind == .success {
            guidedFixStep = .checkPrinted
        }
    }

    func guidedRunTargetedCleaning() async {
        guard let channel = guidedIssueChoice.channel else {
            guidedFixStep = .idle
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Nozzles confirmed clear",
                detail: "No cleaning cycle needed. Your Epson L120 is ready for printing."
            )
            return
        }

        await runMaintenance(.headCleaning(channel))
        if lastActionBanner?.kind == .success {
            startSettleTimer(seconds: 120)
        }
    }

    private func startSettleTimer(seconds: Int) {
        settleTimerTask?.cancel()
        guidedFixStep = .settling(remainingSeconds: seconds)
        settleTimerTask = Task { [weak self] in
            var remaining = seconds
            while remaining > 0 && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { break }
                remaining -= 1
                self?.guidedFixStep = remaining > 0 ? .settling(remainingSeconds: remaining) : .readyToRecheck
            }
        }
    }

    func skipSettleTimer() {
        settleTimerTask?.cancel()
        settleTimerTask = nil
        guidedFixStep = .readyToRecheck
    }

    func resetGuidedFix() {
        settleTimerTask?.cancel()
        settleTimerTask = nil
        guidedFixStep = .idle
    }

    func dryRunAndInspect(_ action: MaintenanceAction) async {
        guard !isRunningAction else { return }
        isRunningAction = true
        actionProgressMessage = "Generating \(action.title) stream..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        let (bytes, report) = await Task.detached(priority: .userInitiated) { () -> ([UInt8], InspectionReport) in
            let generated = CUPSQueueService.generateMaintenanceBytes(action)
            let rep = ESCP2Inspector.inspect(generated)
            return (generated, rep)
        }.value

        lastGeneratedPRN = bytes
        lastGeneratedLabel = "\(action.title) (Dry-Run)"
        inspectedReport = report
        inspectedSourceName = "\(action.title) (Dry-Run)"
        inspectedError = nil
        commandSearchText = ""
        selectedSection = .inspector
        lastActionBanner = ActionBanner(
            kind: .info,
            title: "Dry-run ready in ESC/P2 Inspector",
            detail: "Generated \(bytes.count) bytes for \(action.title). Nothing was sent to the printer."
        )
    }

    // MARK: - Quick Print (PDF / Image)

    func applyPreset(_ preset: QuickPrintPreset) {
        quickPrintPreset = preset
        switch preset {
        case .inkSaver:
            quickPrintDPI = 360
            quickPrintColorMode = .gray
            quickPrintQuality = .draft
            quickPrintMediaType = .plain
            quickPrintInkDensity = 0.78
            quickPrintBrightness = 0.04
            quickPrintContrast = 1.05
        case .sharpText:
            quickPrintDPI = 360
            quickPrintColorMode = .gray
            quickPrintQuality = .normal
            quickPrintMediaType = .plain
            quickPrintInkDensity = 1.0
            quickPrintBrightness = 0.0
            quickPrintContrast = 1.15
        case .standardColor:
            quickPrintDPI = 360
            quickPrintColorMode = .rgb
            quickPrintQuality = .normal
            quickPrintMediaType = .plain
            quickPrintInkDensity = 1.0
            quickPrintBrightness = 0.0
            quickPrintContrast = 1.0
        case .photoGlossy:
            quickPrintDPI = 720
            quickPrintColorMode = .rgb
            quickPrintQuality = .high
            quickPrintMediaType = .glossy
            quickPrintInkDensity = 1.05
            quickPrintBrightness = 0.02
            quickPrintContrast = 1.08
        }
    }

    func resetQuickPrintTuning() {
        quickPrintBrightness = 0.0
        quickPrintContrast = 1.0
        quickPrintInkDensity = 1.0
    }

    func currentQuickPrintOptions() -> PrintJobOptions {
        let paper = quickPrintPaper.spec
        return PrintJobOptions(
            profile: .epsonL120,
            dpiX: quickPrintDPI,
            dpiY: quickPrintDPI,
            colorMode: quickPrintColorMode,
            mediaType: quickPrintMediaType,
            quality: quickPrintQuality,
            bidirectional: true,
            paperWidthPoints: paper.widthPoints,
            paperHeightPoints: paper.heightPoints,
            copies: quickPrintCopies,
            brightness: quickPrintBrightness,
            contrast: quickPrintContrast,
            inkDensityScale: quickPrintInkDensity
        )
    }

    func openDocumentPicker() async {
        let panel = NSOpenPanel()
        panel.title = "Choose PDF or Image to Print"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .png, .jpeg, .tiff, .heic, .bmp]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        await loadDocument(url: url)
    }

    func loadDocument(url: URL) async {
        isLoadingDocument = true
        quickPrintError = nil
        defer { isLoadingDocument = false }

        do {
            let info = try await Task.detached(priority: .userInitiated) {
                try DocumentPrintRenderer.inspectDocument(at: url)
            }.value
            loadedDocument = info
            quickPrintUsePageRange = false
            quickPrintFromPage = 1
            quickPrintToPage = max(1, info.pageCount)
        } catch {
            loadedDocument = nil
            quickPrintError = error.localizedDescription
        }
    }

    func clearLoadedDocument() {
        loadedDocument = nil
        quickPrintError = nil
        quickPrintUsePageRange = false
        quickPrintFromPage = 1
        quickPrintToPage = 1
    }

    private func selectedPageRange(for info: LoadedDocumentInfo) -> ClosedRange<Int>? {
        guard info.kind == .pdf, info.pageCount > 1, quickPrintUsePageRange else {
            return nil
        }
        let low = max(1, min(quickPrintFromPage, info.pageCount))
        let high = max(low, min(quickPrintToPage, info.pageCount))
        return low...high
    }

    func printLoadedDocument() async {
        guard let doc = loadedDocument else { return }
        guard let queue = selectedQueue else {
            lastActionBanner = ActionBanner(
                kind: .warning,
                title: "No print queue selected",
                detail: "Select a CUPS queue in Printer & Queue before printing."
            )
            return
        }
        guard !isRunningAction else { return }

        let options = currentQuickPrintOptions()
        let pageRange = selectedPageRange(for: doc)
        let scaleToFit = quickPrintScaleToFit
        let copies = quickPrintCopies

        isRunningAction = true
        actionProgressMessage = "Rendering \(doc.fileName) for \(queue.name)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            let (jobID, bytes, renderedPages) = try await Task.detached(priority: .userInitiated) { () -> (Int32, [UInt8], Int) in
                let rendered = try DocumentPrintRenderer.renderDocumentToESCP2(
                    url: doc.url,
                    options: options,
                    pageRange: pageRange,
                    scaleToFit: scaleToFit
                )
                let id = try CUPSQueueService.submitRawESCP2(
                    rendered.bytes,
                    toQueue: queue.name,
                    title: doc.fileName,
                    copies: copies
                )
                return (id, rendered.bytes, rendered.renderedPages)
            }.value

            scheduleStore.recordPrintActivity()
            lastGeneratedPRN = bytes
            lastGeneratedLabel = "\(doc.fileName) (\(renderedPages) pg)"
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Document submitted",
                detail: "Job #\(jobID) sent to \(queue.name) (\(renderedPages) page(s), \(copies) copy/copies, \(formatBytes(bytes.count)))."
            )
            await refreshStatus()
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Document print failed",
                detail: error.localizedDescription
            )
        }
    }

    func exportLoadedDocumentPRN() async {
        guard let doc = loadedDocument else { return }
        let panel = NSSavePanel()
        panel.title = "Export Document as ESC/P2 (.prn)"
        let baseName = doc.url.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(baseName)-\(quickPrintDPI)dpi.prn"
        panel.allowedContentTypes = [UTType(filenameExtension: "prn") ?? .data]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        let options = currentQuickPrintOptions()
        let pageRange = selectedPageRange(for: doc)
        let scaleToFit = quickPrintScaleToFit

        isRunningAction = true
        actionProgressMessage = "Rendering \(doc.fileName) to \(outputURL.lastPathComponent)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            let (bytes, report, renderedPages) = try await Task.detached(priority: .userInitiated) { () -> ([UInt8], InspectionReport, Int) in
                let rendered = try DocumentPrintRenderer.renderDocumentToESCP2(
                    url: doc.url,
                    options: options,
                    pageRange: pageRange,
                    scaleToFit: scaleToFit
                )
                try Data(rendered.bytes).write(to: outputURL, options: .atomic)
                return (rendered.bytes, ESCP2Inspector.inspect(rendered.bytes), rendered.renderedPages)
            }.value

            lastGeneratedPRN = bytes
            lastGeneratedLabel = outputURL.lastPathComponent
            inspectedReport = report
            inspectedSourceName = outputURL.lastPathComponent
            inspectedError = nil
            commandSearchText = ""
            selectedSection = .inspector
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Exported \(outputURL.lastPathComponent)",
                detail: "Rendered \(renderedPages) page(s) (\(formatBytes(bytes.count))) and opened in ESC/P2 Inspector."
            )
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Export failed",
                detail: error.localizedDescription
            )
        }
    }

    // MARK: - Synthetic Test Page

    func currentTestJobOptions() -> PrintJobOptions {
        let paper = testPaper.spec
        return PrintJobOptions(
            profile: .epsonL120,
            dpiX: testDPI,
            dpiY: testDPI,
            colorMode: testColorMode,
            mediaType: testMediaType,
            quality: testQuality,
            bidirectional: true,
            paperWidthPoints: paper.widthPoints,
            paperHeightPoints: paper.heightPoints
        )
    }

    func sendTestPage() async {
        guard let queue = selectedQueue else {
            lastActionBanner = ActionBanner(
                kind: .warning,
                title: "No print queue selected",
                detail: "Select EPSON_L120_Swift or EPSON_L120_Series before sending a test page."
            )
            return
        }
        guard !isRunningAction else { return }

        let options = currentTestJobOptions()
        let label = "Test Page \(testDPI)dpi \(testColorMode == .rgb ? "RGB" : "Gray") \(testPaper.rawValue)"

        isRunningAction = true
        actionProgressMessage = "Rendering and submitting \(label)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            let (jobID, bytes) = try await Task.detached(priority: .userInitiated) { () -> (Int32, [UInt8]) in
                let rendered = CUPSQueueService.renderTestPage(options: options)
                let id = try CUPSQueueService.submitRawESCP2(rendered, toQueue: queue.name, title: label)
                return (id, rendered)
            }.value

            scheduleStore.recordPrintActivity()
            lastGeneratedPRN = bytes
            lastGeneratedLabel = label
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Test page submitted",
                detail: "Job #\(jobID) sent to \(queue.name) (\(formatBytes(bytes.count)))."
            )
            await refreshStatus()
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Test page submission failed",
                detail: error.localizedDescription
            )
        }
    }

    func exportTestPagePRN() async {
        let panel = NSSavePanel()
        panel.title = "Export Test Page (.prn)"
        panel.nameFieldStringValue = "swiftepson-test-\(testDPI)dpi-\(testColorMode.rawValue)-\(testPaper.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")).prn"
        panel.allowedContentTypes = [UTType(filenameExtension: "prn") ?? .data]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let options = currentTestJobOptions()
        let label = url.lastPathComponent

        isRunningAction = true
        actionProgressMessage = "Rendering \(label)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            let (bytes, report) = try await Task.detached(priority: .userInitiated) { () -> ([UInt8], InspectionReport) in
                let rendered = CUPSQueueService.renderTestPage(options: options)
                try Data(rendered).write(to: url, options: .atomic)
                let rep = ESCP2Inspector.inspect(rendered)
                return (rendered, rep)
            }.value

            lastGeneratedPRN = bytes
            lastGeneratedLabel = label
            inspectedReport = report
            inspectedSourceName = label
            inspectedError = nil
            commandSearchText = ""
            selectedSection = .inspector
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "Exported \(label)",
                detail: "Saved \(formatBytes(bytes.count)) and loaded into ESC/P2 Inspector."
            )
        } catch {
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Could not export .prn file",
                detail: error.localizedDescription
            )
        }
    }

    // MARK: - Inspector & Driver Setup

    func openPRNFile() async {
        let panel = NSOpenPanel()
        panel.title = "Open ESC/P2 .prn File"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "prn") ?? .data, .data]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        isRunningAction = true
        actionProgressMessage = "Inspecting \(url.lastPathComponent)..."
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            let report = try await Task.detached(priority: .userInitiated) { () -> InspectionReport in
                let data = try Data(contentsOf: url)
                return ESCP2Inspector.inspect(Array(data))
            }.value

            inspectedReport = report
            inspectedSourceName = url.lastPathComponent
            inspectedError = nil
            commandSearchText = ""
        } catch {
            inspectedError = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
            inspectedReport = nil
            inspectedSourceName = nil
        }
    }

    func loadLastGeneratedPRN() async {
        guard let bytes = lastGeneratedPRN else { return }
        let label = lastGeneratedLabel ?? "Last Generated Stream"

        let report = await Task.detached(priority: .userInitiated) {
            ESCP2Inspector.inspect(bytes)
        }.value

        inspectedReport = report
        inspectedSourceName = label
        inspectedError = nil
        commandSearchText = ""
    }

    func runInstallDriver() async {
        guard !isRunningAction else { return }
        isRunningAction = true
        actionProgressMessage = "Installing SwiftEpson queue (waiting for administrator approval)..."
        installerError = nil
        installerOutput = nil
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        let uri = primaryUSBDevice?.usbDeviceURI

        do {
            let output = try await DriverInstallerBridge.runInstallScript(uri: uri)
            installerOutput = output.isEmpty ? "Installation finished with no output." : output
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "SwiftEpson queue installed",
                detail: "EPSON_L120_Swift is ready. EPSON_L120_Series was preserved."
            )
            await refreshStatus()
        } catch let error as DriverInstallerError {
            if case .cancelled = error {
                lastActionBanner = ActionBanner(
                    kind: .info,
                    title: "Installation canceled",
                    detail: "Administrator authorization was dismissed. No changes were made."
                )
            } else {
                installerError = error.localizedDescription
                lastActionBanner = ActionBanner(
                    kind: .error,
                    title: "Installation failed",
                    detail: error.localizedDescription
                )
            }
        } catch {
            installerError = error.localizedDescription
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Installation failed",
                detail: error.localizedDescription
            )
        }
    }

    func runUninstallDriver() async {
        guard !isRunningAction else { return }
        isRunningAction = true
        actionProgressMessage = "Removing SwiftEpson queue (waiting for administrator approval)..."
        installerError = nil
        installerOutput = nil
        defer {
            isRunningAction = false
            actionProgressMessage = nil
        }

        do {
            let output = try await DriverInstallerBridge.runUninstallScript()
            installerOutput = output.isEmpty ? "Uninstall finished with no output." : output
            lastActionBanner = ActionBanner(
                kind: .success,
                title: "SwiftEpson queue removed",
                detail: "EPSON_L120_Swift was removed. EPSON_L120_Series remains intact."
            )
            await refreshStatus()
        } catch let error as DriverInstallerError {
            if case .cancelled = error {
                lastActionBanner = ActionBanner(
                    kind: .info,
                    title: "Uninstall canceled",
                    detail: "Administrator authorization was dismissed. No changes were made."
                )
            } else {
                installerError = error.localizedDescription
                lastActionBanner = ActionBanner(
                    kind: .error,
                    title: "Uninstall failed",
                    detail: error.localizedDescription
                )
            }
        } catch {
            installerError = error.localizedDescription
            lastActionBanner = ActionBanner(
                kind: .error,
                title: "Uninstall failed",
                detail: error.localizedDescription
            )
        }
    }

    func copyInstallCommand() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(installCommandString, forType: .string)
        didCopyInstallCommand = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.didCopyInstallCommand = false
        }
    }

    func formatBytes(_ count: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(count))
    }
}
