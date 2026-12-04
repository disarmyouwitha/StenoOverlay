import Foundation

struct PracticeCheckpoint: Codable {
    let drill: PracticeDrill
    let run: DrillRun
    var manuallyPaused: Bool? = nil
    var librarySetID: String? = nil

    // Keep writing to the last-used checkpoint slot from builds that offered profiles.
    static func historyID(from defaults: UserDefaults) -> String {
        struct PreviousSelection: Decodable { let activeID: String }
        guard let stored = defaults.data(forKey: "localPracticeProfiles.v1"),
              let id = try? JSONDecoder().decode(PreviousSelection.self, from: stored).activeID,
              UUID(uuidString: id) != nil else { return EventStore.localStudent }
        return id
    }
}

extension DrillPrompt {
    func evidenceTarget(translated: Bool) -> PracticeTarget {
        if let definition { return definition.target }
        if translated {
            return PracticeTarget(mode: .translatedText, text: word, outlines: hint.flatMap(Outline.init).map { [$0] } ?? [])
        }
        return PracticeTarget(mode: .exactOutline, text: word, outlines: Outline(outline).map { [$0] } ?? [])
    }

    var evidenceSkills: [String] {
        if let definition { return definition.skills.map(\.id) }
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
