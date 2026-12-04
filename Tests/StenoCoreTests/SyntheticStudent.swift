import Foundation
@testable import StenoCore

enum SyntheticStudent {
    case accurate, weakRightT, slow, inaccurate, hintDependent, interrupted, alternativeWriter, forgetful

    func answer(_ event: inout PracticeEvent, for exercise: ExerciseDefinition, step: Int,
                device: String = "Synthetic writer", afterDelay: Bool = false) {
        let expected = exercise.target.outlines.first
        let omitted = self == .weakRightT && expected?.strokes.contains { $0.keys.contains(.rightT) } == true
        let misses = omitted || (self == .inaccurate && !step.isMultiple(of: 5)) || (self == .forgetful && afterDelay)
        let assistance: Assistance = self == .hintDependent ? .full : .none
        var actual = expected
        if omitted, let expected {
            actual = Outline(strokes: expected.strokes.map { stroke in
                var keys = stroke.keys.filter { $0 != .rightT }
                if keys.isEmpty { keys = [.rightS] }
                return Stroke(keys: keys)
            })
        } else if misses {
            let wrong = Outline("-Z")!
            actual = wrong == expected ? Outline("-D") : wrong
        }
        if self == .alternativeWriter { actual = exercise.target.outlines.last }
        let translated = exercise.target.mode == .translatedText
        event.target = exercise.target
        event.outline = translated ? nil : actual
        event.text = translated ? (misses ? "unrelated text" : exercise.target.text) : nil
        event.attemptNumber = 1
        event.correct = exercise.target.accepts(outline: actual, text: event.text)
        event.assistance = assistance
        event.skillIDs = exercise.skills.map(\.id)
        let input: InputOrigin = translated ? .translatedText : .ploverHID
        var clock = PracticeClock()
        clock.present(at: 100, active: true)
        if self == .interrupted {
            clock.pause()
            clock.resume(at: 1_000)
        }
        let time = self == .slow ? 9.0 : 1.0
        event.elapsed = clock.elapsed(at: self == .interrupted ? 1_000 + time : 100 + time)
        let reliable: TimingQuality = translated ? .submissionOnly : .completedStroke
        event.input = InputProvenance(origin: input, timing: event.elapsed == nil ? .interrupted : reliable,
                                       deviceProfile: translated ? nil : device)
    }
}

struct TutorSimulation {
    var learner = LearnerModel()
    private(set) var events: [PracticeEvent] = []
    private(set) var state: AdaptiveState
    private(set) var time = Date(timeIntervalSince1970: 10_000)
    private var session = 1
    private let trainer = AdaptiveTrainer()

    init(seed: UInt64 = 7) { state = AdaptiveState(seed: seed) }

    mutating func newSession(days: Double) {
        time = time.addingTimeInterval(days * 86_400)
        session += 1
    }

    mutating func recommendation(from pool: [ExerciseDefinition], device: String? = nil) -> AdaptiveRecommendation? {
        trainer.recommend(from: pool, learner: learner, at: time, state: &state, device: device)
    }

    mutating func practice(_ exercise: ExerciseDefinition, as student: SyntheticStudent,
                           device: String = "Synthetic writer", afterDelay: Bool = false) {
        let count = events.count
        var event = PracticeEvent(studentID: "synthetic", sessionID: Self.uuid(session, prefix: 1),
                                  kind: .answerSubmitted, exerciseID: exercise.id)
        event.id = Self.uuid(count, prefix: 2)
        event.date = time
        student.answer(&event, for: exercise, step: count, device: device, afterDelay: afterDelay)
        learner.observe(event)
        state.observe(correct: event.correct ?? false, assistance: event.assistance ?? .none, elapsed: event.elapsed,
                      comfortableSeconds: learner.parameters.comfortableSeconds(for: exercise.target), parameters: trainer.parameters)
        events.append(event)
        time.addTimeInterval(5)
    }

    private static func uuid(_ number: Int, prefix: UInt8) -> UUID {
        UUID(uuid: (prefix, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                    UInt8(truncatingIfNeeded: number >> 8), UInt8(truncatingIfNeeded: number)))
    }
}
