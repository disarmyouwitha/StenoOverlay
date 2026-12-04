import Foundation

enum PracticeContent {
    static var defaultURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("StenoOverlay", isDirectory: true).appendingPathComponent("library.json")
    }

    static func load(from url: URL?) throws -> PracticeLibrary {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return PracticeLibrary() }
        return try JSONDecoder().decode(PracticeLibrary.self, from: Data(contentsOf: url))
    }

    static func save(_ library: PracticeLibrary, to url: URL?) throws {
        guard let url else { throw ContentImportError(message: "The practice library location is unavailable.") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(library).write(to: url, options: .atomic)
    }

    static func readImport(at url: URL, limit: Int) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= limit else {
            throw ContentImportError(message: "Choose a regular file within the \(limit / 1_024 / 1_024) MB import limit.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw ContentImportError(message: "The file exceeds the import limit.") }
        return data
    }
}
