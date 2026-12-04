import Foundation

enum AdaptiveCatalog {
    static let theory: any TheoryProvider = LapwingTheory(bundledOutlines: DrillPrompt.lapwingOutlines)

    static let outlines: [ExerciseDefinition] = theory.vocabularyExercises(
        for: Array(PracticeWords.bundled.ranked.prefix(500)), maximumStrokes: 3
    ).filter { exercise in
        !exercise.target.outlines.flatMap(\.strokes).contains { DrillShortcut(rawValue: $0.notation()) != nil }
    }

    static let exercises: [ExerciseDefinition] = {
        theory.foundationExercises() + outlines + AdvancedContent.adaptive
    }()
}
