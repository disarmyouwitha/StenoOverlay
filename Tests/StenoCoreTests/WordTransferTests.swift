import Foundation
import XCTest
@testable import StenoCore

final class WordTransferTests: XCTestCase {
    private let contrast = ChordContrast(key: .rightT, base: .a, comparison: Outline("A")!, focus: Outline("AT")!, role: .comparison)
    private let now = Date(timeIntervalSince1970: 1_000)
    private let episode = UUID()
    private let trainer = AdaptiveTrainer()
    private let theory = LapwingTheory(bundledOutlines: ["cat": "KAT", "pat": "PAT", "sat": "SAT", "hat": "HAT"])

    func testTransferRequiresBothChordsAndUnexposedDictionaryCompatibleWord() throws {
        var learner = LearnerModel()
        let pool = theory.vocabularyExercises(for: ["cat", "pat", "sat", "hat"], maximumStrokes: 1)
        observeContrast(contrast, in: &learner, repetitions: 1)
        XCTAssertNil(recommend(learner: learner, from: pool))
        observeContrast(contrast.matchedRole, in: &learner, repetitions: 1)
        XCTAssertNil(recommend(learner: learner, from: pool), "One success on each chord is insufficient")
        observeContrast(contrast, in: &learner, repetitions: 1)
        observeContrast(contrast.matchedRole, in: &learner, repetitions: 1)
        var shown = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .promptPresented, exerciseID: "prior.cat")
        shown.date = now
        shown.target = pool[0].target
        learner.observe(shown)
        let local = try PloverDictionary(name: "personal", json: Data(#"{"PAT":"other","PA":"pat","SAT":"sat","SATS":"sat"}"#.utf8))
        let resolver = DictionaryResolver(dictionaries: [local])
        let withDictionary = resolver.overlayVocabulary(pool, extraLimit: 0, maximumStrokes: 2)
        let next = try XCTUnwrap(recommend(learner: learner, from: withDictionary))
        XCTAssertEqual(next.reason, .wordTransfer)
        XCTAssertEqual(next.exercise.cue, "sat")
        XCTAssertFalse(next.showInitialHint)
        XCTAssertEqual(next.exercise.dictionaryRevision, resolver.revision)
        XCTAssertEqual(next.exercise.target.outlines, [Outline("SAT")!, Outline("SATS")!])
    }

    func testDelayedTransferRequiresUnassistedSuccessAndTimeSinceLastExposure() throws {
        var learner = LearnerModel()
        observeContrast(contrast, in: &learner)
        observeContrast(contrast.matchedRole, in: &learner)
        let pool = theory.vocabularyExercises(for: ["cat"], maximumStrokes: 1)
        let first = try XCTUnwrap(recommend(learner: learner, from: pool))
        var attempt = answer(first.exercise, at: now, episode: episode)
        attempt.assistance = .full
        learner.observe(attempt)
        let tomorrow = now.addingTimeInterval(86_400)
        XCTAssertNil(recommend(learner: learner, from: pool, date: tomorrow, episode: UUID()))

        learner.observe(answer(first.exercise, at: now.addingTimeInterval(10), episode: episode))
        XCTAssertNil(recommend(learner: learner, from: pool, date: tomorrow, episode: UUID()),
                     "Recall after a guided transfer attempt is no longer an unfamiliar-word success")
        let nextPool = theory.vocabularyExercises(for: ["pat"], maximumStrokes: 1)
        let independent = try XCTUnwrap(recommend(learner: learner, from: nextPool))
        learner.observe(answer(independent.exercise, at: now.addingTimeInterval(10), episode: episode))
        XCTAssertNil(recommend(learner: learner, from: nextPool, date: tomorrow, episode: episode))
        var exposed = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .hintRevealed, exerciseID: "word.cat")
        exposed.date = tomorrow
        exposed.target = nextPool[0].target
        learner.observe(exposed)
        XCTAssertNil(recommend(learner: learner, from: nextPool, date: tomorrow.addingTimeInterval(10), episode: UUID()))
        let later = tomorrow.addingTimeInterval(86_400)
        let returnEpisode = UUID()
        let retest = try XCTUnwrap(recommend(learner: learner, from: nextPool, date: later, episode: returnEpisode))
        XCTAssertEqual(retest.reason, .delayedTransfer)
        XCTAssertFalse(retest.showInitialHint)
        learner.observe(answer(retest.exercise, at: later, episode: returnEpisode))
        XCTAssertEqual(learner.skills[retest.exercise.transfer!.skillID]?.retentionState, .delayedSuccess)
        XCTAssertNil(recommend(learner: learner, from: nextPool, date: later.addingTimeInterval(86_400), episode: UUID()))
    }

    func testShadowedBundledWordIsWithheldWhenLocalMappingIsContextual() throws {
        let pool = theory.vocabularyExercises(for: ["cat", "pat"], maximumStrokes: 1)
        let local = try PloverDictionary(name: "personal", json: Data(#"{"KAT":"{^cat}","PAT":"pet"}"#.utf8))
        let resolver = DictionaryResolver(dictionaries: [local])
        XCTAssertTrue(resolver.overlayVocabulary(pool, extraLimit: 0, maximumStrokes: 2).isEmpty)
    }

    func testTransferMissOffersRelevantTheoryAndSuccessOffersSentencePractice() throws {
        var learner = LearnerModel()
        observeContrast(contrast, in: &learner)
        observeContrast(contrast.matchedRole, in: &learner)
        let vocabulary = theory.vocabularyExercises(for: ["cat", "pat"], maximumStrokes: 1)
        let initial = try XCTUnwrap(recommend(learner: learner, from: vocabulary))
        var miss = answer(initial.exercise, at: now, episode: episode)
        miss.correct = false
        miss.outline = Outline("KA")
        learner.observe(miss)

        let foundations = theory.foundationExercises()
        XCTAssertNil(learner.theoryCoaching(from: foundations, excludingRecent: [], device: nil))
        let diagnostic = try XCTUnwrap(learner.guidedTransferDiagnostic(from: vocabulary, excludingRecent: [], device: nil))
        XCTAssertEqual(diagnostic.reason, .guidedDiagnostic)
        XCTAssertTrue(diagnostic.showInitialHint)
        var assistedMiss = answer(diagnostic.exercise, at: now.addingTimeInterval(1), episode: episode)
        assistedMiss.assistance = .full
        assistedMiss.correct = false
        assistedMiss.outline = Outline("KA")
        learner.observe(assistedMiss)
        let guided = try XCTUnwrap(learner.theoryCoaching(from: foundations, excludingRecent: [], device: nil))
        XCTAssertEqual(guided.reason, .theoryCoaching)
        XCTAssertEqual(guided.exercise.cue, "Final T")
        XCTAssertTrue(guided.showInitialHint)
        XCTAssertTrue(guided.exercise.instruction?.contains("right-bank T") == true)
        var presentation = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .promptPresented, exerciseID: guided.exercise.id)
        presentation.date = now.addingTimeInterval(10)
        presentation.recommendationReason = .theoryCoaching
        presentation.shownInstruction = guided.exercise.instruction
        learner.observe(presentation)
        XCTAssertNil(learner.theoryCoaching(from: foundations, excludingRecent: [], device: nil))

        let sentence = ExerciseDefinition(id: "copy", cue: "Pat the cat.",
            target: PracticeTarget(mode: .translatedText, text: "Pat the cat."),
            skills: [SkillDefinition(id: "sentence:cat", label: "Pat the cat.", domain: .connectedWriting)],
            source: "test", difficulty: 3, utility: 0.7, delivery: .visual)
        XCTAssertNil(learner.connectedApplication(from: [sentence], excludingRecent: [], at: now, maximumAge: 100))
        let next = try XCTUnwrap(recommend(learner: learner, from: vocabulary))
        XCTAssertEqual(next.exercise.cue, "pat")
        learner.observe(answer(next.exercise, at: now.addingTimeInterval(20), episode: episode))
        let applied = try XCTUnwrap(learner.connectedApplication(from: [sentence], excludingRecent: [],
                                                                  at: now.addingTimeInterval(21), maximumAge: 100))
        XCTAssertEqual(applied.reason, .connectedApplication)
        XCTAssertEqual(applied.exercise.target.mode, .translatedText)
        XCTAssertEqual(applied.exercise.skills.map(\.id), ["sentence:cat"])
        XCTAssertTrue(applied.explanation.contains("pat"))
        var state = AdaptiveState(seed: 5)
        let recommendations = (0..<7).compactMap { _ in
            trainer.recommend(from: foundations + [sentence], learner: learner, at: now.addingTimeInterval(30), state: &state)
        }
        XCTAssertTrue(recommendations.contains { $0.reason == .connectedApplication })
    }

    func testEstablishedRecallGetsAnExtraIndependentAttemptBeforeAutoHint() throws {
        var learner = LearnerModel()
        let exercise = try XCTUnwrap(theory.vocabularyExercises(for: ["cat"], maximumStrokes: 1).first)
        XCTAssertTrue(trainer.shouldRevealPartialHint(for: exercise, learner: learner, afterMisses: 1))
        for _ in 0..<12 { learner.observe(answer(exercise, at: now, episode: episode)) }
        XCTAssertFalse(trainer.shouldRevealPartialHint(for: exercise, learner: learner, afterMisses: 1))
        XCTAssertTrue(trainer.shouldRevealPartialHint(for: exercise, learner: learner, afterMisses: 2))
    }

    func testAssistanceFadesAfterGuidedSuccessAndReturnsAfterIndependentMisses() throws {
        let exercise = try XCTUnwrap(theory.vocabularyExercises(for: ["cat"], maximumStrokes: 1).first)
        var learner = LearnerModel()
        func recommendation() throws -> AdaptiveRecommendation {
            var state = AdaptiveState(seed: 14)
            return try XCTUnwrap(trainer.recommend(from: [exercise], learner: learner, at: now, state: &state))
        }

        XCTAssertTrue(try recommendation().showInitialHint)
        var guided = answer(exercise, at: now, episode: episode)
        guided.assistance = .full
        learner.observe(guided)
        XCTAssertEqual(learner.skills[exercise.skills[0].id]?.estimate(.recall).count, 0)
        XCTAssertFalse(try recommendation().showInitialHint)
        for expectedHint in [false, true] {
            var miss = answer(exercise, at: now, episode: episode)
            miss.correct = false
            miss.outline = Outline("KA")
            learner.observe(miss)
            XCTAssertEqual(try recommendation().showInitialHint, expectedHint)
        }
    }

    func testStrongConstituentSkillsAllowUnhintedIntroduction() throws {
        var learner = LearnerModel()
        let word = try XCTUnwrap(theory.vocabularyExercises(for: ["cat"], maximumStrokes: 1).first)
        XCTAssertFalse(trainer.readyForIndependentIntroduction(word, learner: learner))
        for key in [StenoPhysicalKey.leftK, .a, .rightT] {
            let exercise = try XCTUnwrap(theory.foundationExercises().first { $0.id == SkillDefinition.key(key).id })
            for _ in 0..<12 { learner.observe(answer(exercise, at: now, episode: episode)) }
        }
        var state = AdaptiveState(seed: 10)
        let next = try XCTUnwrap(trainer.recommend(from: [word], learner: learner, at: now, state: &state))
        XCTAssertEqual(next.reason, .newMaterial)
        XCTAssertFalse(next.showInitialHint)
    }

    private func recommend(learner: LearnerModel, from pool: [ExerciseDefinition], date: Date? = nil,
                           episode: UUID? = nil) -> AdaptiveRecommendation? {
        var state = AdaptiveState(seed: 13)
        for _ in 0..<5 {
            let next = trainer.recommend(from: pool, learner: learner, at: date ?? now, state: &state, episode: episode)
            if next?.exercise.transfer != nil { return next }
        }
        return nil
    }

    private func observeContrast(_ pair: ChordContrast, in learner: inout LearnerModel, repetitions: Int = 2) {
        let diagnosis = KeyDiagnostic(key: .rightT, omissions: 4, opportunities: 6, priority: 0.3)
        let exercise = pair.recommendation(observation: diagnosis, substitution: nil).exercise
        for _ in 0..<repetitions { learner.observe(answer(exercise, at: now, episode: episode)) }
    }

    private func answer(_ exercise: ExerciseDefinition, at date: Date, episode: UUID) -> PracticeEvent {
        var event = PracticeEvent(studentID: "local", sessionID: UUID(), kind: .answerSubmitted, exerciseID: exercise.id)
        event.date = date
        event.practiceEpisodeID = episode
        event.target = exercise.target
        event.contrast = exercise.contrast
        event.transfer = exercise.transfer
        event.outline = exercise.target.outlines.first
        event.input = InputProvenance(origin: .ploverHID, timing: .completedStroke)
        event.correct = true
        event.attemptNumber = 1
        event.assistance = Assistance.none
        event.skillIDs = exercise.skills.map(\.id)
        return event
    }
}
