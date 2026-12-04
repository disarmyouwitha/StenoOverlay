import Foundation

enum AdaptiveCatalog {
    static let theory: any TheoryProvider = LapwingTheory(bundledOutlines: DrillPrompt.lapwingOutlines)

    static let exercises: [ExerciseDefinition] = {
        let vocabulary = theory.vocabularyExercises(for: Array(PracticeWords.bundled.ranked.prefix(300)), maximumStrokes: 1)
        return (theory.foundationExercises() + vocabulary).filter { exercise in
            !exercise.target.outlines.contains { DrillShortcut(rawValue: $0.notation) != nil }
        }
    }()
}
