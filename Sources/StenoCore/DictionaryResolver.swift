import Foundation

public struct ContentImportError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

struct ContentRevision {
    static func id(_ data: Data) -> String {
        // FNV-1a is used for stable content identity, without any security claims.
        let bits = data.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        return String(bits, radix: 16)
    }
}

public struct PloverDictionary: Codable, Equatable, Sendable, Identifiable {
    public struct Entry: Codable, Equatable, Sendable {
        public let outline: Outline
        public let translation: String
    }

    public let name: String
    public let revision: String
    public let entries: [Entry]
    public let discardedOutlines: Int
    public var id: String { revision }

    public init(name: String, json: Data) throws {
        guard json.count <= 32 * 1_024 * 1_024 else {
            throw ContentImportError(message: "The dictionary exceeds the 32 MB import limit.")
        }
        let rows: [String: String]
        do {
            rows = try JSONDecoder().decode([String: String].self, from: json)
        } catch {
            throw ContentImportError(message: "A Plover dictionary must be a JSON object mapping outline strings to translations.")
        }
        let valid = rows.keys.sorted().compactMap { notation -> Entry? in
            guard let outline = Outline(notation), outline.strokes.count <= 32, let translation = rows[notation],
                  translation.count <= 500 else { return nil }
            return Entry(outline: outline, translation: translation)
        }
        guard !valid.isEmpty else { throw ContentImportError(message: "No usable steno outlines were found in the dictionary.") }
        self.name = name
        entries = valid
        discardedOutlines = rows.count - valid.count
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        revision = "plover:" + ContentRevision.id(try encoder.encode(valid))
    }
}

public struct ResolvedLexeme: Equatable, Sendable {
    public let text: String
    public let outlines: [Outline]

    public var preferredOutline: Outline? { outlines.first }
}

public struct DictionaryResolver: Sendable {
    public let revision: String
    public let conflictingOutlines: Int
    public let contextDependentOutlines: Int
    private let reverse: [String: ResolvedLexeme]

    /// Dictionaries are ordered highest priority first. A high-priority formatting command
    /// still shadows the same outline in lower dictionaries.
    public init(dictionaries: [PloverDictionary]) {
        revision = "stack:" + ContentRevision.id(Data(dictionaries.map(\.revision).joined(separator: "\n").utf8))
        var effective: [Outline: (translation: String, priority: Int)] = [:]
        var claimed = Set<Outline>()
        var conflicts = Set<Outline>()
        for (priority, dictionary) in dictionaries.enumerated() {
            let groups = Dictionary(grouping: dictionary.entries, by: \.outline)
            for (outline, rows) in groups {
                let translations = Set(rows.map(\.translation))
                if claimed.insert(outline).inserted {
                    if translations.count == 1, let translation = translations.first {
                        effective[outline] = (translation, priority)
                    } else {
                        conflicts.insert(outline)
                    }
                } else if translations.count != 1 || effective[outline]?.translation != translations.first {
                    conflicts.insert(outline)
                }
            }
        }
        conflictingOutlines = conflicts.count
        var indexed: [String: [(outline: Outline, text: String, priority: Int)]] = [:]
        var contextual = 0
        for (outline, value) in effective {
            guard Self.isPlain(value.translation) else {
                contextual += 1
                continue
            }
            let text = value.translation.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            indexed[text.lowercased(), default: []].append((outline, text, value.priority))
        }
        contextDependentOutlines = contextual
        reverse = indexed.mapValues { options in
            let sorted = options.sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                if lhs.outline.strokes.count != rhs.outline.strokes.count {
                    return lhs.outline.strokes.count < rhs.outline.strokes.count
                }
                return lhs.outline.notation < rhs.outline.notation
            }
            return ResolvedLexeme(text: sorted[0].text, outlines: sorted.map(\.outline))
        }
    }

    private static func isPlain(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.hasPrefix("=") && !trimmed.hasPrefix("~")
            && !value.contains { "{}\\\n\r\t".contains($0) }
    }

    public func lookup(_ text: String) -> ResolvedLexeme? {
        let key = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        return reverse[key]
    }

    public func exercises(limit: Int, maximumStrokes: Int) -> [ExerciseDefinition] {
        guard limit > 0, maximumStrokes > 0 else { return [] }
        let sorted = reverse.keys.sorted { lhs, rhs in
            lhs.count == rhs.count ? lhs < rhs : lhs.count < rhs.count
        }
        return sorted.lazy.compactMap { key -> ExerciseDefinition? in
            guard let item = reverse[key], item.text.count <= 140 else { return nil }
            let accepted = item.outlines.filter { $0.strokes.count <= maximumStrokes }.prefix(30)
            guard let first = accepted.first else { return nil }
            let phrase = key.contains(" ")
            let domain: SkillDomain = phrase ? .connectedWriting : .word
            let skill = SkillDefinition(id: (phrase ? "phrase:" : "word:") + key, label: item.text, domain: domain)
            return ExerciseDefinition(id: "personal:" + key, cue: item.text,
                                      target: PracticeTarget(mode: .alternativeOutlines, text: item.text, outlines: Array(accepted)),
                                      skills: [skill], source: "Personal Plover dictionaries", hints: .introduceOutline,
                                      difficulty: phrase || first.strokes.count > 1 ? 4 : 3, utility: 0.6,
                                      dictionaryRevision: revision)
        }.prefix(limit).map { $0 }
    }
}
