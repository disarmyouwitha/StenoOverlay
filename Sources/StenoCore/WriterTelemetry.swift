import Foundation

public struct WriterKeyEdge: Codable, Equatable, Sendable {
    public let sequence: UInt32
    public let milliseconds: UInt32
    /// Javelin's physical key index, preserving duplicate S, star and number keys.
    public let keyIndex: UInt8
    public let pressed: Bool
}

public struct WriterChordTrace: Codable, Equatable, Sendable {
    public let stream: UInt32
    public let sequence: UInt32
    public let milliseconds: UInt32
    public let edges: [WriterKeyEdge]
    public let complete: Bool
    public var timingContext: WriterTimingContext? = nil

    /// Time from the first to last key down on the left controller's clock.
    public var pressSpreadMilliseconds: UInt32? {
        guard complete else { return nil }
        let presses = edges.filter(\.pressed)
        guard let first = presses.first, let last = presses.last else { return nil }
        return last.milliseconds &- first.milliseconds
    }

    public var durationMilliseconds: UInt32? {
        guard complete, let first = edges.first, let last = edges.last else { return nil }
        return last.milliseconds &- first.milliseconds
    }
}

public struct StenoSquidTelemetryDecoder {
    public struct Chord: Equatable {
        public let mask: UInt32
        public let trace: WriterChordTrace
    }

    public static let reportBytes = 63
    private let stream: UInt32
    private var next: UInt32 = 0
    private var edges: [WriterKeyEdge] = []
    private var held = Set<UInt8>()
    private var damaged = false
    private var lastTimestamp: UInt32?

    public init(stream: UInt32) { self.stream = stream }

    public static func request(stream: UInt32, stop: Bool = false) -> [UInt8] {
        var bytes = Array(repeating: UInt8(0), count: reportBytes)
        bytes[0] = 0xd3
        bytes[1] = 1
        bytes[2] = stop ? 2 : 1
        for index in 0..<4 {
            bytes[3 + index] = UInt8(truncatingIfNeeded: stream >> (8 * index))
        }
        return bytes
    }

    public mutating func receive(_ bytes: [UInt8]) -> [Chord]? {
        guard bytes.count == Self.reportBytes, bytes[0] == 0xd3, bytes[1] == 1,
              bytes[2] <= 4, read32(bytes, at: 3) == stream else { return nil }
        var chords: [Chord] = []
        for index in 0..<Int(bytes[2]) {
            let start = 11 + index * 13
            let sequence = read32(bytes, at: start)
            let distance = sequence &- next
            if distance >= 0x80000000 { continue }  // Old reports or repeated delivery.
            if distance != 0 {
                damaged = true
                held.removeAll(keepingCapacity: true)
            }
            next = sequence &+ 1
            let time = read32(bytes, at: start + 4)
            let value = read32(bytes, at: start + 9)
            switch bytes[start + 8] {
            case 1, 2:
                guard value < 64, edges.count < 128 else {
                    damaged = true
                    continue
                }
                let key = UInt8(value)
                let down = bytes[start + 8] == 1
                let consistent = down ? held.insert(key).inserted : held.remove(key) != nil
                if !consistent || (lastTimestamp.map { time &- $0 >= 0x80000000 } ?? false) {
                    damaged = true
                }
                lastTimestamp = time
                edges.append(WriterKeyEdge(sequence: sequence, milliseconds: time, keyIndex: key, pressed: down))
            case 3:
                let lastIsRelease = edges.last?.pressed == false
                let complete = !damaged && held.isEmpty && edges.first?.pressed == true && lastIsRelease
                    && lastTimestamp == time
                let trace = WriterChordTrace(stream: stream, sequence: sequence, milliseconds: time,
                                             edges: edges, complete: complete)
                if value != 0 { chords.append(Chord(mask: value, trace: trace)) }
                resetChord()
            case 4:
                resetChord()
            default:
                damaged = true
            }
        }
        if bytes[2] < 4 {
            // The firmware drained the queue. This can also report events lost at its tail.
            let produced = read32(bytes, at: 7)
            let distance = produced &- next
            if distance > 0 && distance < 0x80000000 {
                damaged = true
                held.removeAll(keepingCapacity: true)
                next = produced
            }
        }
        return chords
    }

    private mutating func resetChord() {
        edges.removeAll(keepingCapacity: true)
        held.removeAll(keepingCapacity: true)
        damaged = false
        lastTimestamp = nil
    }

    private func read32(_ bytes: [UInt8], at start: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(bytes[start + $1]) << (8 * $1) }
    }
}
