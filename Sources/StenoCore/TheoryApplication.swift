import Foundation

public struct TheoryApplication: Codable, Equatable, Sendable {
    public enum Stage: String, Codable, Sendable { case unfamiliarWord, delayedCheck }

    struct ID: Hashable, Sendable {
        let conceptID: String
        let word: String
        let revision: String?
    }

    public let conceptID: String
    public let word: String
    public let example: Outline
    public let dictionaryRevision: String?
    public let stage: Stage

    var id: ID { ID(conceptID: conceptID, word: word, revision: dictionaryRevision) }
}

struct TheoryApplicationResult: Equatable, Sendable {
    var independentApplication: SkillObservation?
    var delayedCheck: SkillObservation?
    var firstAttemptRecorded = false

    mutating func observe(_ observation: SkillObservation, application: TheoryApplication, outline: Outline?,
                          minimumDelay: TimeInterval) {
        let demonstrated = observation.correct && outline == application.example
        switch application.stage {
        case .unfamiliarWord:
            if !firstAttemptRecorded, demonstrated, observation.assistance == .none { independentApplication = observation }
            firstAttemptRecorded = true
        case .delayedCheck:
            if observation.assistance == .none, let previous = independentApplication,
               previous.episodeID != observation.episodeID,
               observation.date.timeIntervalSince(previous.date) >= minimumDelay,
               demonstrated || !observation.correct {
                delayedCheck = observation
            }
        }
    }
}

extension LearnerModel {
    func theoryApplication(from exercises: [ExerciseDefinition], at date: Date, episode: UUID?,
                           excludingRecent ids: [String]) -> AdaptiveRecommendation? {
        let vocabulary = Dictionary(grouping: exercises.filter {
            $0.transferEligible != false && $0.selection == .adaptivePool
                && ($0.target.mode == .exactOutline || $0.target.mode == .alternativeOutlines)
        }) { WordTransfer.wordKey($0.target.text) }
        var newApplication: AdaptiveRecommendation?
        for concept in exercises {
            guard let examples = concept.theoryExamples, let skill = concept.skills.first else { continue }
            let recall = skills[skill.id]?.estimate(.recall).recent.suffix(2)
            let independentlyRecalled = recall?.count == 2 && recall?.allSatisfy(\.correct) == true
            for (word, example) in examples.sorted(by: { $0.key < $1.key }) {
                guard var exercise = vocabulary[word]?.first(where: {
                    $0.target.outlines.first == example && !ids.contains($0.id)
                }) else { continue }
                let id = TheoryApplication.ID(conceptID: skill.id, word: word, revision: exercise.dictionaryRevision)
                let outcome = theoryApplications[id]
                if let first = outcome?.independentApplication, let lastExposure = wordExposures[word],
                   episode != first.episodeID, outcome?.delayedCheck == nil,
                   date.timeIntervalSince(lastExposure) >= parameters.delayedRecallSeconds {
                    exercise.theoryApplication = TheoryApplication(conceptID: skill.id, word: word, example: example,
                                                                   dictionaryRevision: exercise.dictionaryRevision, stage: .delayedCheck)
                    return AdaptiveRecommendation(exercise: exercise, reason: .theoryApplication,
                                                  explanation: "Recall how you used \\(concept.cue.lowercased()) in this word after time away.",
                                                  showInitialHint: false)
                }
                if newApplication == nil, independentlyRecalled, wordExposures[word] == nil {
                    exercise.theoryApplication = TheoryApplication(conceptID: skill.id, word: word, example: example,
                                                                   dictionaryRevision: exercise.dictionaryRevision, stage: .unfamiliarWord)
                    newApplication = AdaptiveRecommendation(exercise: exercise, reason: .theoryApplication,
                                                            explanation: "You recalled \\(concept.cue.lowercased()) twice. Apply it in a new word.",
                                                            showInitialHint: false)
                }
            }
        }
        return newApplication
    }
}
