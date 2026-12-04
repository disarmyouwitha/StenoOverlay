import Foundation
import XCTest
@testable import StenoCore

final class AdvancedPracticeTests: XCTestCase {
    func testSequenceAlignmentKeepsMissingStrokesAndAmbiguousPairsSeparate() {
        let expected = Outline("T/K/-T")!
        let actual = Outline("T/-T")!
        let aligned = StrokeAlignment(expected: expected, actual: actual)
        XCTAssertEqual(aligned.steps, [.match(expected: 0, actual: 0), .delete(expected: 1), .match(expected: 2, actual: 1)])
        XCTAssertFalse(aligned.isAmbiguous)

        let ambiguous = StrokeAlignment(expected: Outline("T/T/-T")!, actual: actual)
        XCTAssertTrue(ambiguous.isAmbiguous)
        let insertion = StrokeAlignment(expected: actual, actual: expected)
        XCTAssertEqual(insertion.steps, [.match(expected: 0, actual: 0), .insert(actual: 1), .match(expected: 1, actual: 2)])
    }

    func testMotorTransitionsUseOnlyAdjacentAlignedPairs() {
        var errors = MotorErrors()
        errors.add(expected: Outline("T/K/-T")!, actual: Outline("T/K/-S")!)
        errors.add(expected: Outline("T/T/-T")!, actual: Outline("T/-T")!)
        errors.add(expected: Outline("T/K/-T")!, actual: Outline("T/-T")!)
        let transition = StrokeTransition(from: Stroke("K")!, to: Stroke("-T")!)
        XCTAssertEqual(errors.transitions[transition]?.misses, 1)
        XCTAssertEqual(errors.transitions[transition]?.opportunities, 1)
        XCTAssertEqual(errors.unalignedAnswers, 1)
        XCTAssertEqual(errors.omittedStrokes, 1)
        XCTAssertEqual(errors.keys[.rightT]?.missing, 1)
    }

    func testAdvancedPracticeUsesObservedProficiencyWithoutBeginnerChecklist() throws {
        let trainer = AdaptiveTrainer()
        var learner = LearnerModel()
        let exercises = ["Take a seat.", "Open the window."].enumerated().map { index, text in
            let id = "sentence:\(index)"
            return ExerciseDefinition(id: id, cue: text, target: PracticeTarget(mode: .translatedText, text: text),
                                      skills: [SkillDefinition(id: id, label: text, domain: .connectedWriting)],
                                      source: "test", difficulty: 4, utility: 0.85)
        }
        XCTAssertEqual(trainer.startingDifficulty(from: exercises, learner: learner), 1)
        for exercise in exercises {
            for _ in 0..<12 {
                var event = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .answerSubmitted, exerciseID: exercise.id)
                event.target = exercise.target
                event.input = InputProvenance(origin: .translatedText, timing: .submissionOnly)
                event.skillIDs = exercise.skills.map(\.id)
                event.attemptNumber = 1
                event.elapsed = 2
                event.correct = true
                event.assistance = Assistance.none
                learner.observe(event)
            }
        }
        let difficulty = trainer.startingDifficulty(from: exercises, learner: learner)
        XCTAssertEqual(difficulty, 4)
        var state = AdaptiveState(seed: 3, initialDifficulty: difficulty)
        let exercise = try XCTUnwrap(trainer.recommend(from: exercises, learner: learner, at: Date(), state: &state))
        XCTAssertEqual(exercise.exercise.difficulty, 4)
    }
}
