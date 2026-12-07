import Foundation
import XCTest
@testable import StenoCore

final class DiagnosticLessonTests: XCTestCase {
    let at = Date(timeIntervalSince1970: 1_000)
    let device = "writer"
    let pool = LapwingTheory(bundledOutlines: [:]).foundationExercises()

    func testCorrectionLeadsFromIsolationToPairedContrast() throws {
        var learner = LearnerModel()
        observeMistakes(in: &learner, actual: "KA")
        let trainer = AdaptiveTrainer()
        var state = AdaptiveState(seed: 11)
        let initial = (0..<6).compactMap { _ in trainer.recommend(from: pool, learner: learner, at: at, state: &state, device: device) }
        XCTAssertTrue(initial.contains { $0.reason == .keyOmission && $0.exercise.id == "key:-T" })
        XCTAssertFalse(initial.contains { $0.reason == .keyContrast })

        learner.observe(attempt(expected: "-T", actual: "-T", skill: "key:-T", origin: .typedOutline))
        XCTAssertTrue(learner.contrasts(device: device).isEmpty)
        learner.observe(attempt(expected: "-T", actual: "-T", skill: "key:-T"))
        XCTAssertTrue(learner.contrasts(device: "other writer").isEmpty)
        let leader = try XCTUnwrap((0..<6).lazy.compactMap { _ in
            trainer.recommend(from: self.pool, learner: learner, at: self.at, state: &state, device: self.device)
        }.first { $0.reason == .keyContrast })
        XCTAssertEqual(leader.exercise.contrast?.role, .comparison)
        XCTAssertEqual(leader.exercise.target.outlines.first?.notation, "A")
        let encoded = try JSONEncoder().encode(state)
        state = try JSONDecoder().decode(AdaptiveState.self, from: encoded)
        let follower = try XCTUnwrap(trainer.recommend(from: pool, learner: learner, at: at, state: &state, device: device))
        XCTAssertEqual(follower.exercise.contrast?.role, .focus)
        XCTAssertEqual(follower.exercise.target.outlines.first?.notation, "AT")
        XCTAssertEqual(leader.exercise.contrast?.groupID, follower.exercise.contrast?.groupID)
    }

    func testBottleneckComparesWordOmissionsWithIsolatedKeyAttempts() throws {
        var learner = LearnerModel()
        for _ in 0..<4 {
            var word = attempt(expected: "KAT", actual: "KA", skill: "word:cat")
            word.target?.text = "cat"
            learner.observe(word)
            learner.observe(attempt(expected: "-T", actual: "-T", skill: "key:-T"))
        }
        XCTAssertTrue(learner.bottlenecks(from: pool, device: "other").isEmpty)
        let finding = try XCTUnwrap(learner.bottlenecks(from: pool, device: device).first)
        XCTAssertEqual(finding.practice.exercise.id, "key:-T")
        XCTAssertTrue(finding.finding.contains("4 of 4 relevant word strokes"))
        XCTAssertTrue(finding.finding.contains("0 of 4 isolated key attempts"))
    }

    func testConfirmedSubstitutionsUseTheObservedContrast() throws {
        var learner = LearnerModel()
        observeMistakes(in: &learner, actual: "KAS")
        learner.observe(attempt(expected: "-T", actual: "-T", skill: "key:-T"))
        let pair = try XCTUnwrap(learner.contrasts(device: device).first)
        XCTAssertEqual(pair.pair.comparison.notation, "AS")
        XCTAssertEqual(pair.pair.focus.notation, "AT")
        XCTAssertEqual(pair.substitution, .rightS)

        var ambiguous = LearnerModel()
        observeMistakes(in: &ambiguous, actual: "PAS")
        ambiguous.observe(attempt(expected: "-T", actual: "-T", skill: "key:-T"))
        XCTAssertNil(ambiguous.contrasts(device: device).first { $0.pair.key == .rightT }?.substitution)
    }

    private func observeMistakes(in learner: inout LearnerModel, actual: String) {
        for _ in 0..<8 { learner.observe(attempt(expected: "KAT", actual: actual, skill: "word:cat")) }
    }

    private func attempt(expected: String, actual: String, skill: String, origin: InputOrigin = .ploverHID) -> PracticeEvent {
        var event = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .answerSubmitted, exerciseID: skill)
        event.date = at
        event.target = PracticeTarget(mode: .exactOutline, outlines: [Outline(expected)!])
        event.outline = Outline(actual)
        event.attemptNumber = 1
        event.correct = expected == actual
        event.assistance = Assistance.none
        event.skillIDs = [skill]
        event.input = InputProvenance(origin: origin, timing: .completedStroke, deviceProfile: device)
        return event
    }
}
