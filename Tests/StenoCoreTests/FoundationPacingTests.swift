import Foundation
import XCTest
@testable import StenoCore

final class FoundationPacingTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 20_000)

    func testStartsWithLettersAndIntroducesPreparedMaterialDuringBootstrap() throws {
        let catalog = exercises()
        var learner = LearnerModel()
        let trainer = trainer()
        var state = AdaptiveState(seed: 20, initialDifficulty: 5)
        func lane() -> FoundationStage {
            FoundationPacing.evaluate(exercises: catalog, learner: learner, parameters: trainer.parameters).stage
        }
        XCTAssertEqual(lane(), .letters)
        for _ in 0..<12 {
            let recommendation = try XCTUnwrap(trainer.recommend(from: catalog, learner: learner, at: date, state: &state))
            XCTAssertEqual(recommendation.exercise.foundationStage, .letters)
        }
        train(.letters, in: &learner, catalog: catalog)
        XCTAssertEqual(lane(), .combinations)
        for _ in 0..<12 {
            let choice = try XCTUnwrap(trainer.recommend(from: catalog, learner: learner, at: date, state: &state))
            XCTAssertNotEqual(choice.exercise.cue, "may")
        }
        train(.combinations, in: &learner, catalog: catalog)
        XCTAssertEqual(lane(), .starterWords)
        let next = (0..<12).compactMap { _ in trainer.recommend(from: catalog, learner: learner, at: date, state: &state) }
        XCTAssertTrue(next.contains { ["cat", "rat", "hat"].contains($0.exercise.cue) })
        XCTAssertFalse(next.contains { $0.exercise.cue == "may" })
        train(.starterWords, in: &learner, catalog: catalog)
        XCTAssertEqual(lane(), .openPractice)
    }

    func testRepeatedMissesScheduleLocalCorrectionWithoutBlockingReadyVocabulary() throws {
        let catalog = exercises()
        let trainer = trainer()
        var learner = LearnerModel()
        let finalT = try XCTUnwrap(catalog.first { $0.cue == "-T" })
        let may = try XCTUnwrap(catalog.first { $0.cue == "may" })
        for key in try XCTUnwrap(may.target.outlines.first).strokes[0].keys {
            let exercise = try XCTUnwrap(catalog.first { $0.id == SkillDefinition.key(key).id })
            for _ in 0..<3 { observe(exercise, in: &learner, correct: true) }
        }
        for _ in 0..<4 { observe(finalT, in: &learner, correct: false) }
        XCTAssertEqual(FoundationPacing.evaluate(exercises: catalog, learner: learner, parameters: trainer.parameters).stage, .letters)
        XCTAssertTrue(trainer.isWithinFoundationPacing(may, from: catalog, learner: learner))

        var state = AdaptiveState(seed: 9)
        let next = try XCTUnwrap(trainer.recommend(from: catalog, learner: learner, at: date, state: &state))
        XCTAssertEqual(next.exercise.id, finalT.id)
        XCTAssertEqual(next.reason, .foundationPractice)
        XCTAssertTrue(next.explanation.contains("4 of your last 4"))
        let following = (0..<5).compactMap { _ in trainer.recommend(from: catalog, learner: learner, at: date, state: &state) }
        XCTAssertTrue(following.contains { $0.exercise.id == may.id && $0.explanation.contains("individual keys") })
    }

    private func trainer() -> AdaptiveTrainer {
        var parameters = AdaptiveParameters()
        parameters.paceFoundations = true
        return AdaptiveTrainer(parameters: parameters)
    }

    private func exercises() -> [ExerciseDefinition] {
        let theory = LapwingTheory(bundledOutlines: ["cat": "KAT", "rat": "RAT", "hat": "HAT", "sat": "SAT", "may": "PHAEU"])
        return theory.foundationExercises() + theory.vocabularyExercises(for: ["cat", "rat", "hat", "sat", "may"], maximumStrokes: 1)
            .map {
                var exercise = $0
                if exercise.cue != "may" { exercise.foundationStage = .starterWords }
                return exercise
            }
    }

    private func train(_ stage: FoundationStage, in learner: inout LearnerModel, catalog: [ExerciseDefinition], correct: Bool = true) {
        let choices = catalog.filter { $0.foundationStage == stage }
        for index in 0..<12 {
            let exercise = choices[index % choices.count]
            observe(exercise, in: &learner, correct: correct)
        }
    }

    private func observe(_ exercise: ExerciseDefinition, in learner: inout LearnerModel, correct: Bool) {
        var event = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .answerSubmitted, exerciseID: exercise.id)
        event.date = date
        event.target = exercise.target
        event.skillIDs = exercise.skills.map(\.id)
        event.attemptNumber = 1
        event.correct = correct
        event.assistance = exercise.foundationStage == .starterWords ? .full : Assistance.none
        event.outline = correct ? exercise.target.outlines.first : Outline("*")
        event.input = InputProvenance(origin: .typedOutline, timing: .unavailable)
        learner.observe(event)
    }
}
