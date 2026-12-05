import Foundation

public struct WordTransfer: Codable, Equatable, Sendable {
    public enum Stage: String, Codable, Sendable { case newWord, delayedCheck }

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

    mutating func observe(_ observation: SkillObservation, stage: WordTransfer.Stage, minimumDelay: TimeInterval) {
        last = observation
        guard observation.assistance == .none else { return }
        if stage == .newWord, observation.correct, firstIndependentSuccess == nil {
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
        let mastered = observedContrasts.values.filter { contrast in
            [contrast, contrast.matchedRole].allSatisfy { role in
                skills[role.skillID]?.estimate(.motor).recent.last(where: { device == nil || $0.deviceProfile == device })?.correct == true
            }
        }.sorted { $0.groupID < $1.groupID }
        guard !mastered.isEmpty else { return nil }
        var novel: AdaptiveRecommendation?
        for contrast in mastered {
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
        let explanation: String
        if lesson.stage == .newWord {
            explanation = "You wrote both contrast chords. Try that pattern in a word you haven’t practiced here."
        } else {
            explanation = "You used this pattern independently before. Recall the word again after time away."
        }
        return AdaptiveRecommendation(exercise: probe, reason: lesson.stage == .newWord ? .wordTransfer : .delayedTransfer,
                                      explanation: explanation, showInitialHint: false)
    }
}
