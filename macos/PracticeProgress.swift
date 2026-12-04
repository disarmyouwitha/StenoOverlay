import Foundation

struct WordRecord: Codable {
    private(set) var completed = 0
    private(set) var firstTry = 0
    private(set) var misses = 0
    private(set) var recentDifficulty = 0.0
    private(set) var usualSeconds = 0.0

    var isTrouble: Bool {
        recentDifficulty >= 0.28 || (completed >= 2 && usualSeconds > 5)
    }

    var isStrong: Bool {
        completed >= 3 && !isTrouble && Double(firstTry) / Double(completed) >= 0.8
    }

    var priority: Double { recentDifficulty + min(usualSeconds / 15, 1) }

    mutating func record(correct: Bool, onFirstTry: Bool, elapsed: Double?) {
        if correct {
            completed += 1
            if onFirstTry { firstTry += 1 }
            if let elapsed {
                let measured = min(max(elapsed, 0), 30)
                usualSeconds = usualSeconds == 0 ? measured : 0.75 * usualSeconds + 0.25 * measured
            }
            recentDifficulty *= onFirstTry ? 0.68 : 0.88
        } else {
            misses += 1
            recentDifficulty += (1 - recentDifficulty) * 0.42
        }
    }
}

struct PracticeRound: Codable {
    let date: Date
    let template: String
    let completed: Int
    let firstTry: Int
    let attempts: Int

    var accuracy: Int { completed == 0 ? 0 : Int((100 * Double(firstTry) / Double(completed)).rounded()) }
}

struct PracticeProgress: Codable {
    static let storageKey = "practiceProgress.v1"
    private(set) var words: [String: WordRecord] = [:]
    private(set) var rounds: [PracticeRound] = []

    var trouble: [(word: String, record: WordRecord)] {
        words.filter { $0.value.isTrouble }.sorted {
            $0.value.priority == $1.value.priority ? $0.key < $1.key : $0.value.priority > $1.value.priority
        }.map { ($0.key, $0.value) }
    }

    var strong: [(word: String, record: WordRecord)] {
        words.filter { $0.value.isStrong }.sorted {
            $0.value.firstTry == $1.value.firstTry ? $0.key < $1.key : $0.value.firstTry > $1.value.firstTry
        }.map { ($0.key, $0.value) }
    }

    var practicedCount: Int { words.count }

    mutating func record(word: String, correct: Bool, onFirstTry: Bool, elapsed: Double?) {
        words[word, default: WordRecord()].record(correct: correct, onFirstTry: onFirstTry, elapsed: elapsed)
    }

    mutating func finish(_ round: PracticeRound) {
        rounds.insert(round, at: 0)
        if rounds.count > 180 { rounds.removeLast() }
    }

    private static func storageKey(studentID: String) -> String {
        studentID == EventStore.localStudent ? storageKey : storageKey + "." + studentID
    }

    static func load(defaults: UserDefaults = .standard, studentID: String = EventStore.localStudent) -> Self {
        guard let data = defaults.data(forKey: storageKey(studentID: studentID)),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    func save(defaults: UserDefaults = .standard, studentID: String = EventStore.localStudent) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey(studentID: studentID))
        }
    }
}
