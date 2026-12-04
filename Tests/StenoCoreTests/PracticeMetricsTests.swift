import Foundation
import XCTest
@testable import StenoCore

final class PracticeMetricsTests: XCTestCase {
    func testIdleTimeInvalidatesLatencyAndStopsActiveCounter() {
        var clock = PracticeClock(idleLimit: 30)
        clock.present(at: 10, active: true)
        XCTAssertEqual(clock.interact(at: 12), 2)
        XCTAssertEqual(clock.elapsed(at: 12), 2)
        XCTAssertNil(clock.interact(at: 60))
        XCTAssertNil(clock.elapsed(at: 60))
        XCTAssertEqual(clock.interact(at: 63), 3)
        XCTAssertNil(clock.elapsed(at: 63))
        clock.present(at: 64, active: true)
        XCTAssertEqual(clock.elapsed(at: 65), 1)
        clock.pause()
        XCTAssertNil(clock.interact(at: 66))
    }

    func testMetricsExcludeHintsAndUnreliableStrokeRates() {
        var metrics = PracticeMetrics()
        var attempt = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .answerSubmitted, exerciseID: "cat")
        attempt.target = PracticeTarget(mode: .exactOutline, text: "cat")
        attempt.attemptNumber = 1
        attempt.correct = true
        attempt.outline = Outline("KAT")
        attempt.elapsed = 2
        attempt.activeDuration = 2
        attempt.assistance = Assistance.none
        attempt.input = InputProvenance(origin: .keyboardChord, timing: .completedStroke)
        for _ in 0..<5 { metrics.observe(attempt) }
        XCTAssertEqual(metrics.strokesPerMinute, 30)
        XCTAssertEqual(metrics.independentAccuracy, 1)
        XCTAssertEqual(metrics.activeSeconds, 10)

        attempt.assistance = .full
        attempt.correct = false
        attempt.input = InputProvenance(origin: .translatedText, timing: .submissionOnly)
        metrics.observe(attempt)
        attempt.assistance = Assistance.none
        attempt.elapsed = nil
        attempt.activeDuration = nil
        attempt.input = InputProvenance(origin: .keyboardChord, timing: .interrupted)
        metrics.observe(attempt)
        XCTAssertEqual(metrics.measuredStrokes, 5)
        XCTAssertEqual(metrics.independentAttempts, 6)
        XCTAssertEqual(metrics.independentSuccesses, 5)
        XCTAssertEqual(metrics.activeSeconds, 12)
        XCTAssertEqual(metrics.medianRecallSeconds, 2)
    }
}
