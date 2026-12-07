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

    func testPersonalFluencyOnlyComparesAccurateResponsesInTheSameContext() throws {
        let date = Date(timeIntervalSince1970: 1000)
        let exercises = LapwingTheory(bundledOutlines: ["cat": "KAT", "dog": "TKOG", "pat": "PAT"])
            .vocabularyExercises(for: ["cat", "dog", "pat"], maximumStrokes: 1)
        var learner = LearnerModel()
        func practice(_ exercise: ExerciseDefinition, seconds: Double, assistance: Assistance = .none,
                      timing: TimingQuality = .completedStroke, device: String = "writer") {
            var attempt = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .answerSubmitted, exerciseID: exercise.id)
            attempt.date = date
            attempt.target = exercise.target
            attempt.outline = exercise.target.outlines.first
            attempt.skillIDs = exercise.skills.map(\.id)
            attempt.correct = true
            attempt.attemptNumber = 1
            attempt.assistance = assistance
            attempt.elapsed = seconds
            attempt.input = InputProvenance(origin: .ploverHID, timing: timing, deviceProfile: device)
            learner.observe(attempt)
        }
        for _ in 0..<4 {
            practice(exercises[1], seconds: 1)
            practice(exercises[2], seconds: 1.1)
            practice(exercises[0], seconds: 1.8)
            practice(exercises[0], seconds: 0.2, assistance: .full)
            practice(exercises[0], seconds: 0.1, timing: .interrupted)
            practice(exercises[2], seconds: 9, device: "other")
        }

        let id = exercises[0].id
        let report = try XCTUnwrap(learner.fluency.assessments(device: "writer")[id])
        XCTAssertTrue(report.isHesitant)
        XCTAssertEqual(report.recent.count, 4)
        XCTAssertEqual(report.recent.median, 1.8)
        XCTAssertEqual(report.reference.count, 8)
        XCTAssertEqual(report.reference.median, 1.05, accuracy: 0.001)
        XCTAssertNil(learner.fluency.assessments(device: "other")[id])
        var state = AdaptiveState(seed: 10)
        let next = AdaptiveTrainer().recommend(from: [exercises[0]], learner: learner, at: date,
                                               state: &state, device: "writer")
        XCTAssertEqual(next?.reason, .fluency)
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
