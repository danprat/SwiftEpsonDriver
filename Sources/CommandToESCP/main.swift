import CCups
import Darwin
import Foundation
import SwiftESCP2Core

private func logStderr(_ message: String) {
    let line = message.hasSuffix("\n") ? message : message + "\n"
    line.withCString { ptr in
        var remaining = strlen(ptr)
        var offset = 0
        while remaining > 0 {
            let written = Darwin.write(STDERR_FILENO, ptr + offset, remaining)
            if written < 0 {
                if errno == EINTR { continue }
                break
            }
            offset += written
            remaining -= written
        }
    }
}

private func writeAllStdout(_ bytes: [UInt8]) -> Bool {
    guard !bytes.isEmpty else { return true }
    return bytes.withUnsafeBytes { rawBuffer in
        guard let baseAddress = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
            return true
        }
        var offset = 0
        var remaining = rawBuffer.count
        while remaining > 0 {
            let written = Darwin.write(STDOUT_FILENO, baseAddress + offset, remaining)
            if written < 0 {
                if errno == EINTR { continue }
                logStderr("ERROR: Failed writing to stdout: \(String(cString: strerror(errno)))")
                return false
            }
            offset += written
            remaining -= written
        }
        return true
    }
}

private func readInputText(path: String?) -> String? {
    if let path {
        do {
            return try String(contentsOfFile: path, encoding: .utf8)
        } catch {
            logStderr("ERROR: Unable to read command file '\(path)': \(error.localizedDescription)")
            return nil
        }
    }

    let data = FileHandle.standardInput.readDataToEndOfFile()
    return String(data: data, encoding: .utf8)
}

private func parseCleaningChannel(_ arg: String?) -> ESCP2RemoteMode.CleaningChannel {
    guard let raw = arg?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
        return .all
    }
    switch raw {
    case "black", "k", "mono":
        return .black
    case "color", "colour", "cmy":
        return .color
    default:
        return .all
    }
}

private func runCommandFilter() -> Int32 {
    let args = CommandLine.arguments
    if args.count < 6 || args.count > 7 {
        logStderr("Usage: \(args[0]) job-id user title copies options [filename]")
        return 1
    }

    let inputPath: String? = args.count == 7 ? args[6] : nil
    guard let content = readInputText(path: inputPath) else {
        return 1
    }

    let lines = content.components(separatedBy: .newlines)
    var commandsExecuted = 0

    for rawLine in lines {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("#") {
            continue
        }

        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let commandName = tokens.first?.lowercased() else {
            continue
        }

        switch commandName {
        case "clean":
            let channelArg = tokens.count > 1 ? tokens[1] : nil
            let channel = parseCleaningChannel(channelArg)
            let bytes = ESCP2RemoteMode.headCleaning(channel: channel)
            logStderr("DEBUG: Executing Clean (\(channelArg ?? "all")), writing \(bytes.count) bytes.")
            if !writeAllStdout(bytes) {
                return 1
            }
            commandsExecuted += 1

        case "printselftestpage":
            let bytes = ESCP2RemoteMode.nozzleCheck()
            logStderr("DEBUG: Executing PrintSelfTestPage (nozzle check), writing \(bytes.count) bytes.")
            if !writeAllStdout(bytes) {
                return 1
            }
            commandsExecuted += 1

        case "reportlevels":
            logStderr("INFO: ReportLevels is not supported over unidirectional CUPS filter.")

        case "autoconfigure":
            logStderr("INFO: AutoConfigure completed (no-op for Epson L120).")

        default:
            logStderr("DEBUG: Ignoring unsupported CUPS command: \(trimmed)")
        }
    }

    logStderr("DEBUG: Finished processing \(commandsExecuted) command(s).")
    return 0
}

exit(runCommandFilter())
