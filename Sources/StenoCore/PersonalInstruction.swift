import Foundation

extension LearnerModel {
    func theoryCoaching(from exercises: [ExerciseDefinition], excludingRecent ids: [String],
                        device: String?) -> AdaptiveRecommendation? {
        let misses = transferResults.values.compactMap { item -> (WordTransfer, SkillObservation)? in
            guard let last = item.result.last, !last.correct, last.assistance == .full,
                  item.result.lastStage == .guidedCheck, !item.result.lastIncludedFocusKey,
                  firstAttempts - last.opportunity < parameters.recentWindow,
                  device == nil || last.deviceProfile == device else { return nil }
            return (item.lesson, last)
        }.sorted { $0.1.opportunity > $1.1.opportunity }

        for (lesson, miss) in misses {
            let key = lesson.contrast.key
            let pattern = lesson.contrast.focus.strokes[0].mask
            guard let concept = exercises.first(where: { exercise in
                guard let chord = exercise.target.outlines.first?.strokes.first,
                      let domain = exercise.skills.first?.domain, [.initial, .final, .vowel].contains(domain) else { return false }
                return exercise.instruction != nil && chord.mask & key.bit != 0 && chord.mask & ~pattern == 0
                    && !ids.contains(exercise.id) && (instructionExposures[exercise.id].map { $0 < miss.date } ?? true)
            }) else { continue }
            return AdaptiveRecommendation(exercise: concept, reason: .theoryCoaching,
                                          explanation: "Even with the outline, “\(lesson.word)” missed \(key.rawValue). Practice how Lapwing builds this sound.",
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
    func adaptiveAssistance(for exercise: ExerciseDefinition, learner: LearnerModel) -> String? {
        guard exercise.hints == .introduceOutline, exercise.target.requiresRecall, !exercise.target.outlines.isEmpty else { return nil }
        let history = exercise.skills.first.flatMap { learner.skills[$0.id] } ?? SkillHistory()
        guard let last = history.latest.last else {
            return readyForIndependentIntroduction(exercise, learner: learner)
                ? nil : "Use the outline to learn \(exercise.cue)."
        }
        if last.correct { return nil }
        let recent = history.latest.suffix(2)
        if recent.count == 2 && recent.allSatisfy({ !$0.correct && $0.assistance == .none }) {
            return "Review the outline for \(exercise.cue) after two recent unassisted misses."
        }
        let hasWrittenOutline = history.estimate(.recognition).lastSuccess != nil
            || history.estimate(.recall).lastSuccess != nil || history.estimate(.motor).lastSuccess != nil
        return !hasWrittenOutline && last.assistance != .none ? "Try writing \(exercise.cue) with the outline again." : nil
    }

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
