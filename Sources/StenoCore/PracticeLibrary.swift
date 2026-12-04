import Foundation

public enum ExerciseFileFormat: String, Sendable {
    case text, tsv, json
}

public struct ImportedExerciseSet: Codable, Equatable, Sendable, Identifiable {
    public let name: String
    public let id: String
    public let exercises: [ExerciseDefinition]

    public init(name: String, data: Data, format: ExerciseFileFormat) throws {
        guard data.count <= 2 * 1_024 * 1_024 else { throw ContentImportError(message: "Exercise files are limited to 2 MB.") }
        let revision = "import:" + ContentRevision.id(data)
        let definitions: [ExerciseDefinition]
        if format == .json {
            let file: JSONFile
            do { file = try JSONDecoder().decode(JSONFile.self, from: data) } catch {
                throw ContentImportError(message: "Exercise JSON must contain a version and an exercises array.")
            }
            guard file.version == 1 else { throw ContentImportError(message: "Unsupported exercise JSON version.") }
            definitions = try file.exercises.enumerated().map { index, row in
                try Self.definition(revision: revision, index: index, cue: row.cue, text: row.text,
                                    strokes: row.outlines ?? [], mode: row.validation ?? .translatedText,
                                    difficulty: row.difficulty ?? 3, label: name)
            }
        } else {
            guard let text = String(data: data, encoding: .utf8) else {
                throw ContentImportError(message: "Exercise files must use UTF-8 text.")
            }
            let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            definitions = try lines.enumerated().map { index, line in
                if format == .text {
                    return try Self.definition(revision: revision, index: index, cue: line, text: line,
                                               strokes: [], mode: .translatedText, difficulty: 3, label: name)
                }
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard fields.count == 2 else {
                    throw ContentImportError(message: "Exercise \(index + 1) must contain text and outlines separated by a tab.")
                }
                let cue = fields[0].trimmingCharacters(in: .whitespaces)
                let strokes = fields[1].split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                return try Self.definition(revision: revision, index: index, cue: cue, text: cue, strokes: strokes,
                                           mode: .alternativeOutlines, difficulty: 3, label: name)
            }
        }
        guard (1...1_000).contains(definitions.count) else {
            throw ContentImportError(message: "An exercise file must contain between 1 and 1,000 prompts.")
        }
        self.name = name
        id = revision
        exercises = definitions
    }

    private struct JSONFile: Decodable {
        let version: Int
        let exercises: [Row]
    }

    private struct Row: Decodable {
        let cue: String
        let text: String?
        let outlines: [String]?
        let validation: ValidationMode?
        let difficulty: Int?
    }

    private static func definition(revision: String, index: Int, cue: String, text: String?,
                                   strokes: [String], mode: ValidationMode, difficulty: Int,
                                   label: String) throws -> ExerciseDefinition {
        let display = cue.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = index + 1
        guard !display.isEmpty, display.count <= 240, expectedText.map({ $0.count <= 500 }) ?? true,
              (1...5).contains(difficulty), strokes.count <= 30 else {
            throw ContentImportError(message: "Exercise \(line) has an invalid cue, text, difficulty or number of outlines.")
        }
        let outlines = try strokes.map { notation -> Outline in
            guard let outline = Outline(notation), outline.strokes.count <= 12 else {
                throw ContentImportError(message: "Exercise \(line) contains an invalid or overly long outline: \(notation)")
            }
            return outline
        }
        let target: PracticeTarget
        switch mode {
        case .translatedText:
            guard let expectedText, !expectedText.isEmpty else {
                throw ContentImportError(message: "Exercise \(line) requires expected translation text.")
            }
            target = PracticeTarget(mode: .translatedText, text: expectedText, outlines: outlines)
        case .exactOutline, .preferredOutline, .alternativeOutlines:
            guard !outlines.isEmpty, mode != .exactOutline || outlines.count == 1 else {
                throw ContentImportError(message: "Exercise \(line) has the wrong number of outlines for its validation mode.")
            }
            target = PracticeTarget(mode: mode, text: expectedText, outlines: outlines)
        case .freeWriting:
            target = PracticeTarget(mode: .freeWriting)
        }
        let identifier = revision + ":\(line)"
        let isPhrase = expectedText?.contains(" ") ?? false
        let domain: SkillDomain = isPhrase ? .connectedWriting : (expectedText == nil ? .chord : .word)
        let skill = SkillDefinition(id: identifier, label: display, domain: domain)
        return ExerciseDefinition(id: identifier, cue: display, target: target, skills: mode == .freeWriting ? [] : [skill],
                                  source: label, selection: .ordered,
                                  hints: expectedText != nil && !outlines.isEmpty ? .onRequest : .none,
                                  completion: mode == .freeWriting ? .singleSubmission : .correctOrSkip,
                                  difficulty: difficulty, utility: 0.5)
    }
}

public struct PracticeLibrary: Codable, Equatable, Sendable {
    public private(set) var dictionaries: [PloverDictionary] = []
    public private(set) var imports: [ImportedExerciseSet] = []

    public init() {}

    public mutating func add(_ dictionary: PloverDictionary) {
        dictionaries.removeAll { $0.id == dictionary.id }
        dictionaries.insert(dictionary, at: 0)
    }

    public mutating func add(_ exercises: ImportedExerciseSet) {
        imports.removeAll { $0.id == exercises.id }
        imports.append(exercises)
    }

    public mutating func moveDictionary(_ id: String, by delta: Int) {
        guard let index = dictionaries.firstIndex(where: { $0.id == id }),
              dictionaries.indices.contains(index + delta) else { return }
        dictionaries.swapAt(index, index + delta)
    }

    public mutating func removeDictionary(_ id: String) { dictionaries.removeAll { $0.id == id } }
    public mutating func removeExercises(_ id: String) { imports.removeAll { $0.id == id } }
}
