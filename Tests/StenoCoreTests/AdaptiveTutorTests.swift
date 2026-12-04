import Foundation
import XCTest
@testable import StenoCore

final class AdaptiveTutorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_100_000)
    private let session = UUID()

    private func candidate(_ key: StenoPhysicalKey) -> ExerciseDefinition {
        let stroke = Stroke(keys: [key])
        let skill = SkillDefinition.key(key)
        return ExerciseDefinition(id: skill.id, cue: stroke.notation(),
                                  target: PracticeTarget(mode: .exactOutline, outlines: [Outline(strokes: [stroke])!]),
                                  skills: [skill], source: "test", difficulty: 1, utility: 0.8)
    }

    private func cat(correct: Bool, assistance: Assistance = .none, time: TimeInterval = 1,
                     date: Date? = nil, session: UUID? = nil) -> PracticeEvent {
        var event = PracticeEvent(studentID: "local", sessionID: session ?? self.session, kind: .answerSubmitted, exerciseID: "cat")
        event.date = date ?? now
        event.target = PracticeTarget(mode: .exactOutline, text: "cat", outlines: [Outline("KAT")!])
        event.outline = Outline(correct ? "KAT" : "KA")
        event.correct = correct
        event.assistance = assistance
        event.attemptNumber = 1
        event.elapsed = time
        event.input = InputProvenance(origin: .ploverHID, timing: .completedStroke)
        event.skillIDs = ["word:cat"]
        return event
    }

    func testWeaknessChangesSelectionAndIncludesAuditableReason() throws {
        let exercises = [StenoPhysicalKey.leftS, .leftT, .leftK, .leftP, .rightT].map(candidate)
        let trainer = AdaptiveTrainer()
        let baseline = LearnerModel()
        var weak = baseline
        for _ in 0..<6 { weak.observe(cat(correct: false)) }
        var baselineState = AdaptiveState(seed: 5)
        var weakState = baselineState
        var baselineOmission = false
        var diagnosis: AdaptiveRecommendation?
        for _ in 0..<6 {
            let normal = try XCTUnwrap(trainer.recommend(from: exercises, learner: baseline, at: now, state: &baselineState))
            baselineOmission = baselineOmission || normal.reason == .keyOmission
            let targeted = try XCTUnwrap(trainer.recommend(from: exercises, learner: weak, at: now, state: &weakState))
            if targeted.reason == .keyOmission { diagnosis = targeted }
        }
        XCTAssertFalse(baselineOmission)
        XCTAssertEqual(diagnosis?.exercise.id, "key:-T")
        XCTAssertTrue(diagnosis?.explanation.contains("6 of the last 6") == true)
    }

    func testSeededRotationReproducesSelectionAfterStateRoundTrip() throws {
        let exercises = StenoPhysicalKey.allCases.map(candidate)
        let trainer = AdaptiveTrainer()
        let learner = LearnerModel()
        var a = AdaptiveState(seed: 845)
        var b = a
        var previous: [String] = []
        for index in 0..<30 {
            let selected = try XCTUnwrap(trainer.recommend(from: exercises, learner: learner, at: now, state: &a))
            XCTAssertEqual(selected, trainer.recommend(from: exercises.reversed(), learner: learner, at: now, state: &b))
            XCTAssertFalse(previous.suffix(3).contains(selected.exercise.id))
            previous.append(selected.exercise.id)
            if index == 10 { b = try JSONDecoder().decode(AdaptiveState.self, from: JSONEncoder().encode(b)) }
        }
        XCTAssertGreaterThan(Set(previous).count, 7)
    }

    func testReviewDistinguishesMissHintHesitationAndDelayedSuccess() throws {
        let store = try EventStore(path: ":memory:")
        var learner = LearnerModel()
        let reviews = ReviewScheduler()
        func current(_ profile: LearnerModel) throws -> ReviewState {
            let history = try XCTUnwrap(profile.skills["word:cat"])
            return try XCTUnwrap(reviews.state(for: history, comfortableSeconds: 3))
        }
        var observations = [cat(correct: false), cat(correct: true, assistance: .full), cat(correct: true, time: 8),
                            cat(correct: true), cat(correct: true)]
        let delayed = now.addingTimeInterval(172_800)
        observations.append(cat(correct: true, date: delayed, session: UUID()))
        let expected: [ReviewTrigger] = [.error, .assisted, .hesitant, .comfortable, .comfortable, .delayedSuccess]
        var previousComfortableDate: Date?
        for (event, trigger) in zip(observations, expected) {
            learner.observe(event)
            let state = try current(learner)
            XCTAssertEqual(state.trigger, trigger)
            if [.error, .assisted, .hesitant].contains(trigger) {
                XCTAssertFalse(state.isDue(at: now, opportunity: learner.firstAttempts))
                XCTAssertTrue(state.isDue(at: now, opportunity: learner.firstAttempts + 8))
            }
            if trigger == .comfortable {
                if let previousComfortableDate { XCTAssertGreaterThan(state.due, previousComfortableDate) }
                previousComfortableDate = state.due
            }
        }
        try store.append(observations, checkpoint: nil)
        var rebuilt = LearnerModel()
        try store.replay(student: "local") { rebuilt.observe($0) }
        XCTAssertEqual(try current(learner), try current(rebuilt))
    }

    func testDifficultPreviouslyPracticedMaterialRemainsEligibleForReview() throws {
        let basics = [StenoPhysicalKey.leftS, .leftT, .leftK, .leftP, .rightT].map(candidate)
        let advanced = ExerciseDefinition(id: "cat", cue: "cat", target: PracticeTarget(mode: .exactOutline,
            text: "cat", outlines: [Outline("KAT")!]), skills: [SkillDefinition(id: "word:cat", label: "cat", domain: .word)],
            source: "test", difficulty: 5, utility: 0.85)
        var learner = LearnerModel()
        learner.observe(cat(correct: true))
        var state = AdaptiveState(seed: 7)
        let trainer = AdaptiveTrainer()
        let tomorrow = now.addingTimeInterval(86_400)
        let chosen = (0..<6).compactMap { _ in
            trainer.recommend(from: basics + [advanced], learner: learner, at: tomorrow, state: &state)
        }
        XCTAssertEqual(state.difficulty, 1)
        XCTAssertTrue(chosen.contains { $0.exercise.id == advanced.id && $0.reason == .dueReview })
    }

    func testDifficultyNeedsTwoWindowsAndRejectsAssistedAdvancement() {
        var state = AdaptiveState(seed: 1)
        let parameters = AdaptiveParameters()
        func train(_ count: Int, correct: Bool, assistance: Assistance = .none) {
            for _ in 0..<count {
                state.observe(correct: correct, assistance: assistance, elapsed: 1,
                              comfortableSeconds: 3, parameters: parameters)
            }
        }
        train(16, correct: true, assistance: .full)
        XCTAssertEqual(state.difficulty, 1)
        train(8, correct: true)
        XCTAssertEqual(state.difficulty, 1)
        train(8, correct: true)
        XCTAssertEqual(state.difficulty, 2)
        train(1, correct: false)
        XCTAssertEqual(state.difficulty, 2)
        train(15, correct: false)
        XCTAssertEqual(state.difficulty, 1)
    }
}
