import CSQLite
import Foundation

public struct PracticeStorageError: LocalizedError {
    public let detail: String
    public var errorDescription: String? { detail }
}

/// Synchronous connection. Keep it on the creating application's serial executor.
public final class EventStore {
    private let database: OpaquePointer
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String) throws {
        var connection: OpaquePointer?
        let result = sqlite3_open_v2(path, &connection, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let connection else {
            if let connection { sqlite3_close(connection) }
            throw PracticeStorageError(detail: "Could not open practice history (SQLite \(result)).")
        }
        database = connection
        sqlite3_busy_timeout(database, 1_000)
        try execute("PRAGMA foreign_keys = ON")
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = FULL")
        try migrate()
    }

    deinit { sqlite3_close(database) }

    private func migrate() throws {
        try transaction {
            let version: Int32 = try statement("PRAGMA user_version") {
                guard sqlite3_step($0) == SQLITE_ROW else { throw failure() }
                return sqlite3_column_int($0, 0)
            }
            switch version {
            case 0:
                try execute("""
                    CREATE TABLE practice_event (
                        sequence INTEGER PRIMARY KEY,
                        id TEXT NOT NULL UNIQUE,
                        student TEXT NOT NULL,
                        session TEXT NOT NULL,
                        occurred REAL NOT NULL,
                        payload BLOB NOT NULL
                    );
                    CREATE INDEX event_student_sequence ON practice_event(student, sequence);
                    CREATE INDEX event_session_sequence ON practice_event(session, sequence);
                    CREATE INDEX event_student_date ON practice_event(student, occurred);
                    CREATE TABLE event_skill (
                        event INTEGER REFERENCES practice_event(sequence) NOT NULL,
                        skill TEXT NOT NULL,
                        PRIMARY KEY (event, skill)
                    );
                    CREATE INDEX event_skill_lookup ON event_skill(skill, event);
                    CREATE TABLE practice_checkpoint (
                        student TEXT PRIMARY KEY,
                        sequence INTEGER NOT NULL,
                        payload BLOB NOT NULL
                    );
                    CREATE TABLE legacy_aggregate (
                        student TEXT NOT NULL,
                        source TEXT NOT NULL,
                        payload BLOB NOT NULL,
                        PRIMARY KEY (student, source)
                    );
                    PRAGMA user_version = 1;
                    """)
            case 1, 2: break
            default: throw PracticeStorageError(detail: "Practice history requires a newer version of StenoOverlay.")
            }
            if version < 2 {
                try execute("""
                    ALTER TABLE practice_event ADD COLUMN affects_learner INTEGER NOT NULL DEFAULT 1;
                    CREATE INDEX event_student_projection ON practice_event(student, affects_learner, sequence);
                    PRAGMA user_version = 2;
                    """)
            }
        }
    }

    /// Adds events in replay order and atomically updates or clears progress.
    /// Replaying an already committed batch leaves a newer checkpoint untouched.
    public func append(_ events: [PracticeEvent], checkpoint: Data?) throws {
        guard let student = events.first?.studentID else { return }
        guard events.allSatisfy({ $0.studentID == student }) else {
            throw PracticeStorageError(detail: "A practice batch must belong to one student.")
        }
        try transaction {
            var last: Int64?
            for event in events {
                let inserted = try statement("""
                    INSERT INTO practice_event(id, student, session, occurred, payload, affects_learner) VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO NOTHING
                    """) { query in
                    try bind(event.id.uuidString, to: query, at: 1)
                    try bind(student, to: query, at: 2)
                    try bind(event.sessionID.uuidString, to: query, at: 3)
                    try check(sqlite3_bind_double(query, 4, event.date.timeIntervalSince1970))
                    try bind(encoder.encode(event), to: query, at: 5)
                    try check(sqlite3_bind_int(query, 6, event.affectsLearner ? 1 : 0))
                    try step(query)
                    return sqlite3_changes(database) == 1
                }
                guard inserted else { continue }
                let sequence = sqlite3_last_insert_rowid(database)
                last = sequence
                for skill in Set(event.skillIDs) {
                    try statement("INSERT INTO event_skill(event, skill) VALUES (?, ?)") { query in
                        try check(sqlite3_bind_int64(query, 1, sequence))
                        try bind(skill, to: query, at: 2)
                        try step(query)
                    }
                }
            }
            guard let last else { return }
            if let checkpoint {
                try statement("""
                    INSERT INTO practice_checkpoint(student, sequence, payload) VALUES (?, ?, ?)
                    ON CONFLICT(student) DO UPDATE SET sequence = excluded.sequence, payload = excluded.payload
                    """) { query in
                    try bind(student, to: query, at: 1)
                    try check(sqlite3_bind_int64(query, 2, last))
                    try bind(checkpoint, to: query, at: 3)
                    try step(query)
                }
            } else {
                try statement("DELETE FROM practice_checkpoint WHERE student = ?") { query in
                    try bind(student, to: query, at: 1)
                    try step(query)
                }
            }
        }
    }

    public func studentIDs() throws -> [String] {
        try statement("SELECT student FROM practice_event GROUP BY student ORDER BY MIN(sequence)") { query in
            var result: [String] = []
            while true {
                switch sqlite3_step(query) {
                case SQLITE_DONE: return result
                case SQLITE_ROW:
                    if let student = sqlite3_column_text(query, 0) { result.append(String(cString: student)) }
                default: throw failure()
                }
            }
        }
    }

    public func checkpoint(student: String) throws -> Data? {
        try storedData("SELECT payload FROM practice_checkpoint WHERE student = ?", student, nil)
    }

    public func events(student: String, session: UUID? = nil, skill: String? = nil) throws -> [PracticeEvent] {
        var events: [PracticeEvent] = []
        try replay(student: student, session: session, skill: skill) { events.append($0) }
        return events
    }

    public func replay(student: String, session: UUID? = nil, skill: String? = nil, learningOnly: Bool = false,
                       _ receive: (PracticeEvent) throws -> Void) throws {
        var sql = "SELECT e.payload FROM practice_event e"
        if skill != nil { sql += " JOIN event_skill s ON s.event = e.sequence" }
        sql += " WHERE e.student = ?"
        if session != nil { sql += " AND e.session = ?" }
        if skill != nil { sql += " AND s.skill = ?" }
        if learningOnly { sql += " AND e.affects_learner = 1" }
        sql += " ORDER BY e.sequence"
        try statement(sql) { query in
            try bind(student, to: query, at: 1)
            if let session { try bind(session.uuidString, to: query, at: 2) }
            if let skill { try bind(skill, to: query, at: session == nil ? 2 : 3) }
            while true {
                switch sqlite3_step(query) {
                case SQLITE_DONE: return
                case SQLITE_ROW: try receive(decoder.decode(PracticeEvent.self, from: data(query)))
                default: throw failure()
                }
            }
        }
    }

    public func importLegacyAggregate(_ payload: Data, student: String, source: String) throws {
        try statement("INSERT INTO legacy_aggregate(student, source, payload) VALUES (?, ?, ?) ON CONFLICT DO NOTHING") { query in
            try bind(student, to: query, at: 1)
            try bind(source, to: query, at: 2)
            try bind(payload, to: query, at: 3)
            try step(query)
        }
    }

    public func legacyAggregate(student: String, source: String) throws -> Data? {
        try storedData("SELECT payload FROM legacy_aggregate WHERE student = ? AND source = ?", student, source)
    }

    public func checkIntegrity() throws {
        try statement("PRAGMA quick_check") { query in
            guard sqlite3_step(query) == SQLITE_ROW, let description = sqlite3_column_text(query, 0),
                  String(cString: description) == "ok", sqlite3_step(query) == SQLITE_DONE else {
                throw PracticeStorageError(detail: "Practice history did not pass SQLite's integrity check.")
            }
        }
    }

    public func backup(to destination: URL, replaceExisting: Bool = false) throws {
        try validateExportLocation(destination)
        let files = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".steno-backup-" + UUID().uuidString)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let file = staging.appendingPathComponent("practice.sqlite3")
        try writeBackup(to: file.path)
        if replaceExisting, files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: file)
        } else {
            try files.moveItem(at: file, to: destination)
        }
    }

    private func writeBackup(to path: String) throws {
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(path, &connection, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil)
        guard status == SQLITE_OK, let connection else {
            if let connection { sqlite3_close(connection) }
            throw PracticeStorageError(detail: "Could not create the backup database (SQLite \(status)).")
        }
        defer { sqlite3_close(connection) }
        sqlite3_busy_timeout(connection, 1_000)
        guard let copy = sqlite3_backup_init(connection, "main", database, "main") else {
            throw PracticeStorageError(detail: String(cString: sqlite3_errmsg(connection)))
        }
        let result = sqlite3_backup_step(copy, -1)
        let finalized = sqlite3_backup_finish(copy)
        guard result == SQLITE_DONE, finalized == SQLITE_OK else {
            throw PracticeStorageError(detail: "SQLite could not finish the backup (\(result), \(finalized)).")
        }
    }

    public func export(student: String, to url: URL) throws {
        try validateExportLocation(url)
        let archive = PracticeArchive(studentID: student, events: try events(student: student))
        let exportEncoder = JSONEncoder()
        exportEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try exportEncoder.encode(archive).write(to: url, options: .atomic)
    }

    private func validateExportLocation(_ destination: URL) throws {
        guard let name = sqlite3_db_filename(database, "main") else { return }
        let path = String(cString: name)
        guard !path.isEmpty else { return }
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        let databaseURL = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        let livePaths = [databaseURL.path, databaseURL.path + "-wal", databaseURL.path + "-shm"]
        guard !livePaths.contains(target.path) else {
            throw PracticeStorageError(detail: "Choose a destination outside the active practice database files.")
        }
    }

    private func storedData(_ sql: String, _ first: String, _ second: String?) throws -> Data? {
        try statement(sql) { query in
            try bind(first, to: query, at: 1)
            if let second { try bind(second, to: query, at: 2) }
            switch sqlite3_step(query) {
            case SQLITE_DONE: return nil
            case SQLITE_ROW: return data(query)
            default: throw failure()
            }
        }
    }

    private func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String) throws { try check(sqlite3_exec(database, sql, nil, nil, nil)) }

    private func statement<T>(_ sql: String, _ work: (OpaquePointer) throws -> T) throws -> T {
        var handle: OpaquePointer?
        try check(sqlite3_prepare_v2(database, sql, -1, &handle, nil))
        guard let handle else { throw failure() }
        defer { sqlite3_finalize(handle) }
        return try work(handle)
    }

    private func check(_ result: Int32) throws {
        guard result == SQLITE_OK else { throw failure() }
    }

    private func step(_ query: OpaquePointer) throws {
        guard sqlite3_step(query) == SQLITE_DONE else { throw failure() }
    }

    private func bind(_ string: String, to query: OpaquePointer, at index: Int32) throws {
        try check(sqlite3_bind_text(query, index, string, -1, Self.transient))
    }

    private func bind(_ value: Data, to query: OpaquePointer, at index: Int32) throws {
        if value.isEmpty {
            try check(sqlite3_bind_zeroblob(query, index, 0))
        } else {
            try value.withUnsafeBytes {
                try check(sqlite3_bind_blob64(query, index, $0.baseAddress, UInt64($0.count), Self.transient))
            }
        }
    }

    private func data(_ query: OpaquePointer) -> Data {
        guard let bytes = sqlite3_column_blob(query, 0) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(query, 0)))
    }

    private func failure() -> PracticeStorageError {
        PracticeStorageError(detail: String(cString: sqlite3_errmsg(database)))
    }
}
