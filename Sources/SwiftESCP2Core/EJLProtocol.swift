/// IEEE 1284.4 (D4) / EJL packet-mode exit and job termination sequences for Epson ESC/P2 printers.
public enum EJLProtocol: Sendable {
    /// Exact EJL exit-packet-mode header bytes:
    /// `00 00 00 1B 01 @EJL 1284.4\n@EJL     \n`
    public static let exitPacketModeBytes: [UInt8] = [
        0x00, 0x00, 0x00,
        0x1B, 0x01,
        // "@EJL 1284.4\n"
        0x40, 0x45, 0x4A, 0x4C, 0x20, 0x31, 0x32, 0x38, 0x34, 0x2E, 0x34, 0x0A,
        // "@EJL     \n" (5 spaces before LF)
        0x40, 0x45, 0x4A, 0x4C, 0x20, 0x20, 0x20, 0x20, 0x20, 0x0A
    ]

    /// Returns the IEEE 1284.4 exit-packet-mode header to switch the printer into raw ESC/P2 mode.
    public static func exitPacketModeHeader() -> [UInt8] {
        exitPacketModeBytes
    }

    /// Returns an ESC @ reset sequence.
    public static func jobResetSequence() -> [UInt8] {
        ESCP2Commands.reset()
    }

    /// Returns a clean job termination sequence: ESC @, optional Remote Mode LD + JE, and 3x NUL flush.
    /// Intentionally avoids a trailing ESC @ after Remote Mode exit so the printer completes paper ejection
    /// and head parking cleanly before the next job.
    public static func jobEndSequence(includeRemoteEnd: Bool = true) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.append(contentsOf: ESCP2Commands.reset())
        if includeRemoteEnd {
            bytes.append(contentsOf: ESCP2RemoteMode.enterPacket())
            bytes.append(contentsOf: ESCP2RemoteMode.loadDefaults())
            bytes.append(contentsOf: ESCP2RemoteMode.jobEnd())
            bytes.append(contentsOf: ESCP2RemoteMode.exitPacket())
        }
        bytes.append(contentsOf: [0x00, 0x00, 0x00])
        return bytes
    }
}
