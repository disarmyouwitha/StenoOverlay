import Foundation

public struct TheoryAttribution: Codable, Equatable, Sendable {
    public let creator: String
    public let license: String
    public let resource: String
}

public struct TheoryConcept: Equatable, Sendable {
    public let skill: SkillDefinition
    public let example: Outline
    public let difficulty: Int
    public let instruction: String
    public var applicationExamples: [String: Outline] = [:]
}

public protocol TheoryProvider: Sendable {
    var identifier: String { get }
    var attribution: TheoryAttribution { get }
    var keys: [StenoPhysicalKey] { get }
    var concepts: [TheoryConcept] { get }
    var skillGraph: SkillGraph { get }
    func recommendedOutline(for text: String) -> Outline?
    func foundationExercises() -> [ExerciseDefinition]
    func vocabularyExercises(for words: [String], maximumStrokes: Int) -> [ExerciseDefinition]
}

public struct LapwingTheory: TheoryProvider {
    public let identifier = "lapwing"
    public static let outlineRevision = "lapwing:4ac5d53cf039a2b1f4c484456663c85e7df4e859"
    public let attribution = TheoryAttribution(
        creator: "Aerick (Lapwing AIO)", license: "MIT",
        resource: "https://github.com/aerickt/plover-lapwing-aio/tree/4ac5d53cf039a2b1f4c484456663c85e7df4e859")
    private let outlines: [String: String]

    public init(bundledOutlines: [String: String]) { outlines = bundledOutlines }

    public var keys: [StenoPhysicalKey] { StenoPhysicalKey.allCases }

    // Each application is checked against its complete bundled outline and the active dictionary.
    private static let applications: [String: [String: String]] = [
        "initial:TPH": ["net": "TPHET", "night": "TPHAOEUT"],
        "initial:SH": ["ship": "SHEUP", "shop": "SHOP"],
        "initial:ST": ["state": "STAEUT", "start": "START"],
        "vowel:EU": ["sit": "SEUT", "pick": "PEUBG"],
        "vowel:AEU": ["late": "HRAEUT", "taste": "TAEUFT"],
        "final:-BG": ["back": "PWABG", "week": "WAOEBG"],
        "final:-PBG": ["ring": "REUPBG", "thing": "THEUPBG"],
        "final:-FT": ["host": "HOEFT", "coast": "KOEFT"],
        "suffix:-D": ["added": "AD/-D", "contained": "TAEUPB/-D"],
        "suffix:-S": ["days": "TKAEU/-S", "functions": "TPUPBGS/-S"]
    ]

    public static var applicationVocabulary: [String] {
        Set(applications.values.flatMap { $0.keys }).sorted()
    }

    public var concepts: [TheoryConcept] {
        [
            ("initial", "Initial B", "PW", SkillDomain.initial, 2, "Write left P and W together for the B sound at the start of a word."),
            ("initial", "Initial D", "TK", .initial, 2, "Write left T and K together for the D sound at the start of a word."),
            ("initial", "Initial F", "TP", .initial, 2, "Write left T and P together for initial F. Right-bank F belongs after the vowel."),
            ("initial", "Initial L", "HR", .initial, 2, "Write left H and R together for initial L. Use right-bank L for a final L sound."),
            ("initial", "Initial M", "PH", .initial, 2, "Write left P and H together for M before a vowel."),
            ("initial", "Initial N", "TPH", .initial, 2, "Start net or night with left T, P, and H together for N."),
            ("initial", "Initial SH", "SH", .initial, 2, "Combine left S and H for the sound at the start of ship."),
            ("initial", "Initial ST", "ST", .initial, 2, "Press left S and T together for the cluster at the start of state."),
            ("final", "Final T", "-T", .final, 2, "Add the right-bank T to the vowel chord for a final T sound. Left T goes before the vowel."),
            ("final", "Final S", "-S", .final, 2, "Use right-bank S for a final S sound. Left S goes before the vowel."),
            ("final", "Final N", "-PB", .final, 2, "Add right-bank P and B together for N after the vowel."),
            ("final", "Final M", "-PL", .final, 2, "Add right-bank P and L together for M after the vowel."),
            ("final", "Final K", "-BG", .final, 2, "Write right B and G together for the sound at the end of back."),
            ("final", "Final NG", "-PBG", .final, 3, "Use right P, B, and G for the ending sound in ring."),
            ("final", "Final ST", "-FT", .final, 2, "Use right F and T for the ending of host or coast. Lapwing also has other ST outlines."),
            ("vowel", "Short I", "EU", .vowel, 2, "Press E and U together for the vowel in sit."),
            ("vowel", "Long A", "AEU", .vowel, 3, "Press A, E, and U together for the vowel in late."),
            ("vowel", "Long I", "AOEU", .vowel, 3, "Press all four vowel keys for the vowel sound in words such as time."),
            ("brief", "Brief for ‘the’", "-T", .brief, 2, "A stroke with only right T is the Lapwing brief for ‘the’."),
            ("suffix", "Separate ‘ed’ suffix", "-D", .theory, 3, "Write the base word, release it, then write right D on its own. In added, the two strokes are AD/-D."),
            ("suffix", "Separate plural ‘s’ suffix", "-S", .theory, 3, "Write the base word, release it, then write right S on its own. Try the sequence TKAEU/-S for days.")
        ].compactMap { category, cue, notation, domain, difficulty, instruction in
            guard let outline = Outline(notation), let stroke = outline.strokes.first else { return nil }
            let skill = SkillDefinition(id: "lapwing.\(category):\(notation)", label: cue, domain: domain,
                                        prerequisites: stroke.keys.map { SkillDefinition.key($0).id })
            let verified = (Self.applications["\(category):\(notation)"] ?? [:]).compactMapValues(Outline.init)
                .filter { word, outline in recommendedOutline(for: word) == outline }
            return TheoryConcept(skill: skill, example: outline, difficulty: difficulty,
                                 instruction: instruction, applicationExamples: verified)
        }
    }

    public var skillGraph: SkillGraph {
        SkillGraph(keys.map(SkillDefinition.key) + concepts.map(\.skill))
    }

    public func recommendedOutline(for text: String) -> Outline? {
        outlines[text.lowercased()].flatMap(Outline.init)
    }

    public func foundationExercises() -> [ExerciseDefinition] {
        let individual = keys.filter { $0 != .number && $0 != .star }.compactMap { key -> ExerciseDefinition? in
            let stroke = Stroke(keys: [key])
            guard let outline = Outline(strokes: [stroke]) else { return nil }
            let skill = SkillDefinition.key(key)
            var exercise = ExerciseDefinition(id: skill.id, cue: stroke.notation(),
                                      target: PracticeTarget(mode: .exactOutline, outlines: [outline]), skills: [skill],
                                      source: "StenoOverlay foundations", difficulty: 1, utility: 0.85)
            exercise.foundationStage = .letters
            return exercise
        }
        let starterCombinations: Set = ["KA", "RA", "HA", "PA", "SA", "AT", "ET", "AP", "AR", "KE", "RE", "HE"]
        let combinations = ["ST", "TK", "PW", "HR", "-FR", "-PB", "-LG", "-TS", "-DZ", "AO", "EU", "AE",
                            "AOE", "AOEU", "SA", "OE", "AF", "TO", "RET", "AT", "ET", "AFT", "S-R", "H-T", "TK-PB", "KA", "RA", "HA", "PA", "AP", "APB", "AR", "KE", "RE", "HE"]
        let chords = combinations.compactMap { notation -> ExerciseDefinition? in
            guard let outline = Outline(notation), let stroke = outline.strokes.first else { return nil }
            let skill = SkillDefinition.chord(stroke)
            var exercise = ExerciseDefinition(id: skill.id, cue: outline.notation,
                                      target: PracticeTarget(mode: .exactOutline, outlines: [outline]), skills: [skill],
                                      source: "StenoOverlay foundations", difficulty: 2, utility: starterCombinations.contains(notation) ? 0.91 : 0.72)
            exercise.foundationStage = .combinations
            return exercise
        }
        let theory = concepts.map { concept in
            var exercise = ExerciseDefinition(id: concept.skill.id, cue: concept.skill.label,
                               target: PracticeTarget(mode: .exactOutline, outlines: [concept.example], recallCue: concept.skill.label),
                               skills: [concept.skill], source: "StenoOverlay Lapwing concepts", hints: .introduceOutline,
                               difficulty: concept.difficulty, utility: 0.70, theoryID: identifier)
            exercise.instruction = concept.instruction
            if !concept.applicationExamples.isEmpty { exercise.theoryExamples = concept.applicationExamples }
            if concept.difficulty == 2 { exercise.foundationStage = .combinations }
            return exercise
        }
        return individual + chords + theory
    }

    public func vocabularyExercises(for words: [String], maximumStrokes: Int) -> [ExerciseDefinition] {
        words.enumerated().compactMap { index, word in
            guard let outline = recommendedOutline(for: word), outline.strokes.count <= maximumStrokes else { return nil }
            let commonKeys = Set(outline.strokes.flatMap(\.keys)).sorted { $0.rawValue < $1.rawValue }
            let skill = SkillDefinition(id: "word:" + word, label: word, domain: .word,
                                        prerequisites: commonKeys.map { SkillDefinition.key($0).id })
            return ExerciseDefinition(id: "lapwing.word." + word, cue: word,
                                      target: PracticeTarget(mode: .exactOutline, text: word, outlines: [outline]),
                                      skills: [skill], source: "Bundled Lapwing outlines", hints: .introduceOutline,
                                      difficulty: outline.strokes.count == 1 ? 3 : 4,
                                      utility: max(0.45, 1 - Double(index) / 600),
                                      theoryID: identifier, dictionaryRevision: Self.outlineRevision)
        }
    }
}
