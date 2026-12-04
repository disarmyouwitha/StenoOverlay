import CSQLite
import Foundation
import XCTest
@testable import StenoCore

final class StorageHardeningTests: XCTestCase {
    func testVersionOneMigrationKeepsOriginalPayloadAndReplayOrder() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = folder.appendingPathComponent("old.sqlite3")
        let session = UUID()
        var original = PracticeEvent(studentID: "local", sessionID: session, kind: .answerSubmitted, exerciseID: "old")
        original.correct = false
        original.attemptNumber = 1
        let payload = try JSONEncoder().encode(original).map { String(format: "%02x", $0) }.joined()
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &connection), SQLITE_OK)
        let command = """
            CREATE TABLE practice_event (
                sequence INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, student TEXT NOT NULL,
                session TEXT NOT NULL, occurred REAL NOT NULL, payload BLOB NOT NULL
            );
            CREATE TABLE practice_checkpoint (
                student TEXT PRIMARY KEY, sequence INTEGER NOT NULL, payload BLOB NOT NULL
            );
            CREATE TABLE event_skill (event INTEGER NOT NULL, skill TEXT NOT NULL, PRIMARY KEY(event, skill));
            INSERT INTO practice_event(id, student, session, occurred, payload)
              VALUES ('\(original.id.uuidString)', 'local', '\(session.uuidString)', 10, X'\(payload)');
            INSERT INTO practice_checkpoint VALUES ('local', 1, X'AB');
            PRAGMA user_version = 1;
            """
        XCTAssertEqual(sqlite3_exec(connection, command, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(connection), SQLITE_OK)

        let store = try EventStore(path: database.path)
        XCTAssertEqual(try store.checkpoint(student: "local"), Data([0xab]))
        let next = PracticeEvent(studentID: "local", sessionID: session, kind: .promptPresented, exerciseID: "old")
        try store.append([next], checkpoint: Data([1]))
        XCTAssertEqual(try store.events(student: "local"), [original, next])
        var learningEvents: [PracticeEvent] = []
        try store.replay(student: "local", learningOnly: true) { learningEvents.append($0) }
        XCTAssertEqual(learningEvents, [original])
        try store.checkIntegrity()
    }

    func testLiveBackupIncludesWALAndExportContainsOnlyRequestedStudent() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("practice.sqlite3")
        let backup = folder.appendingPathComponent("backup.sqlite3")
        let export = folder.appendingPathComponent("events.json")
        let store = try EventStore(path: path.path)
        let session = UUID()
        let local = PracticeEvent(studentID: "local", sessionID: session, kind: .answerSubmitted, exerciseID: "cat")
        let other = PracticeEvent(studentID: "other", sessionID: UUID(), kind: .promptPresented, exerciseID: "dog")
        try store.append([local], checkpoint: Data([9]))
        try store.append([other], checkpoint: nil)
        try store.backup(to: backup)
        try store.export(student: "local", to: export)

        let reopened = try EventStore(path: backup.path)
        try reopened.checkIntegrity()
        XCTAssertEqual(try reopened.events(student: "local"), [local])
        XCTAssertEqual(try reopened.events(student: "other"), [other])
        XCTAssertEqual(try reopened.studentIDs(), ["local", "other"])
        XCTAssertEqual(try reopened.checkpoint(student: "local"), Data([9]))
        let archive = try JSONDecoder().decode(PracticeArchive.self, from: Data(contentsOf: export))
        XCTAssertEqual(archive.version, 1)
        XCTAssertEqual(archive.events, [local])
        XCTAssertThrowsError(try store.backup(to: backup))
        XCTAssertThrowsError(try store.backup(to: path, replaceExisting: true))
        XCTAssertThrowsError(try store.export(student: "local", to: folder.appendingPathComponent("practice.sqlite3-wal")))
    }

    func testLargeHistoryFiltersAndReplaysDeterministically() throws {
        let store = try EventStore(path: ":memory:")
        let session = UUID()
        let target = PracticeTarget(mode: .translatedText, text: "cat")
        var expected = LearnerModel()
        for _ in 0..<40 {
            var block: [PracticeEvent] = []
            for _ in 0..<100 {
                let prompt = PracticeEvent(studentID: "local", sessionID: session, kind: .promptPresented, exerciseID: "cat")
                var answer = PracticeEvent(studentID: "local", sessionID: session, kind: .answerSubmitted, exerciseID: "cat")
                answer.target = target
                answer.text = "cat"
                answer.correct = true
                answer.attemptNumber = 1
                answer.assistance = Assistance.none
                answer.input = InputProvenance(origin: .translatedText, timing: .submissionOnly)
                answer.skillIDs = ["word:cat"]
                expected.observe(answer)
                block += [prompt, answer]
            }
            try store.append(block, checkpoint: nil)
            try store.append(block, checkpoint: nil)
        }
        var projection = LearnerModel()
        var observations = 0
        try store.replay(student: "local", learningOnly: true) {
            projection.observe($0)
            observations += 1
        }
        XCTAssertEqual(observations, 4_000)
        XCTAssertEqual(projection, expected)
        XCTAssertEqual(projection.skills["word:cat"]?.estimate(.recall).recent.count, 24)
        XCTAssertEqual(try store.events(student: "local").count, 8_000)
        try store.checkIntegrity()
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
}
