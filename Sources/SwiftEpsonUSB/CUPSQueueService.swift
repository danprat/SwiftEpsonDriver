import CCups
import Foundation
import SwiftESCP2Core

/// High-level CUPS queue state mapped from IPP `printer-state`.
public enum CUPSQueueState: String, Sendable, Equatable {
    case idle
    case printing
    case stopped
    case unknown
}

/// Information about a CUPS print job on a queue.
public struct CUPSJobInfo: Sendable, Equatable, Identifiable {
    public let id: Int32
    public let title: String
    public let user: String
    public let sizeBytes: Int
    public let queueName: String
    public let stateRaw: Int
    public let stateDescription: String
    public let creationTime: Date?

    public init(
        id: Int32,
        title: String,
        user: String,
        sizeBytes: Int,
        queueName: String,
        stateRaw: Int,
        stateDescription: String,
        creationTime: Date?
    ) {
        self.id = id
        self.title = title
        self.user = user
        self.sizeBytes = sizeBytes
        self.queueName = queueName
        self.stateRaw = stateRaw
        self.stateDescription = stateDescription
        self.creationTime = creationTime
    }
}

/// Snapshot of a single CUPS printer queue.
public struct CUPSQueueInfo: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let displayName: String
    public let deviceURI: String
    public let model: String
    public let state: CUPSQueueState
    public let stateReasons: [String]
    public let isAcceptingJobs: Bool
    public let isDefault: Bool
    public let isSwiftEpsonQueue: Bool
    public let activeJobs: [CUPSJobInfo]

    public init(
        name: String,
        displayName: String,
        deviceURI: String,
        model: String,
        state: CUPSQueueState,
        stateReasons: [String],
        isAcceptingJobs: Bool,
        isDefault: Bool,
        isSwiftEpsonQueue: Bool,
        activeJobs: [CUPSJobInfo]
    ) {
        self.name = name
        self.displayName = displayName
        self.deviceURI = deviceURI
        self.model = model
        self.state = state
        self.stateReasons = stateReasons
        self.isAcceptingJobs = isAcceptingJobs
        self.isDefault = isDefault
        self.isSwiftEpsonQueue = isSwiftEpsonQueue
        self.activeJobs = activeJobs
    }
}

/// Supported Epson L120 maintenance operations.
/// Power Ink Flushing is intentionally omitted to avoid wasting ink and saturating waste pads.
public enum MaintenanceAction: Sendable, Equatable, Hashable {
    case nozzleCheck
    case headCleaning(ESCP2RemoteMode.CleaningChannel)
    case alignmentPattern

    public var title: String {
        switch self {
        case .nozzleCheck:
            return "Nozzle Check"
        case .headCleaning(let channel):
            switch channel {
            case .all: return "Head Cleaning (All)"
            case .black: return "Head Cleaning (Black)"
            case .color: return "Head Cleaning (Color)"
            }
        case .alignmentPattern:
            return "Printhead Alignment"
        }
    }

    public var remoteCommandCode: String {
        switch self {
        case .nozzleCheck: return "NC"
        case .headCleaning: return "CH"
        case .alignmentPattern: return "AT"
        }
    }
}

/// Result returned after submitting a maintenance command to CUPS.
public struct MaintenanceResult: Sendable, Equatable {
    public let jobID: Int32
    public let byteCount: Int
    public let bytes: [UInt8]
    public let action: MaintenanceAction
    public let queueName: String

    public init(
        jobID: Int32,
        byteCount: Int,
        bytes: [UInt8],
        action: MaintenanceAction,
        queueName: String
    ) {
        self.jobID = jobID
        self.byteCount = byteCount
        self.bytes = bytes
        self.action = action
        self.queueName = queueName
    }
}

/// Snapshot of recent CUPS log lines read safely for troubleshooting.
public struct CUPSLogSnapshot: Sendable, Equatable {
    public let lines: [String]
    public let logPath: String
    public let isReadable: Bool
    public let note: String?

    public init(lines: [String], logPath: String, isReadable: Bool, note: String? = nil) {
        self.lines = lines
        self.logPath = logPath
        self.isReadable = isReadable
        self.note = note
    }
}

/// Errors raised by `CUPSQueueService`.
public enum CUPSServiceError: Error, LocalizedError, Sendable, Equatable {
    case cancelFailed(queue: String, jobID: Int32, statusMessage: String)
    case queueControlFailed(action: String, queue: String, exitCode: Int32, stderr: String)
    case submissionFailed(queue: String, exitCode: Int32, stderr: String)
    case invalidQueueName(String)
    case jobIDParseFailed(output: String)

    public var errorDescription: String? {
        switch self {
        case .cancelFailed(let queue, let jobID, let statusMessage):
            return "Failed to cancel job \(jobID) on queue '\(queue)': \(statusMessage)"
        case .queueControlFailed(let action, let queue, let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Failed to \(action) queue '\(queue)' (exit \(exitCode))."
            }
            return "Failed to \(action) queue '\(queue)' (exit \(exitCode)): \(trimmed)"
        case .submissionFailed(let queue, let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Failed to submit job to queue '\(queue)' (lp exit \(exitCode))."
            }
            return "Failed to submit job to queue '\(queue)' (lp exit \(exitCode)): \(trimmed)"
        case .invalidQueueName(let name):
            return "Invalid queue name: '\(name)'."
        case .jobIDParseFailed(let output):
            return "Job was submitted, but its job ID could not be parsed from lp output: '\(output)'."
        }
    }
}

/// Native libcups service for discovering Epson queues, inspecting jobs, canceling jobs, and submitting raw ESC/P2 streams.
public enum CUPSQueueService: Sendable {
    /// Lists all CUPS queues associated with Epson printers or SwiftEpsonDriver.
    public static func listEpsonQueues() -> [CUPSQueueInfo] {
        var dests: UnsafeMutablePointer<cups_dest_t>?
        let count = cupsGetDests(&dests)
        guard count > 0, let dests else {
            return []
        }
        defer {
            cupsFreeDests(count, dests)
        }

        var queues: [CUPSQueueInfo] = []
        for i in 0..<Int(count) {
            let dest = dests[i]
            guard let namePtr = dest.name else { continue }
            let name = String(cString: namePtr)
            let displayName = option("printer-info", from: dest) ?? name
            let deviceURI = option("device-uri", from: dest) ?? ""
            let model = option("printer-make-and-model", from: dest) ?? ""

            let haystack = "\(name) \(displayName) \(deviceURI) \(model)".lowercased()
            let isEpson = haystack.contains("epson") || haystack.contains("swiftepson") || haystack.contains("l120")
            guard isEpson else { continue }

            let state = parseState(raw: option("printer-state", from: dest))
            let reasons = parseStateReasons(raw: option("printer-state-reasons", from: dest))
            let acceptingRaw = (option("printer-is-accepting-jobs", from: dest) ?? "false").lowercased()
            let isAccepting = acceptingRaw == "true" || acceptingRaw == "1"
            let isDefault = dest.is_default != 0
            let isSwift = name == DriverInstallerBridge.swiftQueueName
                || model.lowercased().contains("swift")
                || displayName.lowercased().contains("swift")
            let jobs = listJobs(queueName: name)

            queues.append(CUPSQueueInfo(
                name: name,
                displayName: displayName,
                deviceURI: deviceURI,
                model: model,
                state: state,
                stateReasons: reasons,
                isAcceptingJobs: isAccepting,
                isDefault: isDefault,
                isSwiftEpsonQueue: isSwift,
                activeJobs: jobs
            ))
        }

        return queues.sorted { lhs, rhs in
            if lhs.isSwiftEpsonQueue != rhs.isSwiftEpsonQueue {
                return lhs.isSwiftEpsonQueue
            }
            if lhs.isDefault != rhs.isDefault {
                return lhs.isDefault
            }
            return lhs.name < rhs.name
        }
    }

    /// Lists active (not yet completed) jobs on the given CUPS queue.
    public static func listJobs(queueName: String) -> [CUPSJobInfo] {
        guard !queueName.isEmpty else { return [] }
        var jobsPtr: UnsafeMutablePointer<cups_job_t>?
        let count = cupsGetJobs(&jobsPtr, queueName, 0, CUPS_WHICHJOBS_ACTIVE)
        guard count > 0, let jobsPtr else {
            return []
        }
        defer {
            cupsFreeJobs(count, jobsPtr)
        }

        var jobs: [CUPSJobInfo] = []
        for i in 0..<Int(count) {
            let job = jobsPtr[i]
            let title = job.title.map { String(cString: $0) } ?? "Untitled"
            let user = job.user.map { String(cString: $0) } ?? ""
            let stateRaw = Int(job.state.rawValue)
            let creationTime: Date? = job.creation_time > 0
                ? Date(timeIntervalSince1970: TimeInterval(job.creation_time))
                : nil

            jobs.append(CUPSJobInfo(
                id: job.id,
                title: title,
                user: user,
                sizeBytes: Int(job.size),
                queueName: queueName,
                stateRaw: stateRaw,
                stateDescription: jobStateDescription(stateRaw),
                creationTime: creationTime
            ))
        }
        return jobs
    }

    /// Cancels a CUPS print job using native `cupsCancelJob`.
    public static func cancelJob(queueName: String, jobID: Int32) throws {
        guard !queueName.isEmpty else {
            throw CUPSServiceError.invalidQueueName(queueName)
        }
        let result = cupsCancelJob(queueName, jobID)
        if result == 0 {
            let errMessage = cupsLastErrorString().map { String(cString: $0) } ?? "Unknown CUPS error"
            throw CUPSServiceError.cancelFailed(queue: queueName, jobID: jobID, statusMessage: errMessage)
        }
    }

    /// Pauses the specified CUPS queue using `/usr/sbin/cupsdisable`.
    public static func pauseQueue(_ queueName: String) throws {
        guard !queueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CUPSServiceError.invalidQueueName(queueName)
        }
        try runQueueTool(executable: "/usr/sbin/cupsdisable", arguments: [queueName], action: "pause", queue: queueName)
    }

    /// Resumes the specified CUPS queue using `/usr/sbin/cupsenable`.
    public static func resumeQueue(_ queueName: String) throws {
        guard !queueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CUPSServiceError.invalidQueueName(queueName)
        }
        try runQueueTool(executable: "/usr/sbin/cupsenable", arguments: [queueName], action: "resume", queue: queueName)
    }

    /// Cancels all active jobs on the specified CUPS queue using `/usr/bin/cancel -a`.
    public static func clearAllJobs(queueName: String) throws {
        guard !queueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CUPSServiceError.invalidQueueName(queueName)
        }
        try runQueueTool(executable: "/usr/bin/cancel", arguments: ["-a", queueName], action: "clear jobs on", queue: queueName)
    }

    /// Returns the newest completed job timestamp across Epson CUPS queues, if available.
    public static func lastCompletedEpsonJobDate() -> Date? {
        var jobsPtr: UnsafeMutablePointer<cups_job_t>?
        let count = cupsGetJobs(&jobsPtr, nil, 0, CUPS_WHICHJOBS_COMPLETED)
        guard count > 0, let jobsPtr else {
            return nil
        }
        defer {
            cupsFreeJobs(count, jobsPtr)
        }

        var newest: Date?
        for i in 0..<Int(count) {
            let job = jobsPtr[i]
            guard let destPtr = job.dest else { continue }
            let dest = String(cString: destPtr).lowercased()
            guard dest.contains("epson") || dest.contains("l120") || dest.contains("swift") else {
                continue
            }
            let ts = job.completed_time > 0 ? job.completed_time : job.creation_time
            guard ts > 0 else { continue }
            let date = Date(timeIntervalSince1970: TimeInterval(ts))
            if let existing = newest {
                if date > existing { newest = date }
            } else {
                newest = date
            }
        }
        return newest
    }

    /// Reads the tail of `/var/log/cups/error_log` safely without failing if permissions restrict access.
    public static func readRecentCUPSLogs(maxLines: Int = 150) -> CUPSLogSnapshot {
        let logPath = "/var/log/cups/error_log"
        let fm = FileManager.default
        guard fm.fileExists(atPath: logPath) else {
            return CUPSLogSnapshot(
                lines: [],
                logPath: logPath,
                isReadable: false,
                note: "CUPS error_log does not exist yet. macOS creates it when CUPS logs warnings or errors."
            )
        }
        guard let data = fm.contents(atPath: logPath),
              let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return CUPSLogSnapshot(
                lines: [],
                logPath: logPath,
                isReadable: false,
                note: "Permission denied reading /var/log/cups/error_log. Run 'tail -n 100 /var/log/cups/error_log' in Terminal if needed."
            )
        }

        let allLines = content
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let relevant = allLines.filter { line in
            let low = line.lowercased()
            return low.contains("epson") || low.contains("swiftepson") || low.contains("rastertoescp")
                || low.contains("commandtoescp") || line.hasPrefix("E ") || line.hasPrefix("W ")
        }
        let chosen = relevant.isEmpty ? allLines : relevant
        let tail = Array(chosen.suffix(max(1, maxLines)))
        let note: String? = relevant.isEmpty && !allLines.isEmpty
            ? "No Epson-specific errors found; showing recent general CUPS log lines."
            : nil
        return CUPSLogSnapshot(lines: tail, logPath: logPath, isReadable: true, note: note)
    }

    /// Writes `bytes` to a temporary `.prn` file and submits it raw to `queueName` via `/usr/bin/lp`.
    /// Removes the temporary file before returning.
    public static func submitRawESCP2(
        _ bytes: [UInt8],
        toQueue queueName: String,
        title: String = "SwiftEpson Job",
        copies: Int = 1
    ) throws -> Int32 {
        guard !queueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CUPSServiceError.invalidQueueName(queueName)
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftepson-job-\(UUID().uuidString).prn")
        try Data(bytes).write(to: tempURL)
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let process = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/lp")
        var args = ["-d", queueName, "-t", title]
        if copies > 1 {
            args.append(contentsOf: ["-n", String(min(copies, 99))])
        }
        args.append(contentsOf: ["-o", "raw", tempURL.path])
        process.arguments = args
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stdoutText = String(data: outData, encoding: .utf8) ?? ""
        let stderrText = String(data: errData, encoding: .utf8) ?? ""

        guard process.terminationStatus == 0 else {
            throw CUPSServiceError.submissionFailed(
                queue: queueName,
                exitCode: process.terminationStatus,
                stderr: stderrText.isEmpty ? stdoutText : stderrText
            )
        }

        guard let jobID = parseJobID(fromLPOutput: stdoutText) else {
            throw CUPSServiceError.jobIDParseFailed(output: stdoutText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return jobID
    }

    /// Generates the raw ESC/P2 remote mode byte sequence for a maintenance action without printing.
    public static func generateMaintenanceBytes(_ action: MaintenanceAction) -> [UInt8] {
        switch action {
        case .nozzleCheck:
            return ESCP2RemoteMode.nozzleCheck()
        case .headCleaning(let channel):
            return ESCP2RemoteMode.headCleaning(channel: channel)
        case .alignmentPattern:
            return ESCP2RemoteMode.alignmentPattern()
        }
    }

    /// Generates and submits a maintenance action to the specified CUPS queue.
    public static func submitMaintenance(
        _ action: MaintenanceAction,
        toQueue queueName: String
    ) throws -> MaintenanceResult {
        let bytes = generateMaintenanceBytes(action)
        let jobID = try submitRawESCP2(bytes, toQueue: queueName, title: "SwiftEpson \(action.title)")
        return MaintenanceResult(
            jobID: jobID,
            byteCount: bytes.count,
            bytes: bytes,
            action: action,
            queueName: queueName
        )
    }

    /// Renders a reusable CMYK/RGB or Grayscale test pattern page using `ESCP2Encoder`.
    /// When `options.colorMode == .gray`, the input page is pure grayscale so zero C/M/Y dots are emitted.
    public static func renderTestPage(options: PrintJobOptions = PrintJobOptions()) -> [UInt8] {
        let dpiX = max(180, options.dpiX)
        let dpiY = max(180, options.dpiY)
        // Compact 2" x 1" synthetic test strip scaled to requested DPI
        let width = dpiX * 2
        let height = dpiY
        let page = generateTestRasterPage(
            width: width,
            height: height,
            dpiX: dpiX,
            dpiY: dpiY,
            colorMode: options.colorMode
        )
        let encoder = ESCP2Encoder(options: options)
        return encoder.encode(page: page)
    }

    /// Parses IPP `printer-state` string (`"3"`, `"4"`, `"5"`) into `CUPSQueueState`.
    public static func parseState(raw: String?) -> CUPSQueueState {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "3": return .idle
        case "4": return .printing
        case "5": return .stopped
        default: return .unknown
        }
    }

    /// Parses comma-separated `printer-state-reasons`, omitting empty entries and `"none"`.
    public static func parseStateReasons(raw: String?) -> [String] {
        guard let raw else { return [] }
        return raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.lowercased() != "none" }
    }

    /// Extracts the numeric job ID from `/usr/bin/lp` output such as `"request id is EPSON_L120_Swift-42 (1 file(s))"`.
    public static func parseJobID(fromLPOutput output: String) -> Int32? {
        let tokens = output.split(whereSeparator: { $0.isWhitespace })
        for token in tokens {
            let clean = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,;()"))
            if let dashIndex = clean.lastIndex(of: "-") {
                let suffix = clean[clean.index(after: dashIndex)...]
                if !suffix.isEmpty, suffix.allSatisfy({ $0.isNumber }), let id = Int32(suffix) {
                    return id
                }
            }
        }
        return nil
    }

    // MARK: - Private Helpers

    private static func runQueueTool(
        executable: String,
        arguments: [String],
        action: String,
        queue: String
    ) throws {
        let process = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8) ?? ""
            let outText = String(data: outData, encoding: .utf8) ?? ""
            throw CUPSServiceError.queueControlFailed(
                action: action,
                queue: queue,
                exitCode: process.terminationStatus,
                stderr: errText.isEmpty ? outText : errText
            )
        }
    }

    private static func option(_ name: String, from dest: cups_dest_t) -> String? {
        guard let ptr = cupsGetOption(name, dest.num_options, dest.options) else {
            return nil
        }
        return String(cString: ptr)
    }

    private static func jobStateDescription(_ raw: Int) -> String {
        switch raw {
        case 3: return "Pending"
        case 4: return "Held"
        case 5: return "Processing"
        case 6: return "Stopped"
        case 7: return "Canceled"
        case 8: return "Aborted"
        case 9: return "Completed"
        default: return "Unknown (\(raw))"
        }
    }

    private static func generateTestRasterPage(
        width: Int,
        height: Int,
        dpiX: Int,
        dpiY: Int,
        colorMode: ColorMode
    ) -> RasterPage {
        if colorMode == .gray {
            var pixels = [UInt8](repeating: 255, count: width * height)
            for y in 0..<height {
                let section = (y * 3) / max(1, height)
                for x in 0..<width {
                    let value: UInt8
                    switch section {
                    case 0:
                        let step = (x * 8) / max(1, width)
                        value = UInt8(max(0, min(255, 255 - step * 36)))
                    case 1:
                        let t = Double(x) / Double(max(1, width - 1))
                        value = UInt8(max(0, min(255, Int((1.0 - t) * 255.0))))
                    default:
                        let gridStride = max(18, dpiX / 10)
                        let isGrid = (x % gridStride == 0) || (y % gridStride == 0)
                        let isBorder = x < 4 || x >= width - 4 || y < 4 || y >= height - 4
                        value = (isGrid || isBorder) ? 0 : 255
                    }
                    pixels[y * width + x] = value
                }
            }
            return RasterPage(
                width: width,
                height: height,
                dpiX: dpiX,
                dpiY: dpiY,
                colorSpace: .grayscaleWhite,
                bitsPerColor: 8,
                pixels: pixels
            )
        }

        let barColors: [(UInt8, UInt8, UInt8)] = [
            (0, 255, 255),   // Cyan
            (255, 0, 255),   // Magenta
            (255, 255, 0),   // Yellow
            (0, 0, 0),       // Black
            (255, 0, 0),     // Red
            (0, 255, 0),     // Green
            (0, 0, 255)      // Blue
        ]

        var pixels = [UInt8](repeating: 255, count: width * height * 3)
        for y in 0..<height {
            let section = (y * 3) / max(1, height)
            for x in 0..<width {
                let r: UInt8
                let g: UInt8
                let b: UInt8
                switch section {
                case 0:
                    let barIndex = min(barColors.count - 1, (x * barColors.count) / max(1, width))
                    let color = barColors[barIndex]
                    r = color.0
                    g = color.1
                    b = color.2
                case 1:
                    let t = Double(x) / Double(max(1, width - 1))
                    let gray = UInt8(max(0, min(255, Int((1.0 - t) * 255.0))))
                    r = gray
                    g = gray
                    b = gray
                default:
                    let gridStride = max(18, dpiX / 10)
                    let isGrid = (x % gridStride == 0) || (y % gridStride == 0)
                    let isBorder = x < 4 || x >= width - 4 || y < 4 || y >= height - 4
                    if isGrid || isBorder {
                        r = 0; g = 0; b = 0
                    } else {
                        r = 255; g = 255; b = 255
                    }
                }
                let offset = (y * width + x) * 3
                pixels[offset] = r
                pixels[offset + 1] = g
                pixels[offset + 2] = b
            }
        }

        return RasterPage(
            width: width,
            height: height,
            dpiX: dpiX,
            dpiY: dpiY,
            colorSpace: .rgb,
            bitsPerColor: 8,
            pixels: pixels
        )
    }
}
