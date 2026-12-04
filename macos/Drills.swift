import Foundation

struct DrillPrompt: Equatable {
    let cue: String
    let outline: String
    let word: String?
    let hint: String?

    init(_ outline: String, cue: String? = nil) {
        self.outline = outline
        self.cue = cue ?? outline
        self.word = cue?.lowercased()
        hint = cue == nil ? nil : outline
    }

    init(word: String) {
        cue = word
        outline = word
        self.word = word
        hint = Self.lapwingOutlines[word]
    }

    private static let lapwingOutlines: [String: String] = {
        guard let url = Bundle.main.url(forResource: "LapwingOutlines", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let outlines = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return outlines
    }()
}

struct PracticeWords: Decodable {
    let ranked: [String]
    let rhymes: [[String]]

    static let bundled: Self = {
        if let url = Bundle.main.url(forResource: "PracticeWords", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let words = try? JSONDecoder().decode(Self.self, from: data) {
            return words
        }
        return Self(ranked: [], rhymes: [])
    }()
}

enum PracticeDrill: String, CaseIterable, Identifiable {
    case bothHands = "Both hands"
    case fingers = "Finger drills"
    case vowels = "Vowel chords"
    case oneStroke = "One-stroke words"
    case commonWords = "Common words"
    case rhyme = "Rhyme"
    case trouble = "Trouble words"

    var id: Self { self }

    func adjacent(by offset: Int) -> Self {
        let drills = Self.allCases
        guard let index = drills.firstIndex(of: self) else { return self }
        return drills[(index + offset + drills.count) % drills.count]
    }

    var usesTranslatedInput: Bool {
        self == .commonWords || self == .rhyme || self == .trouble
    }

    func prompts(wordLimit: Int = 300, roundSize: Int = 20, progress: PracticeProgress = .init(),
                 words: PracticeWords = .bundled) -> [DrillPrompt] {
        switch self {
        case .bothHands:
            let left = ["S", "T", "K", "P", "W", "H", "R", "A", "O"]
            let right = ["E", "U", "-F", "-R", "-P", "-B", "-L", "-G", "-T", "-S", "-D", "-Z"]
            return (Self.randomKeys(from: left, count: 25) + Self.randomKeys(from: right, count: 25))
                .shuffled().map { DrillPrompt($0) }
        case .fingers:
            let columns = ["ST", "TK", "PW", "HR", "-FR", "-PB", "-LG", "-TS", "-DZ", "S-R", "H-T", "TK-PB"]
            return Self.randomKeys(from: columns, count: 20).map { DrillPrompt($0) }
        case .vowels:
            return ["AO", "EU", "AE", "AOE", "AOEU", "SA", "OE", "AF", "TO", "RET"]
                .map { DrillPrompt($0) }
        case .oneStroke:
            return Array(Self.oneStrokePool.shuffled().prefix(30))
        case .commonWords:
            let pool = Array(words.ranked.prefix(wordLimit))
            let review = Array(progress.trouble.map(\.word).filter { pool.contains($0) }.prefix(roundSize / 3))
            let other = pool.filter { !review.contains($0) }.shuffled().prefix(roundSize - review.count)
            return (review + other).shuffled().map(DrillPrompt.init(word:))
        case .rhyme:
            return words.rhymes.filter { $0.count >= 5 }.shuffled().prefix(6).flatMap { family in
                family.shuffled().prefix(5).map(DrillPrompt.init(word:))
            }
        case .trouble:
            return progress.trouble.prefix(roundSize).map { DrillPrompt(word: $0.word) }.shuffled()
        }
    }

    private static let oneStrokePool: [DrillPrompt] = {
        guard let url = Bundle.main.url(forResource: "OneStrokeDrill", withExtension: "tsv"),
              let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return data.split(whereSeparator: \.isNewline).compactMap { row in
            let fields = row.split(separator: "\t", maxSplits: 1)
            guard let outline = fields.first else { return nil }
            let cue = fields.dropFirst().first.map(String.init)
            return DrillPrompt(String(outline), cue: cue)
        }
    }()

    private static func randomKeys(from bank: [String], count: Int) -> [String] {
        var result: [String] = []
        while result.count < count {
            var next = bank.shuffled()
            if let last = result.last, next.first == last { next.swapAt(0, 1) }
            result.append(contentsOf: next)
        }
        return Array(result.prefix(count))
    }
}

enum DrillShortcut: String {
    case restart = "R-R"
    case previous = "#-T"
    case next = "S-S"
}

struct DrillRun {
    struct Attempt {
        let prompt: DrillPrompt
        let correct: Bool
        let firstTry: Bool
        let elapsed: Double
    }

    let prompts: [DrillPrompt]
    private(set) var completed = 0
    private(set) var attempts = 0
    private(set) var firstTry = 0
    private(set) var missedStroke: String?
    private var attemptsOnPrompt = 0
    private var began = ProcessInfo.processInfo.systemUptime

    init(_ drill: PracticeDrill) {
        self.init(prompts: drill.prompts())
    }

    init(prompts: [DrillPrompt]) {
        self.prompts = prompts
    }

    var current: DrillPrompt? { prompts.indices.contains(completed) ? prompts[completed] : nil }

    mutating func resumeTiming() {
        began = ProcessInfo.processInfo.systemUptime
    }

    @discardableResult mutating func submit(_ answer: String) -> Attempt? {
        guard let current else { return nil }
        attempts += 1
        let correct = answer == current.outline
        let first = attemptsOnPrompt == 0
        let elapsed = max(0, ProcessInfo.processInfo.systemUptime - began)
        attemptsOnPrompt += 1
        if correct {
            completed += 1
            if first { firstTry += 1 }
            missedStroke = nil
            attemptsOnPrompt = 0
            resumeTiming()
        } else {
            missedStroke = answer
        }
        return Attempt(prompt: current, correct: correct, firstTry: first, elapsed: elapsed)
    }
}
