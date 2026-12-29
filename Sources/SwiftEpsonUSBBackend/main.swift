import CUSBProbe
import Darwin
import Foundation
import SwiftEpsonUSB

private let cupsBackendOK: Int32 = 0
private let cupsBackendFailed: Int32 = 1
private let cupsBackendRetryCurrent: Int32 = 5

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

private func extractSerial(fromDeviceURI uri: String) -> String? {
    guard let components = URLComponents(string: uri),
          let items = components.queryItems else {
        return nil
    }
    return items.first(where: { $0.name.lowercased() == "serial" })?.value
}

private func runDiscovery() -> Int32 {
    let devices = USBPrinterDiscovery.discoverEpsonPrinters()
    for device in devices {
        let model = USBPrinterDevice.normalizedModelName(
            vendorName: device.vendorName,
            productName: device.productName
        )
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let serialQuery: String
        if let serial = device.serialNumber, !serial.isEmpty {
            let encodedSerial = serial.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? serial
            serialQuery = "?serial=\(encodedSerial)"
        } else {
            serialQuery = ""
        }
        let uri = "swiftepson-usb://EPSON/\(encodedModel)\(serialQuery)"
        let display = device.displayName
        let deviceID = "MFG:EPSON;CMD:ESCPL2,BDC,D4,D4PX,END4;MDL:\(model);CLS:PRINTER;"
        print("direct \(uri) \"\(display)\" \"\(display) (SwiftEpson USB)\" \"\(deviceID)\"")
    }
    return cupsBackendOK
}

private func streamFileDescriptor(
    fd: Int32,
    handle: OpaquePointer,
    totalWritten: inout Int
) -> Bool {
    let bufferSize = 16384
    var buffer = [UInt8](repeating: 0, count: bufferSize)
    var errBuf = [CChar](repeating: 0, count: 256)

    while true {
        let n = Darwin.read(fd, &buffer, bufferSize)
        if n < 0 {
            if errno == EINTR { continue }
            logStderr("ERROR: Failed reading print data: \(String(cString: strerror(errno)))")
            return false
        }
        if n == 0 {
            break
        }

        let rc = buffer.withUnsafeBufferPointer { bufPtr in
            swiftepson_usb_write(
                handle,
                bufPtr.baseAddress,
                n,
                60_000,
                120_000,
                &errBuf,
                errBuf.count
            )
        }
        if rc != 0 {
            let msg = errBuf.withUnsafeBufferPointer { ptr -> String in
                guard let base = ptr.baseAddress else { return "USB write error" }
                return String(cString: base)
            }
            logStderr("ERROR: \(msg)")
            return false
        }
        totalWritten += n
    }
    return true
}

private func runPrint() -> Int32 {
    let args = CommandLine.arguments
    guard args.count == 6 || args.count == 7 else {
        logStderr("ERROR: Usage: swiftepson-usb job-id user title copies options [file]")
        return cupsBackendFailed
    }

    let deviceURI = ProcessInfo.processInfo.environment["DEVICE_URI"] ?? ""
    let serial = extractSerial(fromDeviceURI: deviceURI)
    let copies = max(1, Int(args[4]) ?? 1)
    let readFromFile = (args.count == 7)
    let inputPath = readFromFile ? args[6] : nil

    logStderr("STATE: +connecting-to-device")
    logStderr("DEBUG: swiftepson-usb opening device (URI=\(deviceURI), serial=\(serial ?? "any"))")

    var handle: OpaquePointer?
    var errBuf = [CChar](repeating: 0, count: 256)
    let openRC: Int32
    if let serial, !serial.isEmpty {
        openRC = serial.withCString { cSerial in
            swiftepson_usb_open(0x04B8, 0, cSerial, &handle, &errBuf, errBuf.count)
        }
    } else {
        openRC = swiftepson_usb_open(0x04B8, 0, nil, &handle, &errBuf, errBuf.count)
    }

    guard openRC == 0, let usbHandle = handle else {
        let msg = errBuf.withUnsafeBufferPointer { ptr -> String in
            guard let base = ptr.baseAddress else { return "USB open failed" }
            return String(cString: base)
        }
        logStderr("ERROR: \(msg)")
        if openRC == -2 || openRC == -1 {
            return cupsBackendRetryCurrent
        }
        return cupsBackendFailed
    }

    defer {
        swiftepson_usb_close(usbHandle)
        logStderr("STATE: -connecting-to-device")
    }

    logStderr("INFO: Sending data to printer.")
    var totalWritten = 0

    if let inputPath {
        for copyIndex in 1...copies {
            let fd = Darwin.open(inputPath, O_RDONLY)
            if fd < 0 {
                logStderr("ERROR: Unable to open print file '\(inputPath)': \(String(cString: strerror(errno)))")
                return cupsBackendFailed
            }
            let ok = streamFileDescriptor(fd: fd, handle: usbHandle, totalWritten: &totalWritten)
            Darwin.close(fd)
            if !ok {
                return cupsBackendFailed
            }
            logStderr("DEBUG: swiftepson-usb finished copy \(copyIndex)/\(copies)")
        }
    } else {
        let ok = streamFileDescriptor(fd: STDIN_FILENO, handle: usbHandle, totalWritten: &totalWritten)
        if !ok {
            return cupsBackendFailed
        }
    }

    logStderr("INFO: Sent \(totalWritten) bytes to Epson USB printer.")
    return cupsBackendOK
}

if CommandLine.arguments.count == 1 {
    exit(runDiscovery())
} else {
    exit(runPrint())
}
