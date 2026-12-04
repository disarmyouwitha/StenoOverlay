import Foundation

enum AdvancedContent {
    private static let copySentences = [
        "The train arrived a few minutes early.",
        "Please check the date before you send the form.",
        "We can review the notes after lunch.",
        "The report is ready for the team to read.",
        "Take the next left and meet us at the station.",
        "The meeting ended earlier than anyone expected.",
        "I will leave a copy of the schedule at the front desk.",
        "We tested the new keyboard on both computers this morning."
    ]

    private static let dictationSentences = [
        "Please leave the window open.",
        "I sent the letter this morning.",
        "The new plan works for everyone.",
        "We can start when you are ready.",
        "She wrote the address on a piece of paper.",
        "The library closes early on Friday.",
        "I will call the office before leaving.",
        "The next train stops at the central station."
    ]

    private static let codeSnippets = [
        "git status", "npm run build", "items.count", "value != nil", "let ready = true",
        "if ready { start() }", "print(\"hello\")", "return values[0]", "result?.value", "first + second"
    ]

    static func exercises(for drill: PracticeDrill, selection: ExerciseSelectionPolicy = .ordered) -> [ExerciseDefinition] {
        let items: [String]
        let code = drill == .programming
        let audio = drill == .dictation
        let activity: String
        switch drill {
        case .sentences: items = copySentences; activity = "sentences"
        case .dictation: items = dictationSentences; activity = "dictation"
        case .programming: items = codeSnippets; activity = "programming"
        default: return []
        }
        return items.enumerated().map { index, text in
            let skill = SkillDefinition(id: "\(activity):\(index + 1)", label: text, domain: .connectedWriting)
            return ExerciseDefinition(id: skill.id, cue: audio ? "Short dictation" : text,
                                      target: PracticeTarget(mode: .translatedText, text: text, caseSensitive: code),
                                      skills: [skill], source: "StenoOverlay \(activity)", selection: selection,
                                      difficulty: (code || audio ? 4 : 3) + (index < 4 ? 0 : 1), utility: 0.68,
                                      delivery: audio ? .localDictation : .visual)
        }
    }

    static let adaptive = exercises(for: .sentences, selection: .adaptivePool) + exercises(for: .dictation, selection: .adaptivePool)
}
