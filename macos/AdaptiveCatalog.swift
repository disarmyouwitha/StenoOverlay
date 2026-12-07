import Foundation

enum AdaptiveCatalog {
    static let theory: any TheoryProvider = LapwingTheory(bundledOutlines: DrillPrompt.lapwingOutlines.merging([
        "hat": "HAT", "bat": "PWAT", "mat": "PHAT", "pet": "PET", "bet": "PWET"
    ]) { bundled, _ in bundled })

    private static let starterWords = ["cat", "rat", "hat", "sat", "bat", "mat", "fat", "pat", "pet", "bet", "met", "set"]

    static let outlines: [ExerciseDefinition] = {
        let ranked = Array(PracticeWords.bundled.ranked.prefix(500))
        let added = (starterWords + LapwingTheory.applicationVocabulary).filter { !ranked.contains($0) }
        return theory.vocabularyExercises(for: ranked + added, maximumStrokes: 3).compactMap { exercise in
            guard !exercise.target.outlines.flatMap(\.strokes).contains(where: { DrillShortcut(rawValue: $0.notation()) != nil })
            else { return nil }
            var marked = exercise
            if starterWords.contains(exercise.cue) { marked.foundationStage = .starterWords }
            return marked
        }
    }()

    static let exercises: [ExerciseDefinition] = {
        theory.foundationExercises() + outlines + AdvancedContent.adaptive
    }()
}
