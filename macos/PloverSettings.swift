import AppKit
import Foundation

struct PloverSettings: Equatable {
    static let bundleIdentifier = "org.openstenoproject.plover"
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/plover", isDirectory: true)

    let machine: String
    let system: String
    let usesStrokeLog: Bool
    let logURL: URL

    var usesWriter: Bool { machine.caseInsensitiveCompare("Keyboard") != .orderedSame }
    var usesLapwing: Bool { system.caseInsensitiveCompare("Lapwing") == .orderedSame }

    static func read(from url: URL = directory.appendingPathComponent("plover.cfg")) -> Self {
        let configuration = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var section = ""
        var machine = "Keyboard"
        var system = "English Stenotype"
        var logging = false
        var logPath = "strokes.log"

        for rawLine in configuration.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = line.dropFirst().dropLast().lowercased()
                continue
            }
            let pair = line.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            switch (section, key) {
            case ("machine configuration", "machine_type"): machine = value
            case ("system", "name"): system = value
            case ("logging configuration", "enable_stroke_logging"):
                logging = ["1", "yes", "true", "on"].contains(value.lowercased())
            case ("logging configuration", "log_file"): logPath = value
            default: break
            }
        }
        let path = (logPath as NSString).expandingTildeInPath
        let logURL = path.hasPrefix("/") ? URL(fileURLWithPath: path) : url.deletingLastPathComponent().appendingPathComponent(path)
        return Self(machine: machine, system: system, usesStrokeLog: logging, logURL: logURL.standardizedFileURL)
    }

    static func enableStrokeLogging(using executable: URL) async throws {
        try await Task.detached {
            let process = Process()
            process.executableURL = executable
            process.arguments = ["-s", "plover_send_command", "set_config:'enable_stroke_logging':True"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw CocoaError(.executableLoad)
            }
        }.value
    }
}
