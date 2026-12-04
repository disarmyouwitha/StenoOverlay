import Foundation
import XCTest
@testable import StenoCore

final class LearnerTests: XCTestCase {
    let session = UUID()
    let start = Date(timeIntervalSince1970: 1_000_000)

    func attempt(expected: String?, actual: String?, word: String? = nil,
                 origin: InputOrigin = .ploverHID, correct: Bool = false,
                 hint: Assistance = .none, session: UUID? = nil, offset: TimeInterval = 0,
                 number: Int = 1, elapsed: TimeInterval? = 1) -> PracticeEvent {
        var event = PracticeEvent(studentID: "student", sessionID: session ?? self.session,
                                  kind: .answerSubmitted, exerciseID: "drill")
        event.date = start.addingTimeInterval(offset)
        event.target = PracticeTarget(mode: expected == nil ? .translatedText : .exactOutline, text: word,
                                      outlines: expected.flatMap(Outline.init).map { [$0] } ?? [])
        event.outline = actual.flatMap(Outline.init)
        event.skillIDs = [word.map { "word:" + $0 } ?? "chord:" + (expected ?? "")]
        event.correct = correct
        event.attemptNumber = number
        event.assistance = hint
        event.elapsed = elapsed
        event.input = InputProvenance(origin: origin,
                                       timing: origin == .translatedText ? .submissionOnly : .completedStroke,
                                       deviceProfile: origin == .ploverHID ? "Test writer" : nil)
        return event
    }

    func testMissingFinalKeyDrivesDiagnosticWithoutWeakeningConstituentSkill() throws {
        var model = LearnerModel()
        for _ in 0..<6 {
            model.observe(attempt(expected: "KAT", actual: "KA", word: "cat", hint: .full))
        }
        for _ in 0..<4 {
            model.observe(attempt(expected: "PAT", actual: "PAT", word: "pat", correct: true, hint: .full))
        }
        let diagnosis = try XCTUnwrap(model.omissionDiagnostics().first)
        XCTAssertEqual(diagnosis.key, .rightT)
        XCTAssertEqual(diagnosis.omissions, 6)
        XCTAssertEqual(diagnosis.opportunities, 10)
        XCTAssertEqual(model.deviceErrors["Test writer"]?.keys[.rightT]?.omissionRate, 0.6)
        XCTAssertEqual(model.motorErrors.omissionsByHand[.right], 6)
        XCTAssertEqual(model.contextErrors["word:cat"]?.keys[.rightT]?.missing, 6)
        XCTAssertNil(model.skills["key:-T"])
        XCTAssertEqual(model.skills["word:cat"]?.estimate(.motor).standing(model.parameters), .weak)
        XCTAssertEqual(model.skills["word:cat"]?.estimate(.recall).standing(model.parameters), .unknown)
    }

    func testTranslatedAndTypedEvidenceCannotCreatePhysicalErrors() {
        var model = LearnerModel()
        model.observe(attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText))
        model.observe(attempt(expected: "KAT", actual: "KA", word: "cat", origin: .typedOutline))
        model.observe(attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText, correct: true, hint: .full))
        XCTAssertTrue(model.motorErrors.keys.isEmpty)
        let recall = model.skills["word:cat"]?.estimate(.recall)
        XCTAssertEqual(recall?.count, 2)
        XCTAssertEqual(recall?.standing(model.parameters), .limitedEvidence)
        XCTAssertLessThan(recall?.confidence(model.parameters) ?? 1, 0.2)
        XCTAssertNil(model.skills["word:dog"])
    }

    func testRetentionRequiresDelayedIndependentSessionAndIgnoresHints() {
        var model = LearnerModel()
        let twoDays = 2.0 * 24 * 60 * 60
        for index in 0..<9 {
            model.observe(attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText,
                                  correct: true, offset: Double(index)))
        }
        XCTAssertEqual(model.skills["word:cat"]?.estimate(.retention).count, 0)
        model.observe(attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText,
                              correct: true, hint: .full, session: UUID(), offset: twoDays))
        XCTAssertEqual(model.skills["word:cat"]?.retentionState, .learning)
        model.observe(attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText,
                              correct: true, session: UUID(), offset: twoDays + 60))
        XCTAssertEqual(model.skills["word:cat"]?.retentionState, .delayedSuccess)
        model.observe(attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText,
                              session: UUID(), offset: twoDays * 2))
        XCTAssertEqual(model.skills["word:cat"]?.retentionState, .struggling)
    }

    func testDelayedRecallAcrossEpisodesInOneContinuousRound() {
        var model = LearnerModel()
        let episode = UUID()
        let day = 86_400.0
        var first = attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText, correct: true)
        first.practiceEpisodeID = episode
        model.observe(first)
        var repeated = attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText, correct: true, offset: day)
        repeated.practiceEpisodeID = episode
        model.observe(repeated)
        XCTAssertEqual(model.skills["word:cat"]?.estimate(.retention).count, 0)
        var resumed = attempt(expected: nil, actual: nil, word: "cat", origin: .translatedText, correct: true, offset: 2 * day)
        resumed.practiceEpisodeID = UUID()
        model.observe(resumed)
        XCTAssertEqual(first.sessionID, resumed.sessionID)
        XCTAssertEqual(model.skills["word:cat"]?.retentionState, .delayedSuccess)
    }

    func testSubstitutionAmbiguityAndReplay() throws {
        let store = try EventStore(path: ":memory:")
        let events = [
            attempt(expected: "KAT", actual: "KAS", word: "cat", hint: .full),
            attempt(expected: "KAT", actual: "PAL", word: "cat", hint: .full),
            attempt(expected: "KAT/-S", actual: "KAT", word: "cats", hint: .full)
        ]
        try store.append(events, checkpoint: nil)
        var direct = LearnerModel()
        for event in events { direct.observe(event) }
        var replay = LearnerModel()
        try store.replay(student: "student") { replay.observe($0) }
        XCTAssertEqual(direct, replay)
        XCTAssertEqual(replay.motorErrors.substitutions, [KeySubstitution(expected: .rightT, performed: .rightS): 1])
        XCTAssertEqual(replay.motorErrors.omittedStrokes, 1)
    }
}
