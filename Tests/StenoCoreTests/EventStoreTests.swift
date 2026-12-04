import CSQLite
import Foundation
import XCTest
@testable import StenoCore

final class EventStoreTests: XCTestCase {
    func testReplayAndCheckpointSurviveReopen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("practice.sqlite3").path
        let session = UUID()
        var wrong = PracticeEvent(studentID: "student", sessionID: session, kind: .answerSubmitted, exerciseID: "manual.keys")
        wrong.skillIDs = ["key:-T", "key:-T"]
        wrong.target = PracticeTarget(mode: .exactOutline, outlines: [try XCTUnwrap(Outline("-T"))])
        wrong.outline = Outline("T")
        wrong.correct = false
        wrong.attemptNumber = 1
        wrong.assistance = Assistance.none
        var corrected = wrong
        corrected.id = UUID()
        corrected.outline = Outline("-T")
        corrected.attemptNumber = 2
        corrected.correct = true
        corrected.assistance = .full
        let legacy = Data("{\"words\":{}}".utf8)
        do {
            let store = try EventStore(path: path)
            try store.importLegacyAggregate(legacy, student: "student", source: "defaults")
            try store.importLegacyAggregate(Data(), student: "student", source: "defaults")
            try store.append([wrong], checkpoint: Data([1]))
            try store.append([corrected], checkpoint: Data([2]))
            try store.append([wrong], checkpoint: Data([1]))
        }
        let reopened = try EventStore(path: path)
        XCTAssertEqual(try reopened.events(student: "student", session: session, skill: "key:-T"), [wrong, corrected])
        XCTAssertTrue(try reopened.events(student: "other").isEmpty)
        XCTAssertEqual(try reopened.checkpoint(student: "student"), Data([2]))
        XCTAssertEqual(try reopened.legacyAggregate(student: "student", source: "defaults"), legacy)
        let finished = PracticeEvent(studentID: "student", sessionID: session, kind: .sessionCompleted, exerciseID: "manual.keys")
        try reopened.append([finished], checkpoint: nil)
        XCTAssertNil(try reopened.checkpoint(student: "student"))
    }

    func testInvalidBatchDoesNotChangeHistory() throws {
        let store = try EventStore(path: ":memory:")
        let session = UUID()
        let a = PracticeEvent(studentID: "a", sessionID: session, kind: .sessionStarted, exerciseID: "x")
        let b = PracticeEvent(studentID: "b", sessionID: session, kind: .sessionStarted, exerciseID: "x")
        XCTAssertThrowsError(try store.append([a, b], checkpoint: Data([1])))
        XCTAssertTrue(try store.events(student: "a").isEmpty)
        XCTAssertNil(try store.checkpoint(student: "a"))
    }

    func testFutureSchemaIsRefused() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &handle), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(handle, "PRAGMA user_version = 999", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(handle), SQLITE_OK)
        XCTAssertThrowsError(try EventStore(path: path))
    }

    func testMonotonicLatencyInvalidatedByPauseAndRecovery() {
        var clock = PracticeClock()
        clock.present(at: 5, active: true)
        XCTAssertEqual(clock.elapsed(at: 7), 2)
        clock.pause()
        XCTAssertNil(clock.elapsed(at: 100))
        clock.resume(at: 100)
        XCTAssertNil(clock.elapsed(at: 101))
        clock.present(at: 105, active: true)
        XCTAssertEqual(clock.elapsed(at: 107), 2)
        clock.present(at: 0, active: false)
        clock.resume(at: 1, recovering: true)
        XCTAssertNil(clock.elapsed(at: 2))
    }
}
