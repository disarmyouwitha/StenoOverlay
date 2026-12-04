import Foundation

struct PracticeCheckpoint: Codable {
    let drill: PracticeDrill
    let run: DrillRun
    var manuallyPaused: Bool? = nil
}

extension DrillPrompt {
    func evidenceTarget(translated: Bool) -> PracticeTarget {
        if let recommendation { return recommendation.exercise.target }
        if translated {
            return PracticeTarget(mode: .translatedText, text: word, outlines: hint.flatMap(Outline.init).map { [$0] } ?? [])
        }
        return PracticeTarget(mode: .exactOutline, text: word, outlines: Outline(outline).map { [$0] } ?? [])
    }

    var evidenceSkills: [String] {
        if let recommendation { return recommendation.exercise.skills.map(\.id) }
        if let word { return ["word:" + word] }
        guard let stroke = Stroke(outline) else { return [] }
        if stroke.keys.count == 1, let key = stroke.keys.first { return ["key:" + key.rawValue] }
        return ["chord:" + stroke.notation()]
    }
}

extension EventStore {
    static let localStudent = "local"

    static func openPracticeHistory() throws -> EventStore {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        let folder = support.appendingPathComponent("StenoOverlay", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try EventStore(path: folder.appendingPathComponent("practice.sqlite3").path)
        let source = PracticeProgress.storageKey
        if let data = UserDefaults.standard.data(forKey: source) {
            try store.importLegacyAggregate(data, student: localStudent, source: source)
        }
        return store
    }
}
