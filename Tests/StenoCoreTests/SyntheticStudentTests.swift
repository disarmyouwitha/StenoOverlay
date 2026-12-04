import Foundation
import XCTest
@testable import StenoCore

final class SyntheticStudentTests: XCTestCase {
    private let theory = LapwingTheory(bundledOutlines: ["cat": "KAT", "pat": "PAT", "dog": "TKOG"])

    private var cat: ExerciseDefinition { theory.vocabularyExercises(for: ["cat"], maximumStrokes: 1)[0] }

    func testAccurateBeginnerAdvancesWithDeterministicDiversity() throws {
        let pool = theory.foundationExercises()
        func train() throws -> (TutorSimulation, [String]) {
            var simulation = TutorSimulation()
            var trace: [String] = []
            for _ in 0..<32 {
                let recommendation = try XCTUnwrap(simulation.recommendation(from: pool))
                trace.append(recommendation.exercise.id)
                simulation.practice(recommendation.exercise, as: .accurate)
            }
            return (simulation, trace)
        }
        let a = try train()
        let b = try train()
        XCTAssertEqual(a.0.events, b.0.events)
        XCTAssertEqual(a.0.learner, b.0.learner)
        XCTAssertEqual(a.1, b.1)
        XCTAssertGreaterThan(a.0.state.difficulty, 1)
        XCTAssertGreaterThan(Set(a.1).count, 10)
    }

    func testDeviceSpecificWeaknessAndImprovementChangeRecommendations() throws {
        let pool = theory.foundationExercises()
        var simulation = TutorSimulation()
        for _ in 0..<10 {
            simulation.practice(cat, as: .weakRightT, device: "Trackpad writer")
            simulation.practice(cat, as: .accurate, device: "HID writer")
        }
        XCTAssertEqual(simulation.learner.omissionDiagnostics(device: "Trackpad writer").first?.key, .rightT)
        XCTAssertTrue(simulation.learner.omissionDiagnostics(device: "HID writer").isEmpty)
        var trackpadProbes: [AdaptiveRecommendation] = []
        for _ in 0..<8 {
            trackpadProbes.append(try XCTUnwrap(simulation.recommendation(from: pool, device: "Trackpad writer")))
        }
        XCTAssertTrue(trackpadProbes.contains { $0.reason == .keyOmission && $0.exercise.id == "key:-T" })
        for _ in 0..<26 { simulation.practice(cat, as: .accurate, device: "Trackpad writer") }
        XCTAssertTrue(simulation.learner.omissionDiagnostics(device: "Trackpad writer").isEmpty)
        for _ in 0..<8 {
            XCTAssertNotEqual(simulation.recommendation(from: pool, device: "Trackpad writer")?.reason, .keyOmission)
        }
    }

    func testSlowAccurateAndFastInaccurateNeedDifferentInterventions() {
        var slow = TutorSimulation()
        var inaccurate = TutorSimulation()
        for _ in 0..<12 {
            slow.practice(cat, as: .slow)
            inaccurate.practice(cat, as: .inaccurate)
        }
        XCTAssertEqual(slow.recommendation(from: [cat])?.reason, .fluency)
        XCTAssertEqual(inaccurate.recommendation(from: [cat])?.reason, .weakSkill)
    }

    func testHintWithdrawalAndInterruptedTimingPreserveEvidenceBoundaries() throws {
        var simulation = TutorSimulation()
        XCTAssertEqual(simulation.recommendation(from: [cat])?.showInitialHint, true)
        for _ in 0..<8 { simulation.practice(cat, as: .hintDependent) }
        let history = try XCTUnwrap(simulation.learner.skills["word:cat"])
        XCTAssertEqual(history.estimate(.recall).count, 0)
        XCTAssertEqual(ReviewScheduler().state(for: history, comfortableSeconds: 3)?.trigger, .assisted)
        XCTAssertEqual(simulation.recommendation(from: [cat])?.showInitialHint, false)

        var interrupted = TutorSimulation()
        for _ in 0..<8 { interrupted.practice(cat, as: .interrupted) }
        XCTAssertEqual(interrupted.learner.skills["word:cat"]?.estimate(.recall).count, 8)
        XCTAssertEqual(interrupted.learner.skills["word:cat"]?.estimate(.automaticity).count, 0)
        XCTAssertTrue(interrupted.events.allSatisfy { $0.input?.timing == .interrupted && $0.elapsed == nil })
    }

    func testDelayedRecallAndRegressionChangeTheReviewTrigger() throws {
        var simulation = TutorSimulation()
        for _ in 0..<5 { simulation.practice(cat, as: .accurate) }
        XCTAssertEqual(simulation.learner.skills["word:cat"]?.retentionState, .learning)
        simulation.newSession(days: 2)
        simulation.practice(cat, as: .accurate)
        XCTAssertEqual(simulation.learner.skills["word:cat"]?.retentionState, .delayedSuccess)
        simulation.newSession(days: 4)
        simulation.practice(cat, as: .forgetful, afterDelay: true)
        let history = try XCTUnwrap(simulation.learner.skills["word:cat"])
        let state = try XCTUnwrap(ReviewScheduler().state(for: history, comfortableSeconds: 3))
        XCTAssertEqual(state.trigger, .regression)
        XCTAssertTrue(state.isDue(at: simulation.time, opportunity: simulation.learner.firstAttempts + 3))
    }

    func testAlternativeWriterReceivesValidTranslationCredit() {
        let exercise = ExerciseDefinition(id: "translation", cue: "cat",
            target: PracticeTarget(mode: .translatedText, text: "cat", outlines: [Outline("KAT")!, Outline("KA")!]),
            skills: cat.skills, source: "test", difficulty: 3, utility: 1)
        var simulation = TutorSimulation()
        simulation.practice(exercise, as: .alternativeWriter)
        XCTAssertEqual(simulation.events.first?.correct, true)
        XCTAssertEqual(simulation.learner.skills["word:cat"]?.estimate(.recall).count, 1)
        XCTAssertTrue(simulation.learner.motorErrors.keys.isEmpty)
    }
}
