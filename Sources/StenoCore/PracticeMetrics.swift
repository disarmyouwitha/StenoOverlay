import Foundation

public struct PracticeMetrics: Equatable, Sendable {
    public private(set) var activeSeconds = 0.0
    public private(set) var independentAttempts = 0
    public private(set) var independentSuccesses = 0
    public private(set) var skippedPrompts = 0
    public private(set) var measuredStrokes = 0
    public private(set) var measuredStrokeSeconds = 0.0
    private var recentIndependent: [Bool] = []
    private var recentRecallSeconds: [TimeInterval] = []

    mutating func observe(_ event: PracticeEvent) {
        if let duration = event.activeDuration, duration.isFinite, duration > 0 {
            activeSeconds += duration
        }
        if event.kind == .promptSkipped { skippedPrompts += 1 }
        guard event.kind == .answerSubmitted, let correct = event.correct else { return }
        if let provenance = event.input, provenance.exposesRawStroke, provenance.timing == .completedStroke,
           let count = event.outline?.strokes.count,
           let duration = event.directlyMeasuredStrokeSeconds ?? event.activeDuration,
           duration.isFinite, duration > 0 {
            measuredStrokes += count
            measuredStrokeSeconds += duration
        }
        guard event.firstAttempt, event.target?.mode != .freeWriting, event.assistance == Assistance.none else { return }
        independentAttempts += 1
        if correct { independentSuccesses += 1 }
        recentIndependent.append(correct)
        if recentIndependent.count > 40 { recentIndependent.removeFirst() }
        if correct, event.target?.requiresRecall == true, event.target?.isConnectedText == false,
           event.input?.timing == .completedStroke || event.input?.timing == .submissionOnly,
           let elapsed = event.elapsed, elapsed.isFinite, elapsed >= 0 {
            recentRecallSeconds.append(elapsed)
            if recentRecallSeconds.count > 30 { recentRecallSeconds.removeFirst() }
        }
    }

    public var independentAccuracy: Double? {
        guard independentAttempts > 0 else { return nil }
        return Double(independentSuccesses) / Double(independentAttempts)
    }

    public var recentAccuracyComparison: (previous: Double, recent: Double)? {
        let half = min(20, recentIndependent.count / 2)
        guard half >= 8 else { return nil }
        let comparison = recentIndependent.suffix(half * 2)
        return (Double(comparison.prefix(half).filter { $0 }.count) / Double(half),
                Double(comparison.suffix(half).filter { $0 }.count) / Double(half))
    }

    public var strokesPerMinute: Double? {
        guard measuredStrokes >= 5, measuredStrokeSeconds > 0 else { return nil }
        return 60 * Double(measuredStrokes) / measuredStrokeSeconds
    }

    public var medianRecallSeconds: TimeInterval? {
        guard !recentRecallSeconds.isEmpty else { return nil }
        let ordered = recentRecallSeconds.sorted()
        let middle = ordered.count / 2
        return ordered.count.isMultiple(of: 2) ? (ordered[middle - 1] + ordered[middle]) / 2 : ordered[middle]
    }
}
