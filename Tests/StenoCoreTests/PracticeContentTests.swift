import Foundation
import XCTest
@testable import StenoCore

final class PracticeContentTests: XCTestCase {
    func testDictionaryPriorityContextAndAlternatives() throws {
        let lower = try PloverDictionary(name: "base",
            json: Data(##"{"KAT":"cat","KA":"cat","TKOG":"dog","HAT":"hat","12":"number one two","#ST":"numbers"}"##.utf8))
        let higher = try PloverDictionary(name: "personal",
            json: Data(#"{"KAT":"kitten","KATS":"cat","HAT":"{^hat}","TKOG":"=undo","T/-T":"two strokes"}"#.utf8))
        let stack = DictionaryResolver(dictionaries: [higher, lower])
        XCTAssertEqual(stack.conflictingOutlines, 4)
        XCTAssertEqual(stack.contextDependentOutlines, 2)
        XCTAssertNil(stack.lookup("dog"))
        XCTAssertNil(stack.lookup("hat"))
        XCTAssertNil(stack.lookup("numbers"))
        XCTAssertEqual(stack.lookup("kitten")?.preferredOutline, Outline("KAT"))
        XCTAssertEqual(stack.lookup("CAT")?.outlines, [Outline("KATS")!, Outline("KA")!])
        let cat = try XCTUnwrap(stack.exercises(limit: 20, maximumStrokes: 3).first { $0.cue == "cat" })
        XCTAssertEqual(cat.dictionaryRevision, stack.revision)
        XCTAssertTrue(cat.target.accepts(outline: Outline("KA"), text: nil))
        XCTAssertFalse(cat.target.accepts(outline: Outline("KAT"), text: nil))
        let reversed = DictionaryResolver(dictionaries: [lower, higher])
        XCTAssertTrue(reversed.lookup("cat")?.outlines.contains(Outline("KAT")!) == true)
        XCTAssertNotEqual(reversed.revision, stack.revision)
    }

    func testPlainTextTSVAndVersionedExerciseValidation() throws {
        let text = try ImportedExerciseSet(name: "Sentences", data: Data("Take a seat.\n\nThank you.\n".utf8), format: .text)
        XCTAssertEqual(text.exercises.count, 2)
        XCTAssertTrue(text.exercises[0].target.accepts(outline: Outline("S"), text: "Take   a seat."))
        XCTAssertFalse(text.exercises[0].target.accepts(outline: nil, text: "seat."))
        let tsv = try ImportedExerciseSet(name: "Alternatives", data: Data("cat\tKAT|KA\n".utf8), format: .tsv)
        XCTAssertTrue(tsv.exercises[0].target.accepts(outline: Outline("KA"), text: nil))
        let json = Data(#"{"version":1,"exercises":[{"cue":"Use the short form","text":"cat","outlines":["KA","KAT"],"validation":"preferredOutline","difficulty":4}]}"#.utf8)
        let custom = try ImportedExerciseSet(name: "JSON", data: json, format: .json)
        XCTAssertTrue(custom.exercises[0].target.accepts(outline: Outline("KA"), text: nil))
        XCTAssertFalse(custom.exercises[0].target.accepts(outline: Outline("KAT"), text: nil))
        let future = Data(#"{"version":2,"exercises":[]}"#.utf8)
        XCTAssertThrowsError(try ImportedExerciseSet(name: "Future", data: future, format: .json))
        XCTAssertThrowsError(try ImportedExerciseSet(name: "Bad strokes", data: Data("cat\tX/X\n".utf8), format: .tsv))
        XCTAssertThrowsError(try ImportedExerciseSet(name: "Missing field", data: Data("cat\n".utf8), format: .tsv))
    }

    func testVerifiedLapwingConceptProgressesToApplicationAndDelayedCheck() throws {
        let theory = LapwingTheory(bundledOutlines: ["sit": "SEUT", "pick": "PEUBG"])
        let shortI = try XCTUnwrap(theory.foundationExercises().first { $0.cue == "Short I" })
        let vocabulary = theory.vocabularyExercises(for: ["sit", "pick"], maximumStrokes: 1)
        let catalog = [shortI] + vocabulary
        var learner = LearnerModel()
        let date = Date(timeIntervalSince1970: 2000)
        let episode = UUID()
        func observe(_ exercise: ExerciseDefinition, assistance: Assistance, date: Date, episode: UUID) {
            var event = PracticeEvent(studentID: "local", sessionID: episode, kind: .answerSubmitted, exerciseID: exercise.id)
            event.date = date
            event.attemptNumber = 1
            event.target = exercise.target
            event.outline = exercise.target.outlines.first
            event.skillIDs = exercise.skills.map(\.id)
            event.correct = true
            event.assistance = assistance
            event.input = InputProvenance(origin: .ploverHID, timing: .completedStroke)
            event.theoryApplication = exercise.theoryApplication
            learner.observe(event)
        }
        var state = AdaptiveState(seed: 1)
        XCTAssertTrue(AdaptiveTrainer().recommend(from: [shortI], learner: learner, at: date, state: &state)?.showInitialHint == true)
        observe(shortI, assistance: .full, date: date, episode: episode)
        XCTAssertNil(learner.theoryApplication(from: catalog, at: date, episode: episode, excludingRecent: []))
        for _ in 0..<2 { observe(shortI, assistance: .none, date: date, episode: episode) }

        let local = try PloverDictionary(name: "personal", json: Data(#"{"P-BG":"pick"}"#.utf8))
        let preferred = DictionaryResolver(dictionaries: [local]).overlayVocabulary(catalog, extraLimit: 0, maximumStrokes: 3)
        let application = try XCTUnwrap(learner.theoryApplication(from: preferred, at: date, episode: episode, excludingRecent: []))
        XCTAssertEqual(application.exercise.cue, "sit")
        XCTAssertEqual(application.exercise.theoryApplication?.stage, .unfamiliarWord)
        XCTAssertFalse(application.showInitialHint)
        XCTAssertTrue(application.explanation.contains("short i"))
        observe(application.exercise, assistance: .none, date: date, episode: episode)
        let tomorrow = date.addingTimeInterval(86_400)
        XCTAssertNil(learner.theoryApplication(from: preferred, at: tomorrow, episode: episode, excludingRecent: []))
        let returned = UUID()
        let delayed = try XCTUnwrap(learner.theoryApplication(from: preferred, at: tomorrow, episode: returned, excludingRecent: []))
        XCTAssertEqual(delayed.exercise.theoryApplication?.stage, .delayedCheck)
        XCTAssertFalse(delayed.showInitialHint)
        observe(delayed.exercise, assistance: .none, date: tomorrow, episode: returned)
        XCTAssertNil(learner.theoryApplication(from: preferred, at: tomorrow, episode: returned, excludingRecent: []))
    }

    func testLapwingProviderSeparatesConceptAndDictionaryContext() throws {
        let theory = LapwingTheory(bundledOutlines: ["cat": "KAT", "cats": "KAT/-S"])
        XCTAssertEqual(theory.recommendedOutline(for: "CAT"), Outline("KAT"))
        XCTAssertEqual(theory.attribution.license, "MIT")
        let initial = try XCTUnwrap(theory.concepts.first { $0.skill.label == "Initial B" })
        let keys = theory.skillGraph.prerequisites(of: initial.skill.id).map(\.label)
        XCTAssertEqual(keys, ["P-", "W-"])
        XCTAssertEqual(theory.vocabularyExercises(for: ["cat", "cats"], maximumStrokes: 1).count, 1)
        let advanced = theory.vocabularyExercises(for: ["cat", "cats"], maximumStrokes: 2).last
        XCTAssertEqual(advanced?.dictionaryRevision, LapwingTheory.outlineRevision)
        XCTAssertEqual(advanced?.target.outlines.first?.notation, "KAT/-S")
    }
}
