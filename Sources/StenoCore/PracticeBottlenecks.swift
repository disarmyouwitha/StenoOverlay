import Foundation

public struct PracticeBottleneck: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let finding: String
    public let practice: AdaptiveRecommendation
}

extension LearnerModel {
    public func bottlenecks(from exercises: [ExerciseDefinition], device: String? = nil) -> [PracticeBottleneck] {
        var result: [PracticeBottleneck] = []
        if let omission = omissionFinding(from: exercises, device: device) { result.append(omission) }

        let bySkill = exercises.filter { $0.target.requiresRecall && !$0.target.isConnectedText }.compactMap { exercise
            -> (exercise: ExerciseDefinition, history: SkillHistory, order: Int)? in
            guard let id = exercise.skills.first?.id, let history = skills[id], let last = history.latest.last else { return nil }
            return (exercise, history, last.opportunity)
        }.sorted { lhs, rhs in
            lhs.order == rhs.order ? lhs.exercise.id < rhs.exercise.id : lhs.order > rhs.order
        }
        for (exercise, history, _) in bySkill {
            let recent = history.latest.suffix(8).filter { device == nil || $0.deviceProfile == device }
            let assisted = recent.filter { $0.assistance != .none }
            let independent = recent.filter { $0.assistance == .none }
            let guidedSuccesses = assisted.filter(\.correct).count
            let independentSuccesses = independent.filter(\.correct).count
            guard guidedSuccesses >= 3, independentSuccesses * 2 <= independent.count else { continue }
            let recall = independent.isEmpty ? "No unassisted first tries yet." :
                "You wrote it independently on \(independentSuccesses) of \(independent.count) first tries."
            result.append(finding("hint", title: "Outline help for \(exercise.cue)",
                                  detail: "You wrote it with help on \(guidedSuccesses) of \(assisted.count) recent first tries. \(recall)",
                                  exercise: exercise, reason: .reinforcement, action: "Try recalling \(exercise.cue) with the outline hidden."))
            break
        }
        for (exercise, history, _) in bySkill {
            let delayed = history.estimate(.retention).recent.suffix(6).filter { device == nil || $0.deviceProfile == device }
            guard delayed.count >= 2, delayed.last?.correct == false else { continue }
            let successes = delayed.filter(\.correct).count
            result.append(finding("retention", title: "Recall after time away",
                                  detail: "You recalled \(exercise.cue) on \(successes) of \(delayed.count) recent delayed checks.",
                                  exercise: exercise, reason: .dueReview, action: "Review \(exercise.cue) from memory."))
            break
        }
        let fluency = fluency.assessments(device: device)
        let slower = exercises.compactMap { exercise -> (ExerciseDefinition, FluencyHistory.Assessment)? in
            guard let assessment = fluency[exercise.id], assessment.isHesitant else { return nil }
            return (exercise, assessment)
        }.sorted { lhs, rhs in
            let first = lhs.1.recent.median / max(lhs.1.reference.median, 0.15)
            let second = rhs.1.recent.median / max(rhs.1.reference.median, 0.15)
            return first == second ? lhs.0.id < rhs.0.id : first > second
        }
        if let (exercise, assessment) = slower.first {
            let recentTime = assessment.recent.median.formatted(.number.precision(.fractionLength(1)))
            let usualTime = assessment.reference.median.formatted(.number.precision(.fractionLength(1)))
            result.append(finding("fluency", title: "Slower responses on \(exercise.cue)",
                                  detail: "Median of \(recentTime) s across \(assessment.recent.count) correct unassisted responses. Your median on \(assessment.reference.count) comparable responses was \(usualTime) s.",
                                  exercise: exercise, reason: .fluency, action: "Practice \(exercise.cue) again and aim to keep it accurate."))
        }
        var used = Set<String>()
        return Array(result.filter { used.insert($0.practice.exercise.id).inserted }.prefix(3))
    }

    private func omissionFinding(from exercises: [ExerciseDefinition], device: String?) -> PracticeBottleneck? {
        for diagnosis in omissionDiagnostics(device: device) {
            guard let exercise = exercises.first(where: { $0.id == SkillDefinition.key(diagnosis.key).id }) else { continue }
            let contexts = omissionContexts(for: diagnosis.key, device: device)
            var detail = "You omitted \(diagnosis.key.rawValue) in \(diagnosis.omissions) of \(diagnosis.opportunities) recent raw strokes that called for it."
            if let word = contexts.words, let isolated = contexts.isolation, word.expected >= 3, isolated.expected >= 3,
               word.missing * isolated.expected > isolated.missing * word.expected {
                detail = "You omitted \(diagnosis.key.rawValue) in \(word.missing) of \(word.expected) relevant word strokes and \(isolated.missing) of \(isolated.expected) isolated key attempts."
            }
            return finding("omission", title: "Missed \(diagnosis.key.rawValue)", detail: detail, exercise: exercise,
                           reason: .keyOmission, action: "Try \(diagnosis.key.rawValue) in isolation before comparing it in a chord.")
        }
        return nil
    }

    private func finding(_ id: String, title: String, detail: String, exercise: ExerciseDefinition,
                         reason: RecommendationReason, action: String) -> PracticeBottleneck {
        PracticeBottleneck(id: id, title: title, finding: detail,
                           practice: AdaptiveRecommendation(exercise: exercise, reason: reason,
                                                            explanation: action, showInitialHint: false))
    }

    public var transferProgress: (independent: Int, delayed: Int, retained: Int) {
        let wordResults = transferResults.values.map(\.result)
        let theoryResults = Array(theoryApplications.values)
        let independent = wordResults.filter { $0.firstIndependentSuccess != nil }.count
            + theoryResults.filter { $0.independentApplication != nil }.count
        let delayed = wordResults.filter(\.checkedAfterDelay).count + theoryResults.filter { $0.delayedCheck != nil }.count
        let retained = wordResults.filter { $0.checkedAfterDelay && $0.last?.correct == true && $0.last?.assistance == Assistance.none }.count
            + theoryResults.filter { $0.delayedCheck?.correct == true }.count
        return (independent, delayed, retained)
    }
}
