import Foundation

extension LearnerModel {
    func theoryCoaching(from exercises: [ExerciseDefinition], excludingRecent ids: [String],
                        device: String?) -> AdaptiveRecommendation? {
        let misses = transferResults.values.compactMap { item -> (WordTransfer, SkillObservation)? in
            guard let last = item.result.last, !last.correct, last.assistance == .none,
                  device == nil || last.deviceProfile == device else { return nil }
            return (item.lesson, last)
        }.sorted { $0.1.opportunity > $1.1.opportunity }

        for (lesson, miss) in misses {
            let key = lesson.contrast.key
            let pattern = lesson.contrast.focus.strokes[0].mask
            guard let concept = exercises.first(where: { exercise in
                guard let chord = exercise.target.outlines.first?.strokes.first else { return false }
                return exercise.instruction != nil && chord.mask & key.bit != 0 && chord.mask & ~pattern == 0
                    && !ids.contains(exercise.id) && (instructionExposures[exercise.id].map { $0 < miss.date } ?? true)
            }) else { continue }
            return AdaptiveRecommendation(exercise: concept, reason: .theoryCoaching,
                                          explanation: "The contrast chords worked, but “\(lesson.word)” was harder. Review how Lapwing builds this sound.",
                                          showInitialHint: true)
        }
        return nil
    }

    func connectedApplication(from exercises: [ExerciseDefinition], excludingRecent ids: [String], at date: Date,
                              maximumAge: TimeInterval) -> AdaptiveRecommendation? {
        let successes = transferResults.values.compactMap { item -> (WordTransfer, SkillObservation)? in
            guard let last = item.result.last, last.correct, last.assistance == .none,
                  item.result.firstIndependentSuccess != nil,
                  date.timeIntervalSince(last.date) <= maximumAge else { return nil }
            return (item.lesson, last)
        }.sorted { $0.1.opportunity > $1.1.opportunity }

        for (lesson, attempt) in successes {
            guard (instructionExposures["connected:" + lesson.skillID].map { $0 < attempt.date } ?? true),
                  var exercise = exercises.first(where: { candidate in
                      candidate.delivery == .visual && candidate.target.mode == .translatedText
                          && candidate.target.isConnectedText && candidate.target.caseSensitive != true
                          && !ids.contains(candidate.id) && instructionExposures[candidate.id] == nil
                          && candidate.skills.allSatisfy { skills[$0.id] == nil }
                          && Self.words(in: candidate.target.text).contains(lesson.word)
                  }) else { continue }
            exercise.connectedPracticeSourceID = lesson.skillID
            return AdaptiveRecommendation(exercise: exercise, reason: .connectedApplication,
                                          explanation: "You wrote “\(lesson.word)” on its own. Now use it in a full sentence.",
                                          showInitialHint: false)
        }
        return nil
    }

    private static func words(in text: String?) -> [String] {
        text?.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty } ?? []
    }
}

extension AdaptiveTrainer {
    func readyForIndependentIntroduction(_ exercise: ExerciseDefinition, learner: LearnerModel) -> Bool {
        guard exercise.target.text != nil, let prerequisites = exercise.skills.first?.prerequisites,
              !prerequisites.isEmpty else { return false }
        return prerequisites.allSatisfy {
            learner.skills[$0]?.estimate(.motor).standing(learner.parameters) == .strong
        }
    }

    public func shouldRevealPartialHint(for exercise: ExerciseDefinition, learner: LearnerModel, afterMisses misses: Int) -> Bool {
        let established = exercise.skills.contains {
            learner.skills[$0.id]?.estimate(.recall).standing(learner.parameters) == .strong
        }
        return misses >= (established ? parameters.establishedSkillHintMisses : 1)
    }
}
