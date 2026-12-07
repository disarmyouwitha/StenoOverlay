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
    private let learner: LearnerModel
    private let readyKeys: Set<StenoPhysicalKey>

    static func evaluate(exercises: [ExerciseDefinition], learner: LearnerModel, parameters: AdaptiveParameters) -> Self {
        let requirements: [(FoundationStage, Int)] = [
            (.letters, parameters.letterVariety),
            (.combinations, parameters.combinationVariety),
            (.starterWords, parameters.starterWordVariety)
        ]
        let stage = requirements.first { stage, minimumVariety in
            let ids = Set(exercises.filter { $0.foundationStage == stage }.compactMap { $0.skills.first?.id })
            guard !ids.isEmpty else { return false }
            let histories = ids.compactMap { learner.skills[$0] }
            let attempts = histories.reduce(0) { $0 + $1.firstTryCount }
            let successful = histories.filter { history in
                history.estimate(.motor).lastSuccess != nil || history.estimate(.recognition).lastSuccess != nil
                    || history.estimate(.recall).lastSuccess != nil
            }.count
            return attempts < parameters.foundationMinimumAttempts || successful < min(minimumVariety, ids.count)
        }?.0 ?? .openPractice

        let readyKeys = Set(StenoPhysicalKey.allCases.filter { key in
            let history = learner.skills[SkillDefinition.key(key).id]
            let practiced = history.map { $0.estimate(.recognition).recent.filter(\.correct).count } ?? 0
            let observed = learner.motorErrors.keys[key]
            return practiced >= 2 || observed.map { $0.expected - $0.missing >= 2 } == true
        })
        return Self(stage: stage, learner: learner, readyKeys: readyKeys)
    }

    func prepared(_ exercise: ExerciseDefinition) -> Bool {
        exercise.target.outlines.contains { outline in
            guard outline.strokes.count == 1, let stroke = outline.strokes.first, stroke.keys.count > 1 else { return false }
            return stroke.keys.allSatisfy(readyKeys.contains)
        }
    }

    func allows(_ exercise: ExerciseDefinition) -> Bool {
        if stage == .openPractice || exercise.contrast != nil || exercise.transfer != nil || exercise.theoryApplication != nil { return true }
        if exercise.skills.first.flatMap({ learner.skills[$0.id] }) != nil { return true }
        if prepared(exercise) { return true }
        return exercise.foundationStage.map { $0.rawValue <= stage.rawValue } ?? false
    }

    func correction(for exercise: ExerciseDefinition, parameters: AdaptiveParameters) -> String? {
        guard let stage = exercise.foundationStage, let id = exercise.skills.first?.id,
              let observations = learner.skills[id]?.latest else { return nil }
        let sample = observations.suffix(max(4, parameters.foundationWindow / 3))
        let misses = sample.filter { !$0.correct }.count
        guard misses >= 2, sample.last?.correct == false,
              Double(sample.count - misses) / Double(sample.count) < parameters.investigateBelow else { return nil }
        return "Revisit \(exercise.cue) in \(stage.label). \(misses) of your last \(sample.count) first attempts missed."
    }
}
