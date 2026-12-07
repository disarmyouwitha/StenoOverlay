import Foundation

public struct FluencyHistory: Equatable, Sendable {
    public enum ExerciseKind: String, Hashable, Sendable {
        case key, chord, word, multistroke

        public var label: String {
            switch self {
            case .key: return "single keys"
            case .chord: return "chords"
            case .word: return "words"
            case .multistroke: return "multistroke outlines"
            }
        }
    }

    public struct Cohort: Hashable, Sendable {
        public let kind: ExerciseKind
        public let requiresRecall: Bool
        public let assistance: Assistance
        public let origin: InputOrigin
        public let timing: TimingQuality
        public let deviceProfile: String?
    }

    public struct Assessment: Equatable, Sendable {
        public let exerciseID: String
        public let cue: String
        public let cohort: Cohort
        public let recent: TimingDistribution
        public let reference: TimingDistribution
        public let responseLimit: TimeInterval

        public var isHesitant: Bool { recent.median > responseLimit }
    }

    public struct Trend: Equatable, Sendable {
        public let cohort: Cohort
        public let earlier: TimingDistribution
        public let recent: TimingDistribution
    }

    private struct Sample: Equatable, Sendable {
        let order: Int
        let exerciseID: String
        let cue: String
        let correct: Bool
        let seconds: TimeInterval
    }

    private var observations: [Cohort: [Sample]] = [:]
    private var order = 0

    mutating func observe(_ event: PracticeEvent) {
        guard event.kind == .answerSubmitted, event.firstAttempt, let correct = event.correct,
              let target = event.target, !target.isConnectedText, target.mode != .freeWriting,
              let input = event.input, input.timing == .completedStroke || input.timing == .submissionOnly,
              let assistance = event.assistance, let seconds = event.elapsed, seconds.isFinite, seconds >= 0 else { return }

        let outline = correct ? (event.outline ?? target.outlines.first) : target.outlines.first
        let kind: ExerciseKind
        if (outline?.strokes.count ?? 0) > 1 {
            kind = .multistroke
        } else if target.text != nil {
            kind = .word
        } else if let stroke = outline?.strokes.first {
            kind = stroke.keys.count == 1 ? .key : .chord
        } else {
            return
        }

        let cohort = Cohort(kind: kind, requiresRecall: target.requiresRecall, assistance: assistance,
                            origin: input.origin, timing: input.timing, deviceProfile: input.deviceProfile)
        order += 1
        observations[cohort, default: []].append(Sample(order: order, exerciseID: event.exerciseID,
                                                        cue: event.cue ?? target.text ?? outline?.notation ?? event.exerciseID,
                                                        correct: correct, seconds: seconds))
        if observations[cohort, default: []].count > 100 { observations[cohort]?.removeFirst() }
    }

    public func assessments(device: String? = nil) -> [String: Assessment] {
        var latest: [String: (order: Int, assessment: Assessment)] = [:]
        for (cohort, samples) in observations
        where cohort.assistance == .none && (device == nil || cohort.deviceProfile == device) {
            let correct = samples.filter(\.correct)
            guard correct.count >= 11 else { continue }
            for (exerciseID, matched) in Dictionary(grouping: samples, by: \.exerciseID) {
                let attempts = matched.suffix(6)
                let successes = attempts.filter(\.correct).map(\.seconds)
                guard let last = attempts.last, last.correct, successes.count >= 3, successes.count * 4 >= attempts.count * 3,
                      let recent = TimingDistribution(successes), last.order > (latest[exerciseID]?.order ?? 0) else { continue }
                let others = correct.filter { $0.exerciseID != exerciseID }.suffix(20)
                guard others.count >= 8, Set(others.map(\.exerciseID)).count >= 2,
                      let reference = TimingDistribution(others.map(\.seconds)) else { continue }
                let limit = max(reference.percentile90, reference.median + max(0.15, reference.median * 0.25))
                let assessment = Assessment(exerciseID: exerciseID, cue: last.cue, cohort: cohort,
                                            recent: recent, reference: reference, responseLimit: limit)
                latest[exerciseID] = (last.order, assessment)
            }
        }
        return latest.mapValues(\.assessment)
    }

    public func trends(device: String? = nil) -> [Trend] {
        observations.compactMap { cohort, samples -> (order: Int, trend: Trend)? in
            guard device == nil || cohort.deviceProfile == device else { return nil }
            let correct = samples.filter(\.correct)
            guard correct.count >= 16, let last = correct.last,
                  let earlier = TimingDistribution(correct.suffix(16).prefix(8).map(\.seconds)),
                  let recent = TimingDistribution(correct.suffix(8).map(\.seconds)) else { return nil }
            return (last.order, Trend(cohort: cohort, earlier: earlier, recent: recent))
        }.sorted { $0.order > $1.order }.map(\.trend)
    }
}
