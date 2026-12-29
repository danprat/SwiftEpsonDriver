import CCups
import Foundation

/// Installation state of SwiftEpsonDriver artifacts and scripts.
public struct DriverInstallationStatus: Sendable, Equatable {
    public let rasterFilterInstalled: Bool
    public let commandFilterInstalled: Bool
    public let ppdInstalled: Bool
    public let swiftQueueInstalled: Bool
    public let officialSeriesQueuePresent: Bool
    public let installScriptURL: URL?
    public let uninstallScriptURL: URL?

    public var isFullyInstalled: Bool {
        rasterFilterInstalled && commandFilterInstalled && ppdInstalled && swiftQueueInstalled
    }

    public var canRunInstall: Bool {
        installScriptURL != nil
    }

    public var canRunUninstall: Bool {
        uninstallScriptURL != nil
    }

    public init(
        rasterFilterInstalled: Bool,
        commandFilterInstalled: Bool,
        ppdInstalled: Bool,
        swiftQueueInstalled: Bool,
        officialSeriesQueuePresent: Bool,
        installScriptURL: URL?,
        uninstallScriptURL: URL?
    ) {
        self.rasterFilterInstalled = rasterFilterInstalled
        self.commandFilterInstalled = commandFilterInstalled
        self.ppdInstalled = ppdInstalled
        self.swiftQueueInstalled = swiftQueueInstalled
        self.officialSeriesQueuePresent = officialSeriesQueuePresent
        self.installScriptURL = installScriptURL
        self.uninstallScriptURL = uninstallScriptURL
    }
}

/// Errors raised when invoking installer scripts via `osascript`.
public enum DriverInstallerError: Error, LocalizedError, Sendable, Equatable {
    case scriptNotFound(String)
    case cancelled
    case executionFailed(exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .scriptNotFound(let name):
            return "Could not locate script '\(name)' in the app bundle or workspace."
        case .cancelled:
            return "Administrator authentication was canceled."
        case .executionFailed(let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Installer exited with status \(exitCode)."
            }
            return "Installer failed (exit \(exitCode)): \(trimmed)"
        }
    }
}

/// Bridges SwiftEpson Utility with `scripts/install.sh` and `scripts/uninstall.sh`.
public enum DriverInstallerBridge: Sendable {
    public static let rasterFilterPath = "/Library/Printers/SwiftEpson/Filters/rastertoescp-swift"
    public static let commandFilterPath = "/Library/Printers/SwiftEpson/Filters/commandtoescp-swift"
    public static let ppdPath = "/Library/Printers/SwiftEpson/PPDs/SwiftEpson-L120.ppd"
    public static let swiftQueueName = "EPSON_L120_Swift"
    public static let officialQueueName = "EPSON_L120_Series"

    /// Checks installed filters, PPD, CUPS queues, and locates bundled or workspace scripts.
    public static func checkInstallation(
        workspaceRoot: URL? = nil,
        bundle: Bundle = .main
    ) -> DriverInstallationStatus {
        let fm = FileManager.default
        let queueNames = currentQueueNames()

        let installURL = locateScript(named: "install.sh", workspaceRoot: workspaceRoot, bundle: bundle)
        let uninstallURL = locateScript(named: "uninstall.sh", workspaceRoot: workspaceRoot, bundle: bundle)

        return DriverInstallationStatus(
            rasterFilterInstalled: fm.isExecutableFile(atPath: rasterFilterPath),
            commandFilterInstalled: fm.isExecutableFile(atPath: commandFilterPath),
            ppdInstalled: fm.fileExists(atPath: ppdPath),
            swiftQueueInstalled: queueNames.contains(swiftQueueName),
            officialSeriesQueuePresent: queueNames.contains(officialQueueName),
            installScriptURL: installURL,
            uninstallScriptURL: uninstallURL
        )
    }

    /// Runs `scripts/install.sh` with administrator privileges via `osascript` without blocking the main actor.
    public static func runInstallScript(
        uri: String? = nil,
        workspaceRoot: URL? = nil,
        bundle: Bundle = .main
    ) async throws -> String {
        guard let scriptURL = locateScript(named: "install.sh", workspaceRoot: workspaceRoot, bundle: bundle) else {
            throw DriverInstallerError.scriptNotFound("install.sh")
        }

        var shellCommand = "bash \(shellQuoted(scriptURL.path))"
        if let uri, !uri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            shellCommand += " --uri \(shellQuoted(uri.trimmingCharacters(in: .whitespacesAndNewlines)))"
        }
        return try await runPrivilegedShellCommand(shellCommand)
    }

    /// Runs `scripts/uninstall.sh` with administrator privileges via `osascript` without blocking the main actor.
    public static func runUninstallScript(
        workspaceRoot: URL? = nil,
        bundle: Bundle = .main
    ) async throws -> String {
        guard let scriptURL = locateScript(named: "uninstall.sh", workspaceRoot: workspaceRoot, bundle: bundle) else {
            throw DriverInstallerError.scriptNotFound("uninstall.sh")
        }

        let shellCommand = "bash \(shellQuoted(scriptURL.path))"
        return try await runPrivilegedShellCommand(shellCommand)
    }

    // MARK: - Helpers

    public static func locateScript(
        named scriptName: String,
        workspaceRoot: URL? = nil,
        bundle: Bundle = .main
    ) -> URL? {
        let fm = FileManager.default
        let baseName = (scriptName as NSString).deletingPathExtension
        let ext = (scriptName as NSString).pathExtension

        var candidates: [URL] = []
        if let resourceURL = bundle.url(forResource: baseName, withExtension: ext) {
            candidates.append(resourceURL)
        }
        if let resourcesDir = bundle.resourceURL {
            candidates.append(resourcesDir.appendingPathComponent(scriptName))
            candidates.append(resourcesDir.appendingPathComponent("scripts").appendingPathComponent(scriptName))
        }
        if let workspaceRoot {
            candidates.append(workspaceRoot.appendingPathComponent("scripts").appendingPathComponent(scriptName))
        }

        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("scripts").appendingPathComponent(scriptName))

        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    private static func currentQueueNames() -> Set<String> {
        var dests: UnsafeMutablePointer<cups_dest_t>?
        let count = cupsGetDests(&dests)
        guard count > 0, let dests else {
            return []
        }
        defer {
            cupsFreeDests(count, dests)
        }
        var names = Set<String>()
        for i in 0..<Int(count) {
            if let ptr = dests[i].name {
                names.insert(String(cString: ptr))
            }
        }
        return names
    }

    private static func shellQuoted(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    private static func appleScriptEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func runPrivilegedShellCommand(_ command: String) async throws -> String {
        let scriptSource = "do shell script \"\(appleScriptEscaped(command))\" with administrator privileges"
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", scriptSource]
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()

                    let stdout = String(data: outData, encoding: .utf8) ?? ""
                    let stderr = String(data: errData, encoding: .utf8) ?? ""

                    if process.terminationStatus == 0 {
                        continuation.resume(returning: stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                    } else if stderr.contains("-128") || stderr.lowercased().contains("user canceled") {
                        continuation.resume(throwing: DriverInstallerError.cancelled)
                    } else {
                        continuation.resume(throwing: DriverInstallerError.executionFailed(
                            exitCode: process.terminationStatus,
                            stderr: stderr
                        ))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
