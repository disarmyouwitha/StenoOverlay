import Foundation
import XCTest
@testable import StenoCore

final class WriterTelemetryTests: XCTestCase {
    private let stream: UInt32 = 0x12345678

    func testDeviceTimestampsAndPhysicalEdgesAcrossPackets() throws {
        var decoder = StenoSquidTelemetryDecoder(stream: stream)
        let first = packet([
            (0, 100, 1, 0),  // physical S1
            (1, 117, 1, 1),  // physical S2, same logical steno key
            (2, 134, 2, 0),
            (3, 140, 2, 1)
        ], produced: 5)
        XCTAssertEqual(decoder.receive(first), [])
        XCTAssertEqual(decoder.receive(first), [], "Duplicate reports must not replay edges")
        let completed = try XCTUnwrap(decoder.receive(packet([(4, 140, 3, 2)], produced: 5))?.first)
        XCTAssertTrue(completed.trace.complete)
        XCTAssertEqual(completed.mask, 2)
        XCTAssertEqual(completed.trace.sequence, 4)
        XCTAssertEqual(completed.trace.edges.map(\.keyIndex), [0, 1, 0, 1])
        XCTAssertEqual(completed.trace.pressSpreadMilliseconds, 17)
        XCTAssertEqual(completed.trace.durationMilliseconds, 40)
        let timing = try XCTUnwrap(PhysicalChordTiming(completed.trace))
        XCTAssertEqual(timing.releaseSpread, 6)
        XCTAssertEqual(timing.keys.map(\.holdMilliseconds), [34, 23])
        XCTAssertEqual(timing.keys.map(\.releaseOffset), [0, 6])
        let restored = try JSONDecoder().decode(WriterChordTrace.self, from: JSONEncoder().encode(completed.trace))
        XCTAssertEqual(restored, completed.trace)
        XCTAssertEqual(decoder.receive(packet([(4, 140, 3, 2)], produced: 5)), [])
    }

    func testGapMakesTimingIncompleteAndFollowingChordRecovers() throws {
        var decoder = StenoSquidTelemetryDecoder(stream: stream)
        XCTAssertEqual(decoder.receive(packet([(0, 100, 1, 2)], produced: 1)), [])
        let damaged = try XCTUnwrap(decoder.receive(packet([(2, 110, 2, 2), (3, 110, 3, 4)], produced: 4))?.first)
        XCTAssertFalse(damaged.trace.complete)
        XCTAssertNil(damaged.trace.pressSpreadMilliseconds)
        XCTAssertNil(PhysicalChordTiming(damaged.trace))
        let wrapped = try XCTUnwrap(decoder.receive(packet([
            (4, UInt32.max - 1, 1, 1), (5, 3, 2, 1), (6, 3, 3, 2)
        ], produced: 7))?.first)
        XCTAssertTrue(wrapped.trace.complete)
        XCTAssertEqual(wrapped.trace.durationMilliseconds, 5)
        XCTAssertEqual(PhysicalChordTiming(wrapped.trace)?.keys.first?.holdMilliseconds, 5)
    }

    func testLostTailAndCancellation() throws {
        var decoder = StenoSquidTelemetryDecoder(stream: stream)
        XCTAssertEqual(decoder.receive(packet([(0, 100, 1, 2)], produced: 2)), [])
        let incomplete = try XCTUnwrap(decoder.receive(packet([(2, 110, 3, 4)], produced: 3))?.first)
        XCTAssertFalse(incomplete.trace.complete)
        XCTAssertEqual(decoder.receive(packet([(3, 120, 1, 3), (4, 121, 4, 0)], produced: 5)), [])
        let recovered = try XCTUnwrap(decoder.receive(packet([(5, 132, 1, 2), (6, 137, 2, 2), (7, 137, 3, 4)], produced: 8))?.first)
        XCTAssertTrue(recovered.trace.complete)
        XCTAssertEqual(recovered.trace.edges.map(\.sequence), [5, 6])
    }

    func testWrongSessionAndShortPacketsAreIgnored() {
        var decoder = StenoSquidTelemetryDecoder(stream: stream)
        var other = packet([], produced: 0)
        other[3] = 0
        XCTAssertNil(decoder.receive(other))
        XCTAssertNil(decoder.receive(Array(other.prefix(12))))
        let start = StenoSquidTelemetryDecoder.request(stream: stream)
        let stop = StenoSquidTelemetryDecoder.request(stream: stream, stop: true)
        XCTAssertEqual(Array(start.prefix(7)), [0xd3, 1, 1, 0x78, 0x56, 0x34, 0x12])
        XCTAssertEqual(stop[2], 2)
    }

    func testPhysicalBaselinesSeparateTransportAndRejectDuplicateSequences() throws {
        var learner = LearnerModel()
        let session = UUID()
        func record(sequence: UInt32, start: UInt32, transport: String, complete: Bool = true) {
            let edges = [
                WriterKeyEdge(sequence: sequence, milliseconds: start, keyIndex: 3, pressed: true),
                WriterKeyEdge(sequence: sequence + 1, milliseconds: start + 4, keyIndex: 21, pressed: true),
                WriterKeyEdge(sequence: sequence + 2, milliseconds: start + 20, keyIndex: 3, pressed: false),
                WriterKeyEdge(sequence: sequence + 3, milliseconds: start + 23, keyIndex: 21, pressed: false)
            ]
            var event = PracticeEvent(studentID: "local", sessionID: session, kind: .strokeReceived, exerciseID: "test")
            event.promptID = "1"
            event.outline = Outline("K-T")
            event.input = InputProvenance(origin: .stenoSquidTelemetry, timing: .unavailable)
            event.writerChordTrace = WriterChordTrace(stream: stream, sequence: sequence + 4,
                                                      milliseconds: start + 23, edges: edges, complete: complete,
                                                      timingContext: .init(model: "Squid", transport: transport,
                                                                           deviceID: "test", reportedRevision: 1))
            XCTAssertTrue(event.affectsLearner)
            learner.observe(event)
        }
        for index: UInt32 in 0..<6 { record(sequence: 5 * index, start: index * 50, transport: "USB") }
        record(sequence: 25, start: 250, transport: "USB")
        record(sequence: 30, start: 300, transport: "USB", complete: false)
        record(sequence: 0, start: 20, transport: "Bluetooth")

        let usb = try XCTUnwrap(learner.physicalTiming.summaries.first { $0.cohort.writer.transport == "USB" })
        XCTAssertEqual(usb.duration.count, 6)
        XCTAssertEqual(usb.pressSpread.median, 4)
        XCTAssertEqual(usb.withinPromptGap?.median, 27)
        XCTAssertEqual(usb.withinPromptGap?.count, 5)
        XCTAssertTrue(usb.cohort.crossesConsonantBanks)
        XCTAssertEqual(learner.physicalTiming.validTraceCount, 7)
        XCTAssertEqual(learner.physicalTiming.excludedTraceCount, 2)
        XCTAssertEqual(learner.physicalTiming.activationPatterns.first?.keyIndex, 21)
    }

    private func packet(_ events: [(UInt32, UInt32, UInt8, UInt32)], produced: UInt32) -> [UInt8] {
        var reply = StenoSquidTelemetryDecoder.request(stream: stream)
        reply[2] = UInt8(events.count)
        func write(_ value: UInt32, at position: Int) {
            for index in 0..<4 { reply[position + index] = UInt8(truncatingIfNeeded: value >> (8 * index)) }
        }
        write(produced, at: 7)
        for (i, event) in events.enumerated() {
            let at = 11 + 13 * i
            write(event.0, at: at)
            write(event.1, at: at + 4)
            reply[at + 8] = event.2
            write(event.3, at: at + 9)
        }
        return reply
    }
}
