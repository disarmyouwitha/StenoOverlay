import Foundation
import XCTest
@testable import StenoCore

final class FoundationPacingTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 20_000)

    func testStartsWithLettersAndBuildsChordsBeforeStarterWords() throws {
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
            XCTAssertTrue([.letters, .combinations].contains(choice.exercise.foundationStage))
        }
        train(.combinations, in: &learner, catalog: catalog)
        XCTAssertEqual(lane(), .starterWords)
        let next = (0..<12).compactMap { _ in trainer.recommend(from: catalog, learner: learner, at: date, state: &state) }
        XCTAssertTrue(next.contains { ["cat", "rat", "hat"].contains($0.exercise.cue) })
        XCTAssertFalse(next.contains { $0.exercise.cue == "may" })
        train(.starterWords, in: &learner, catalog: catalog)
        XCTAssertEqual(lane(), .openPractice)
    }

    func testRecentLetterMissesStepBackEvenWithAdvancedHistory() throws {
        let catalog = exercises()
        let trainer = trainer()
        var learner = LearnerModel()
        for stage in [FoundationStage.letters, .combinations, .starterWords] {
            train(stage, in: &learner, catalog: catalog)
        }
        train(.letters, in: &learner, catalog: catalog, correct: false)
        var state = AdaptiveState(seed: 9, initialDifficulty: 5)
        let next = try XCTUnwrap(trainer.recommend(from: catalog, learner: learner, at: date, state: &state))
        XCTAssertEqual(next.exercise.foundationStage, .letters)
        XCTAssertTrue(next.explanation.contains("Back to single keys"))
        XCTAssertFalse(trainer.isWithinFoundationPacing(catalog.first { $0.cue == "may" }!, from: catalog, learner: learner))
        train(.letters, in: &learner, catalog: catalog)
        XCTAssertTrue(trainer.isWithinFoundationPacing(catalog.first { $0.cue == "may" }!, from: catalog, learner: learner))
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
            var event = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .answerSubmitted, exerciseID: exercise.id)
            event.date = date
            event.target = exercise.target
            event.skillIDs = exercise.skills.map(\.id)
            event.attemptNumber = 1
            event.correct = correct
            event.assistance = stage == .starterWords ? .full : Assistance.none
            event.outline = correct ? exercise.target.outlines.first : Outline("*")
            event.input = InputProvenance(origin: .typedOutline, timing: .unavailable)
            learner.observe(event)
        }
    }
}
