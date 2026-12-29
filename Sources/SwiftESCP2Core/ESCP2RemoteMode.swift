/// Epson ESC/P2 Remote Mode (`ESC ( R ... REMOTE1 ... ESC 00 00 00`) command builders.
public enum ESCP2RemoteMode: Sendable {
    public enum CleaningChannel: UInt8, Sendable, CaseIterable {
        case all = 0x00
        case black = 0x01
        case color = 0x02
    }

    /// `1B 28 52 08 00 00 "REMOTE1"`
    public static func enterPacket() -> [UInt8] {
        [
            0x1B, 0x28, 0x52, 0x08, 0x00, 0x00,
            0x52, 0x45, 0x4D, 0x4F, 0x54, 0x45, 0x31 // "REMOTE1"
        ]
    }

    /// `1B 00 00 00`
    public static func exitPacket() -> [UInt8] {
        [0x1B, 0x00, 0x00, 0x00]
    }

    /// Frames a 2-character ASCII remote command: `<cmd0> <cmd1> <len_lo> <len_hi> <payload>`.
    public static func command(_ code: String, payload: [UInt8]) -> [UInt8] {
        let ascii = Array(code.utf8.prefix(2))
        precondition(ascii.count == 2, "Remote mode command code must be 2 ASCII bytes")
        let length = UInt16(payload.count)
        var bytes: [UInt8] = [ascii[0], ascii[1]]
        bytes.append(contentsOf: ESCP2Commands.uint16LE(length))
        bytes.append(contentsOf: payload)
        return bytes
    }

    /// Wraps one or more raw remote commands inside `ESC ( R ... REMOTE1` and `ESC 00 00 00`,
    /// optionally preceded by the EJL exit-packet-mode header and `ESC @`.
    public static func wrap(_ commands: [[UInt8]], includeEJL: Bool = true) -> [UInt8] {
        var bytes: [UInt8] = []
        if includeEJL {
            bytes.append(contentsOf: EJLProtocol.exitPacketModeHeader())
            bytes.append(contentsOf: ESCP2Commands.reset())
        }
        bytes.append(contentsOf: enterPacket())
        for cmd in commands {
            bytes.append(contentsOf: cmd)
        }
        bytes.append(contentsOf: exitPacket())
        return bytes
    }

    /// Raw `PM` (Pre-init Mode): `50 4D 02 00 00 00`
    public static func preinitPM() -> [UInt8] {
        command("PM", payload: [0x00, 0x00])
    }

    /// Raw `SN` (Feed Sequence): `53 4E 03 00 00 00 <sequence>`
    public static func feedSequence(_ sequence: UInt8 = 0x01) -> [UInt8] {
        command("SN", payload: [0x00, 0x00, sequence])
    }

    /// Raw `JS` (Job Start): `4A 53 04 00 00 00 00 00`
    public static func jobStart() -> [UInt8] {
        command("JS", payload: [0x00, 0x00, 0x00, 0x00])
    }

    /// Raw `JE` (Job End): `4A 45 01 00 00`
    public static func jobEnd() -> [UInt8] {
        command("JE", payload: [0x00])
    }

    /// Raw `LD` (Load Defaults): `4C 44 00 00`
    public static func loadDefaults() -> [UInt8] {
        command("LD", payload: [])
    }

    /// Raw `DT` (Date/Time): year big-endian followed by month, day, hour, minute, second.
    public static func dateTime(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) -> [UInt8] {
        let y = UInt16(max(0, min(year, 9999)))
        return command("DT", payload: [
            0x00,
            UInt8((y >> 8) & 0xFF),
            UInt8(y & 0xFF),
            UInt8(max(1, min(month, 12))),
            UInt8(max(1, min(day, 31))),
            UInt8(max(0, min(hour, 23))),
            UInt8(max(0, min(minute, 59))),
            UInt8(max(0, min(second, 59)))
        ])
    }

    /// Complete EJL-wrapped Nozzle Check (`NC 02 00 00 00`) stream.
    public static func nozzleCheck() -> [UInt8] {
        wrap([
            command("NC", payload: [0x00, 0x00])
        ], includeEJL: true)
    }

    /// Complete EJL-wrapped Head Cleaning (`CH 02 00 00 <channel>`) stream.
    public static func headCleaning(channel: CleaningChannel = .all) -> [UInt8] {
        wrap([
            command("CH", payload: [0x00, channel.rawValue])
        ], includeEJL: true)
    }

    /// Complete EJL-wrapped Printhead Alignment pattern trigger (`LD` + `DT` + `JS` + `NC` placeholder pattern command).
    /// Uses `LD` + `AT` (standard Epson alignment test pattern trigger).
    public static func alignmentPattern() -> [UInt8] {
        wrap([
            loadDefaults(),
            command("AT", payload: [0x00, 0x00])
        ], includeEJL: true)
    }

    /// Complete EJL-wrapped Status Reply configuration (`ST 02 00 00 <enable>`) stream.
    public static func statusQuery(enableReply: Bool = true) -> [UInt8] {
        wrap([
            command("ST", payload: [0x00, enableReply ? 0x01 : 0x00])
        ], includeEJL: true)
    }
}
