import Foundation

public struct WordTransfer: Codable, Equatable, Sendable {
    public enum Stage: String, Codable, Sendable { case newWord, guidedCheck, delayedCheck }

    public let contrast: ChordContrast
    public let stage: Stage
    public let word: String
    public let dictionaryRevision: String?

    var skillID: String { "transfer:\(contrast.groupID):\(word):\(dictionaryRevision ?? "unspecified")" }

    static func wordKey(_ text: String?) -> String? {
        guard let text else { return nil }
        let tokens = text.split(whereSeparator: \.isWhitespace)
        return tokens.count == 1 ? tokens.first?.lowercased() : nil
    }
}

struct TransferResult: Equatable, Sendable {
    var firstIndependentSuccess: SkillObservation?
    var last: SkillObservation?
    var checkedAfterDelay = false
    var lastStage: WordTransfer.Stage?
    var lastIncludedFocusKey = false

    mutating func observe(_ observation: SkillObservation, lesson: WordTransfer, outline: Outline, minimumDelay: TimeInterval) {
        let stage = lesson.stage
        let firstExposure = lastStage == nil
        last = observation
        lastStage = stage
        lastIncludedFocusKey = outline.strokes.contains { $0.mask & lesson.contrast.key.bit != 0 }
        guard observation.assistance == .none else { return }
        if stage == .newWord, firstExposure, observation.correct {
            firstIndependentSuccess = observation
        }
        if stage == .delayedCheck, let first = firstIndependentSuccess, first.episodeID != observation.episodeID,
           observation.date.timeIntervalSince(first.date) >= minimumDelay {
            checkedAfterDelay = true
        }
    }
}

extension LearnerModel {
    func transferRecommendation(from exercises: [ExerciseDefinition], at date: Date,
                                episode: UUID?, device: String?, excludingRecent ids: [String],
                                attemptLimit: Int) -> AdaptiveRecommendation? {
        let established = observedContrasts.values.filter { hasRepeatedContrastSuccess($0, device: device) }
            .sorted { $0.groupID < $1.groupID }
        var novel: AdaptiveRecommendation?
        for contrast in established {
            let recent = transferResults.values.filter { $0.contrast.groupID == contrast.groupID }.compactMap(\.result.last)
                .filter { date.timeIntervalSince($0.date) < parameters.delayedRecallSeconds }
            for exercise in exercises {
                guard exercise.transferEligible != false, let word = WordTransfer.wordKey(exercise.target.text),
                      isTransferCandidate(exercise.target, for: contrast) else { continue }
                let initial = WordTransfer(contrast: contrast, stage: .newWord, word: word, dictionaryRevision: exercise.dictionaryRevision)
                let result = transferResults[initial.skillID]?.result
                let practiceID = initial.skillID
                let lastExposure = wordExposures[word]
                if let first = result?.firstIndependentSuccess, result?.checkedAfterDelay == false,
                   episode != first.episodeID, let lastExposure,
                   date.timeIntervalSince(lastExposure) >= parameters.delayedRecallSeconds,
                   !ids.contains(practiceID + ":delayedCheck") {
                    let delayed = WordTransfer(contrast: contrast, stage: .delayedCheck, word: word,
                                               dictionaryRevision: exercise.dictionaryRevision)
                    return makeTransfer(exercise, lesson: delayed)
                }
                if novel == nil, lastExposure == nil, recent.count < attemptLimit,
                   !ids.contains(practiceID + ":newWord") {
                    novel = makeTransfer(exercise, lesson: initial)
                }
            }
        }
        return novel
    }

    func guidedTransferDiagnostic(from exercises: [ExerciseDefinition], excludingRecent ids: [String],
                                  device: String?) -> AdaptiveRecommendation? {
        let misses = transferResults.values.filter { item in
            guard let last = item.result.last else { return false }
            return item.result.lastStage == .newWord && !last.correct && last.assistance == .none
                && firstAttempts - last.opportunity < parameters.recentWindow
                && (device == nil || last.deviceProfile == device)
        }.sorted { ($0.result.last?.opportunity ?? 0) > ($1.result.last?.opportunity ?? 0) }
        for item in misses {
            let lesson = item.lesson
            guard !ids.contains(lesson.skillID + ":guidedCheck"),
                  let exercise = exercises.first(where: {
                      WordTransfer.wordKey($0.target.text) == lesson.word && $0.dictionaryRevision == lesson.dictionaryRevision
                          && $0.transferEligible != false && isTransferCandidate($0.target, for: lesson.contrast)
                  }) else { continue }
            let guided = WordTransfer(contrast: lesson.contrast, stage: .guidedCheck, word: lesson.word,
                                      dictionaryRevision: lesson.dictionaryRevision)
            return makeTransfer(exercise, lesson: guided)
        }
        return nil
    }

    private func isTransferCandidate(_ target: PracticeTarget, for contrast: ChordContrast) -> Bool {
        guard target.mode == .exactOutline || target.mode == .alternativeOutlines,
              !target.outlines.isEmpty else { return false }
        let pattern = contrast.base.bit | contrast.key.bit
        return target.outlines.allSatisfy { outline in
            outline.strokes.count == 1 && outline.strokes[0].mask & pattern == pattern
        }
    }

    private func makeTransfer(_ exercise: ExerciseDefinition, lesson: WordTransfer) -> AdaptiveRecommendation {
        let skill = SkillDefinition(id: lesson.skillID, label: lesson.word, domain: .phonetic)
        var probe = ExerciseDefinition(id: lesson.skillID + ":" + lesson.stage.rawValue, version: exercise.version,
                                       cue: exercise.cue, target: exercise.target, skills: [skill] + exercise.skills,
                                       source: exercise.source, hints: .onRequest, difficulty: exercise.difficulty,
                                       utility: exercise.utility, theoryID: exercise.theoryID,
                                       dictionaryRevision: exercise.dictionaryRevision)
        probe.transfer = lesson
        switch lesson.stage {
        case .newWord:
            let recoveredWithHelp = transferResults.values.contains {
                $0.contrast.groupID == lesson.contrast.groupID && $0.result.lastStage == .guidedCheck
                    && $0.result.last?.correct == true
            }
            let explanation = recoveredWithHelp
                ? "The outline helped on a related word. Try the pattern independently in a new word."
                : "You wrote both contrast chords correctly more than once. Try the pattern in a new word."
            return AdaptiveRecommendation(exercise: probe, reason: .wordTransfer, explanation: explanation, showInitialHint: false)
        case .guidedCheck:
            return AdaptiveRecommendation(exercise: probe, reason: .guidedDiagnostic,
                                          explanation: "Try this word with its outline so we can see whether the cue helps.",
                                          showInitialHint: true)
        case .delayedCheck:
            return AdaptiveRecommendation(exercise: probe, reason: .delayedTransfer,
                                          explanation: "You used this pattern independently before. Recall the word again after time away.",
                                          showInitialHint: false)
        }
    }
}
