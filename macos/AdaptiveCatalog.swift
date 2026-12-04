import Foundation

enum AdaptiveCatalog {
    static let exercises = foundations + vocabulary

    private static let foundations: [ExerciseDefinition] = {
        let keys = StenoPhysicalKey.allCases.filter { $0 != .number && $0 != .star }
        let individual = keys.compactMap { key -> ExerciseDefinition? in
            let stroke = Stroke(keys: [key])
            guard let outline = Outline(strokes: [stroke]) else { return nil }
            let skill = SkillDefinition.key(key)
            return ExerciseDefinition(id: skill.id, cue: stroke.notation(),
                                      target: PracticeTarget(mode: .exactOutline, outlines: [outline]), skills: [skill],
                                      source: "StenoOverlay foundations", difficulty: 1, utility: 0.85)
        }
        let chords = ["ST", "TK", "PW", "HR", "-FR", "-PB", "-LG", "-TS", "-DZ", "AO", "EU", "AE",
                      "AOE", "AOEU", "SA", "OE", "AF", "TO", "RET", "AT", "ET", "AFT", "S-R", "H-T", "TK-PB"]
        return individual + chords.compactMap { notation in
            guard let outline = Outline(notation), let stroke = outline.strokes.first else { return nil }
            let skill = SkillDefinition.chord(stroke)
            return ExerciseDefinition(id: skill.id, cue: outline.notation,
                                      target: PracticeTarget(mode: .exactOutline, outlines: [outline]), skills: [skill],
                                      source: "StenoOverlay foundations", difficulty: 2, utility: 0.72)
        }
    }()

    private static let vocabulary: [ExerciseDefinition] = {
        PracticeWords.bundled.ranked.prefix(300).enumerated().compactMap { index, word in
            guard let spelling = DrillPrompt.lapwingOutlines[word], let outline = Outline(spelling),
                  outline.strokes.count == 1, DrillShortcut(rawValue: spelling) == nil else { return nil }
            let keys = outline.strokes.flatMap(\.keys)
            let skill = SkillDefinition(id: "word:" + word, label: word, domain: .word,
                                        prerequisites: keys.map { SkillDefinition.key($0).id })
            return ExerciseDefinition(id: "lapwing.word." + word, cue: word,
                                      target: PracticeTarget(mode: .exactOutline, text: word, outlines: [outline]),
                                      skills: [skill], source: "Bundled Lapwing outlines", hints: .introduceOutline,
                                      difficulty: 3, utility: 1 - Double(index) / 600)
        }
    }()
}
