import Foundation

struct PloverHIDDecoder {
    private static let keysByBit: [Int: String] = [
        0: "A-", 1: "R-", 2: "H-", 3: "W-", 4: "P-", 5: "K-", 6: "T-", 7: "S-",
        8: "-B", 9: "-P", 10: "-R", 11: "-F", 12: "-U", 13: "-E", 14: "*", 15: "O-",
        16: "S-", 17: "#", 18: "-Z", 19: "-D", 20: "-S", 21: "-T", 22: "-G", 23: "-L",
        24: "#", 25: "#", 26: "#", 27: "#", 28: "#", 29: "*", 30: "*", 31: "*",
        34: "#", 35: "#", 36: "#", 37: "#", 38: "#", 39: "#",
    ]

    let lapwing: Bool
    private(set) var collected = Set<String>()

    mutating func receive(reportID: UInt32, bytes: [UInt8]) -> StenoStroke? {
        guard reportID == 0x50 else { return nil }
        let payload: ArraySlice<UInt8>
        if bytes.count == 9, bytes.first == 0x50 {
            payload = bytes.dropFirst()
        } else if bytes.count == 8 {
            payload = bytes[...]
        } else {
            return nil
        }
        let bitmap = payload.enumerated().reduce(UInt64(0)) { result, field in
            result | (UInt64(field.element) << (field.offset * 8))
        }
        if bitmap != 0 {
            for (bit, key) in Self.keysByBit where bitmap & (1 << bit) != 0 {
                collected.insert(lapwing && bit == 7 ? "#" : key)
            }
            return nil
        }
        guard !collected.isEmpty else { return nil }
        let stroke = StenoStroke(outline: StenoNotation.format(collected, useNumbers: !lapwing), keys: collected)
        collected.removeAll()
        return stroke
    }
}

struct JavelinConsoleDecoder {
    enum Event: Equatable {
        case subscribed
        case unavailable
        case stroke(StenoStroke)
    }

    let channel: String
    private var pending = [UInt8]()
    private var waitingForOutline = false

    init(channel: String) {
        self.channel = channel
    }

    static func report(for command: String, channel: String, length: Int) -> [UInt8]? {
        let bytes = Array("\(channel) \(command)\n".utf8)
        guard bytes.count <= length, length <= 1024 else { return nil }
        return bytes + Array(repeating: 0, count: length - bytes.count)
    }

    mutating func receive(_ bytes: [UInt8]) -> [Event] {
        var events: [Event] = []
        for byte in bytes where byte != 0 {
            if byte == 10 {
                let line = String(decoding: pending, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                pending.removeAll(keepingCapacity: true)
                if line == channel + " OK" {
                    events.append(.subscribed)
                } else if line.hasPrefix(channel + " ERR") {
                    events.append(.unavailable)
                } else if line == "EV e: p" {
                    waitingForOutline = true
                } else if waitingForOutline, line.hasPrefix("o: ") {
                    waitingForOutline = false
                    if let stroke = StenoNotation.parse(String(line.dropFirst(3))) {
                        events.append(.stroke(stroke))
                    }
                } else if line.isEmpty || line.hasPrefix("EV ") {
                    waitingForOutline = false
                }
            } else if pending.count < 8192 {
                pending.append(byte)
            }
        }
        return events
    }
}
