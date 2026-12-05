import Foundation

public enum FoundationStage: Int, Codable, Sendable {
    case letters = 1, combinations, starterWords, openPractice

    var label: String {
        switch self {
        case .letters: return "single keys"
        case .combinations: return "short chords"
        case .starterWords: return "short words"
        case .openPractice: return "regular practice"
        }
    }
}

struct FoundationPacing {
    let stage: FoundationStage
    let correct: Int
    let total: Int
    let struggling: Bool

    static func evaluate(exercises: [ExerciseDefinition], learner: LearnerModel, parameters: AdaptiveParameters) -> Self {
        let requirements: [(FoundationStage, Int)] = [
            (.letters, parameters.letterVariety),
            (.combinations, parameters.combinationVariety),
            (.starterWords, parameters.starterWordVariety)
        ]
        for (stage, minimumVariety) in requirements {
            let ids = Set(exercises.filter { $0.foundationStage == stage }.compactMap { $0.skills.first?.id })
            guard !ids.isEmpty else { continue }
            let histories = ids.compactMap { learner.skills[$0] }
            let observations = histories.flatMap(\.latest).sorted { $0.opportunity < $1.opportunity }
            let sample = observations.suffix(parameters.foundationWindow)
            let correct = sample.filter(\.correct).count
            let successes = histories.filter { $0.latest.contains(where: \.correct) }.count
            let accuracy = Double(correct) / Double(max(1, sample.count))
            if sample.count < parameters.foundationMinimumAttempts || successes < min(minimumVariety, ids.count)
                || accuracy < parameters.foundationAdvanceAccuracy {
                let struggling = sample.count >= parameters.foundationMinimumAttempts && accuracy < parameters.investigateBelow
                return Self(stage: stage, correct: correct, total: sample.count, struggling: struggling)
            }
        }
        return Self(stage: .openPractice, correct: 0, total: 0, struggling: false)
    }

    func allows(_ exercise: ExerciseDefinition) -> Bool {
        if stage == .openPractice { return true }
        if exercise.contrast != nil { return stage != .letters }
        return exercise.foundationStage.map { $0.rawValue <= stage.rawValue } ?? false
    }

    var guidance: String {
        if struggling {
            return "Back to \(stage.label) for now. \(correct) of your last \(total) at this step were right on the first try."
        }
        switch stage {
        case .letters: return "Start with single keys before joining them into chords."
        case .combinations: return "Practice short chords by joining an initial, a vowel, or a final."
        case .starterWords: return "Practice short words using the chords you’ve been building."
        case .openPractice: return ""
        }
    }
}
