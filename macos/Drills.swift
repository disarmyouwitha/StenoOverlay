import Foundation

struct DrillPrompt: Codable, Equatable {
    let cue: String
    let outline: String
    let word: String?
    let hint: String?
    var recommendation: AdaptiveRecommendation? = nil
    var orderedExercise: ExerciseDefinition? = nil

    var definition: ExerciseDefinition? { recommendation?.exercise ?? orderedExercise }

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

    init(recommendation: AdaptiveRecommendation) {
        let exercise = recommendation.exercise
        cue = exercise.cue
        outline = exercise.target.outlines.first?.notation ?? exercise.target.text ?? ""
        word = exercise.target.text
        hint = recommendation.showInitialHint ? exercise.target.outlines.first?.notation : nil
        self.recommendation = recommendation
    }

    init(exercise: ExerciseDefinition) {
        cue = exercise.cue
        outline = exercise.target.outlines.first?.notation ?? exercise.target.text ?? ""
        word = exercise.target.text
        hint = exercise.hints == .introduceOutline ? exercise.target.outlines.first?.notation : nil
        orderedExercise = exercise
    }

    static let lapwingOutlines: [String: String] = {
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

enum PracticeDrill: String, CaseIterable, Identifiable, Codable {
    case adaptive = "Adaptive Practice"
    case bothHands = "Both hands"
    case fingers = "Finger drills"
    case vowels = "Vowel chords"
    case oneStroke = "One-stroke words"
    case commonWords = "Common words"
    case rhyme = "Rhyme"
    case trouble = "Trouble words"
    case library = "Practice Library"
    case advancedOutlines = "Multistroke words"
    case sentences = "Sentence copying"
    case dictation = "Local dictation"
    case programming = "Programming text"

    var id: Self { self }

    var evidenceID: String {
        switch self {
        case .adaptive: return "adaptive"
        case .bothHands: return "manual.keys"
        case .fingers: return "manual.fingers"
        case .vowels: return "manual.vowels"
        case .oneStroke: return "manual.one-stroke"
        case .commonWords: return "manual.common-words"
        case .rhyme: return "manual.rhyme"
        case .trouble: return "manual.trouble"
        case .library: return "library"
        case .advancedOutlines: return "manual.multistroke"
        case .sentences: return "manual.sentences"
        case .dictation: return "manual.dictation"
        case .programming: return "manual.programming"
        }
    }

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
        case .adaptive, .library:
            return []
        case .advancedOutlines:
            return AdaptiveCatalog.outlines.filter { ($0.target.outlines.first?.strokes.count ?? 1) > 1 }
                .prefix(24).map(DrillPrompt.init(exercise:))
        case .sentences, .dictation, .programming:
            return AdvancedContent.exercises(for: self).map(DrillPrompt.init(exercise:))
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

struct DrillRun: Codable {
    struct Attempt {
        let prompt: DrillPrompt
        let correct: Bool
        let number: Int

        var firstTry: Bool { number == 1 }
    }

    struct CapturedStroke: Codable {
        let stroke: Stroke
        let notation: String
        let input: InputProvenance
        var sincePrompt: TimeInterval? = nil
        var activeDuration: TimeInterval? = nil
    }

    var id = UUID()
    var pendingStrokes: [CapturedStroke]? = nil
    var deliveries: Int? = nil
    private(set) var prompts: [DrillPrompt]
    var adaptiveState: AdaptiveState? = nil
    private(set) var completed = 0
    private(set) var attempts = 0
    private(set) var firstTry = 0
    private(set) var missedStroke: String?
    private var skipped: Int? = nil
    private(set) var revealedAssistance: Assistance? = nil
    private(set) var automaticFullOutline: Bool? = nil
    private var attemptsOnPrompt = 0

    init(_ drill: PracticeDrill) {
        self.init(prompts: drill.prompts())
    }

    init(prompts: [DrillPrompt]) {
        self.prompts = prompts
    }

    var nextAttemptNumber: Int { attemptsOnPrompt + 1 }

    var promptIndex: Int { completed + (skipped ?? 0) }

    var current: DrillPrompt? {
        if adaptiveState != nil { return prompts.first }
        return prompts.indices.contains(promptIndex) ? prompts[promptIndex] : nil
    }

    mutating func replaceAdaptivePrompt(_ prompt: DrillPrompt?, state: AdaptiveState) {
        adaptiveState = state
        prompts = prompt.map { [$0] } ?? []
    }

    var assistance: Assistance {
        if current?.hint != nil { return .full }
        return revealedAssistance ?? .none
    }

    mutating func reveal(_ level: Assistance, automaticFullOutline: Bool = false) {
        revealedAssistance = level
        self.automaticFullOutline = automaticFullOutline
    }

    mutating func skip() {
        guard current != nil else { return }
        skipped = (skipped ?? 0) + 1
        clearAttempt()
    }

    private mutating func clearAttempt() {
        missedStroke = nil
        attemptsOnPrompt = 0
        revealedAssistance = nil
        automaticFullOutline = nil
        pendingStrokes = nil
        deliveries = nil
    }

    mutating func submit(_ answer: String, correct: Bool) -> Attempt? {
        guard let current else { return nil }
        attempts += 1
        attemptsOnPrompt += 1
        let attempt = Attempt(prompt: current, correct: correct, number: attemptsOnPrompt)
        if correct {
            completed += 1
            if attempt.firstTry { firstTry += 1 }
            clearAttempt()
        } else {
            missedStroke = answer
        }
        return attempt
    }
}
