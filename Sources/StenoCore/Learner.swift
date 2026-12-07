import Foundation

public enum SkillDomain: String, Codable, Sendable {
    case key, fingerCombination, chord, initial, final, vowel, phonetic, theory, word, brief
    case multistroke, transition, connectedWriting, fluency, retention
}

public struct SkillDefinition: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let domain: SkillDomain
    public var prerequisites: [String]

    public init(id: String, label: String, domain: SkillDomain, prerequisites: [String] = []) {
        self.id = id
        self.label = label
        self.domain = domain
        self.prerequisites = prerequisites
    }

    public static func key(_ key: StenoPhysicalKey) -> Self {
        Self(id: "key:" + key.rawValue, label: key.rawValue, domain: .key)
    }

    public static func chord(_ stroke: Stroke, domain: SkillDomain = .chord) -> Self {
        Self(id: "chord:" + stroke.notation(), label: stroke.notation(), domain: domain,
             prerequisites: stroke.keys.map { Self.key($0).id })
    }
}

public struct SkillGraph: Sendable {
    public private(set) var definitions: [String: SkillDefinition] = [:]

    public init(_ definitions: [SkillDefinition] = []) {
        for definition in definitions { self.definitions[definition.id] = definition }
    }

    public func prerequisites(of skillID: String) -> [SkillDefinition] {
        definitions[skillID]?.prerequisites.compactMap { definitions[$0] } ?? []
    }
}

public enum LearningDimension: String, CaseIterable, Codable, Sendable {
    case recognition, recall, motor, automaticity, retention
}

public enum SkillStanding: String, Codable, Sendable {
    case unknown, limitedEvidence, developing, weak, strong
}

public struct LearnerParameters: Codable, Equatable, Sendable {
    public var version = 1
    public var priorSuccesses = 2.0
    public var priorFailures = 2.0
    public var recentWindow = 24
    public var minimumEvidence = 4
    public var confidenceScale = 12.0
    public var weakAccuracy = 0.69
    public var strongAccuracy = 0.82
    public var comfortableRecallSeconds = 3.0
    public var comfortableMotorSeconds = 2.0
    public var delayedRecallSeconds: TimeInterval = 20 * 60 * 60

    public init() {}

    public func comfortableSeconds(for target: PracticeTarget) -> TimeInterval? {
        guard !target.isConnectedText else { return nil }
        return target.requiresRecall ? comfortableRecallSeconds : comfortableMotorSeconds
    }
}

public struct SkillObservation: Equatable, Sendable {
    public let eventID: UUID
    public let opportunity: Int
    public let sessionID: UUID
    public let episodeID: UUID
    public let date: Date
    public let correct: Bool
    public let assistance: Assistance
    public let deviceProfile: String?
    public let requiresRecall: Bool
    public let isConnectedText: Bool
    public let elapsed: TimeInterval?
}

public struct SkillEstimate: Equatable, Sendable {
    public private(set) var count = 0
    public private(set) var recent: [SkillObservation] = []
    public private(set) var lastSuccess: Date?
    public private(set) var lastSeen: Date?

    mutating func add(_ observation: SkillObservation, window: Int) {
        count += 1
        if lastSeen.map({ $0 < observation.date }) ?? true { lastSeen = observation.date }
        if observation.correct, lastSuccess.map({ $0 < observation.date }) ?? true {
            lastSuccess = observation.date
        }
        recent.append(observation)
        let overflow = recent.count - max(1, window)
        if overflow > 0 { recent.removeFirst(overflow) }
    }

    public func accuracy(_ parameters: LearnerParameters) -> Double? {
        guard !recent.isEmpty else { return nil }
        let successes = recent.filter(\.correct).count
        return (Double(successes) + parameters.priorSuccesses)
            / (Double(recent.count) + parameters.priorSuccesses + parameters.priorFailures)
    }

    public func confidence(_ parameters: LearnerParameters) -> Double {
        Double(recent.count) / (Double(recent.count) + max(1, parameters.confidenceScale))
    }

    public var medianLatency: TimeInterval? {
        let times = recent.compactMap { $0.correct ? $0.elapsed : nil }.sorted()
        guard !times.isEmpty else { return nil }
        let middle = times.count / 2
        return times.count.isMultiple(of: 2) ? (times[middle - 1] + times[middle]) / 2 : times[middle]
    }

    public func standing(_ parameters: LearnerParameters) -> SkillStanding {
        guard let accuracy = accuracy(parameters) else { return .unknown }
        guard recent.count >= max(1, parameters.minimumEvidence) else { return .limitedEvidence }
        if accuracy <= parameters.weakAccuracy { return .weak }
        if accuracy >= parameters.strongAccuracy { return .strong }
        return .developing
    }
}

public enum RetentionState: String, Codable, Sendable {
    case unknown, learning, delayedSuccess, struggling
}

public struct SkillHistory: Equatable, Sendable {
    public fileprivate(set) var dimensions: [LearningDimension: SkillEstimate] = [:]
    public fileprivate(set) var latest: [SkillObservation] = []
    public fileprivate(set) var firstTryCount = 0
    fileprivate var previousRecall: SkillObservation?

    public var retentionState: RetentionState {
        if let last = dimensions[.retention]?.recent.last { return last.correct ? .delayedSuccess : .struggling }
        return latest.isEmpty ? .unknown : .learning
    }

    public func estimate(_ dimension: LearningDimension) -> SkillEstimate {
        dimensions[dimension] ?? SkillEstimate()
    }
}

public struct StrokeFingerprint: Equatable, Sendable {
    public let missing: UInt32
    public let extra: UInt32
    public let matched: UInt32

    public init(expected: Stroke, actual: Stroke) {
        missing = expected.mask & ~actual.mask
        extra = actual.mask & ~expected.mask
        matched = expected.mask & actual.mask
    }

    public var substitution: KeySubstitution? {
        guard missing.nonzeroBitCount == 1, extra.nonzeroBitCount == 1,
              let expected = StenoPhysicalKey.allCases.first(where: { $0.bit == missing }),
              let performed = StenoPhysicalKey.allCases.first(where: { $0.bit == extra }) else { return nil }
        return KeySubstitution(expected: expected, performed: performed)
    }
}

public struct KeySubstitution: Hashable, Sendable {
    public let expected: StenoPhysicalKey
    public let performed: StenoPhysicalKey
}

public enum StenoHand: String, Hashable, Sendable {
    case left, middle, right
}

extension StenoPhysicalKey {
    public var hand: StenoHand {
        switch self {
        case .leftS, .leftT, .leftK, .leftP, .leftW, .leftH, .leftR: return .left
        case .rightF, .rightR, .rightP, .rightB, .rightL, .rightG, .rightT, .rightS, .rightD, .rightZ: return .right
        case .number, .a, .o, .star, .e, .u: return .middle
        }
    }
}

public struct KeyErrors: Equatable, Sendable {
    public fileprivate(set) var expected = 0
    public fileprivate(set) var absent = 0
    public fileprivate(set) var missing = 0
    public fileprivate(set) var extra = 0

    public var omissionRate: Double? { expected == 0 ? nil : Double(missing) / Double(expected) }
    public var additionRate: Double? { absent == 0 ? nil : Double(extra) / Double(absent) }
}

public struct MotorErrors: Equatable, Sendable {
    public private(set) var keys: [StenoPhysicalKey: KeyErrors] = [:]
    public private(set) var substitutions: [KeySubstitution: Int] = [:]
    public private(set) var failedChords: [Stroke: Int] = [:]
    public private(set) var chordOpportunities: [Stroke: Int] = [:]
    public private(set) var omissionsByChord: [StenoPhysicalKey: [Stroke: Int]] = [:]
    public private(set) var omissionsByHand: [StenoHand: Int] = [:]
    public private(set) var additionsByHand: [StenoHand: Int] = [:]
    public private(set) var unalignedAnswers = 0
    public private(set) var omittedStrokes = 0
    public private(set) var extraStrokes = 0
    public private(set) var transitions: [StrokeTransition: TransitionEvidence] = [:]

    mutating func add(expected: Outline, actual: Outline) {
        if expected.strokes.count == 1 && actual.strokes.count == 1 {
            add(expected: expected.strokes[0], actual: actual.strokes[0])
            return
        }
        let alignment = StrokeAlignment(expected: expected, actual: actual)
        guard !alignment.isAmbiguous else {
            unalignedAnswers += 1
            return
        }
        var previousPair: (expected: Int, actual: Int)?
        for step in alignment.steps {
            switch step {
            case .match(let wanted, let written), .substitute(let wanted, let written):
                add(expected: expected.strokes[wanted], actual: actual.strokes[written])
                if let previousPair, previousPair.expected + 1 == wanted, previousPair.actual + 1 == written {
                    let required = StrokeTransition(from: expected.strokes[previousPair.expected], to: expected.strokes[wanted])
                    let completed = required.from == actual.strokes[previousPair.actual] && required.to == actual.strokes[written]
                    transitions[required, default: TransitionEvidence()].observe(correct: completed)
                }
                previousPair = (wanted, written)
            case .delete:
                omittedStrokes += 1
                previousPair = nil
            case .insert:
                extraStrokes += 1
                previousPair = nil
            }
        }
    }

    private mutating func add(expected wanted: Stroke, actual written: Stroke) {
        chordOpportunities[wanted, default: 0] += 1
        if wanted != written { failedChords[wanted, default: 0] += 1 }
        let mismatch = StrokeFingerprint(expected: wanted, actual: written)
        if let substitution = mismatch.substitution { substitutions[substitution, default: 0] += 1 }
        for key in StenoPhysicalKey.allCases {
            if wanted.mask & key.bit != 0 {
                keys[key, default: KeyErrors()].expected += 1
                if mismatch.missing & key.bit != 0 {
                    keys[key, default: KeyErrors()].missing += 1
                    omissionsByHand[key.hand, default: 0] += 1
                    omissionsByChord[key, default: [:]][wanted, default: 0] += 1
                }
            } else {
                keys[key, default: KeyErrors()].absent += 1
                if mismatch.extra & key.bit != 0 {
                    keys[key, default: KeyErrors()].extra += 1
                    additionsByHand[key.hand, default: 0] += 1
                }
            }
        }
    }
}

public struct KeyDiagnostic: Equatable, Sendable {
    public let key: StenoPhysicalKey
    public let omissions: Int
    public let opportunities: Int
    public let priority: Double
}

public struct LearnerModel: Equatable, Sendable {
    public let parameters: LearnerParameters
    public private(set) var skills: [String: SkillHistory] = [:]
    public private(set) var motorErrors = MotorErrors()
    public private(set) var contextErrors: [String: MotorErrors] = [:]
    public private(set) var deviceErrors: [String: MotorErrors] = [:]
    public private(set) var metrics = PracticeMetrics()
    public private(set) var physicalTiming = PhysicalTimingHistory()
    public private(set) var fluency = FluencyHistory()
    struct ObservedTransfer: Equatable, Sendable {
        let lesson: WordTransfer
        var contrast: ChordContrast { lesson.contrast }
        var result = TransferResult()
    }

    private(set) var wordExposures: [String: Date] = [:]
    private(set) var observedContrasts: [String: ChordContrast] = [:]
    private(set) var instructionExposures: [String: Date] = [:]
    private(set) var transferResults: [String: ObservedTransfer] = [:]
    private(set) var theoryApplications: [TheoryApplication.ID: TheoryApplicationResult] = [:]
    public private(set) var firstAttempts = 0
    public private(set) var firstTrySuccesses = 0
    private struct MotorSample: Equatable, Sendable {
        let expected: Outline
        let actual: Outline
        let isWord: Bool
    }

    private var recentMotor: [MotorSample] = []
    private var recentMotorByDevice: [String: [MotorSample]] = [:]

    public init(parameters: LearnerParameters = LearnerParameters()) {
        self.parameters = parameters
    }

    /// Consume in event-store replay order. The store deduplicates by event UUID before replay.
    public mutating func observe(_ event: PracticeEvent) {
        metrics.observe(event)
        physicalTiming.observe(event)
        fluency.observe(event)
        if event.kind == .promptPresented,
           event.recommendationReason == .theoryCoaching || event.recommendationReason == .connectedApplication {
            instructionExposures[event.exerciseID] = event.date
            if let source = event.connectedPracticeSourceID { instructionExposures["connected:" + source] = event.date }
        }
        if [.promptPresented, .answerSubmitted, .hintRevealed].contains(event.kind),
           let word = WordTransfer.wordKey(event.target?.text),
           wordExposures[word].map({ $0 < event.date }) ?? true {
            wordExposures[word] = event.date
        }
        guard event.kind == .answerSubmitted, let correct = event.correct,
              let input = event.input, let target = event.target, target.mode != .freeWriting,
              let assistance = event.assistance else { return }
        if event.firstAttempt {
            firstAttempts += 1
            if correct { firstTrySuccesses += 1 }
        }
        let elapsed = input.timing == .completedStroke || input.timing == .submissionOnly ? event.elapsed : nil
        let observation = SkillObservation(eventID: event.id, opportunity: firstAttempts, sessionID: event.sessionID,
                                           episodeID: event.practiceEpisodeID ?? event.sessionID, date: event.date,
                                           correct: correct, assistance: assistance, deviceProfile: input.deviceProfile, requiresRecall: target.requiresRecall,
                                           isConnectedText: target.isConnectedText, elapsed: elapsed)
        let precise = target.mode == .exactOutline || target.mode == .preferredOutline
        let rawMotorTask = precise && input.exposesRawStroke && event.outline != nil && target.outlines.first != nil
        if rawMotorTask, let expected = target.outlines.first, let actual = event.outline {
            motorErrors.add(expected: expected, actual: actual)
            if let device = input.deviceProfile { deviceErrors[device, default: MotorErrors()].add(expected: expected, actual: actual) }
            for skill in Set(event.skillIDs) { contextErrors[skill, default: MotorErrors()].add(expected: expected, actual: actual) }
            if event.firstAttempt {
                let sample = MotorSample(expected: expected, actual: actual, isWord: WordTransfer.wordKey(target.text) != nil)
                let window = max(parameters.recentWindow, 1)
                Self.append(sample, to: &recentMotor, keeping: window)
                if let device = input.deviceProfile {
                    Self.append(sample, to: &recentMotorByDevice[device, default: []], keeping: window)
                }
            }
        }
        guard event.firstAttempt else { return }
        if rawMotorTask, let contrast = event.contrast {
            observedContrasts[contrast.groupID] = contrast.role == .focus ? contrast.matchedRole : contrast
        }
        if let transfer = event.transfer, let outline = event.outline, input.origin != .translatedText {
            transferResults[transfer.skillID, default: ObservedTransfer(lesson: transfer)]
                .result.observe(observation, lesson: transfer, outline: outline, minimumDelay: parameters.delayedRecallSeconds)
        }
        if let application = event.theoryApplication {
            theoryApplications[application.id, default: TheoryApplicationResult()].observe(
                observation, application: application, outline: event.outline, minimumDelay: parameters.delayedRecallSeconds
            )
        }
        for skill in Set(event.skillIDs) {
            var history = skills[skill, default: SkillHistory()]
            update(&history, observation: observation, target: target, outlineMatched: event.outline != nil,
                   rawMotorTask: rawMotorTask)
            skills[skill] = history
        }
    }

    private func update(_ history: inout SkillHistory, observation: SkillObservation,
                        target: PracticeTarget, outlineMatched: Bool, rawMotorTask: Bool) {
        let window = max(1, parameters.recentWindow)
        history.firstTryCount += 1
        history.latest.append(observation)
        if history.latest.count > window { history.latest.removeFirst() }

        if outlineMatched, !target.requiresRecall || observation.assistance != .none {
            history.dimensions[.recognition, default: SkillEstimate()].add(observation, window: window)
        }
        if rawMotorTask {
            history.dimensions[.motor, default: SkillEstimate()].add(observation, window: window)
        }
        let recalls = target.requiresRecall && observation.assistance == .none
        if recalls {
            history.dimensions[.recall, default: SkillEstimate()].add(observation, window: window)
            if let previous = history.previousRecall, previous.episodeID != observation.episodeID,
               observation.date.timeIntervalSince(previous.date) >= parameters.delayedRecallSeconds {
                history.dimensions[.retention, default: SkillEstimate()].add(observation, window: window)
            }
            // Keep the last success as a baseline for delayed recall and move it forward on a successful attempt.
            if observation.correct, history.previousRecall.map({ $0.date <= observation.date }) ?? true {
                history.previousRecall = observation
            }
        }
        if (recalls || rawMotorTask && !target.requiresRecall), let elapsed = observation.elapsed,
           elapsed >= 0, let limit = parameters.comfortableSeconds(for: target) {
            let timed = SkillObservation(eventID: observation.eventID, opportunity: observation.opportunity, sessionID: observation.sessionID,
                                         episodeID: observation.episodeID, date: observation.date,
                                         correct: observation.correct && elapsed <= limit, assistance: observation.assistance,
                                         deviceProfile: observation.deviceProfile,
                                         requiresRecall: observation.requiresRecall, isConnectedText: observation.isConnectedText,
                                         elapsed: elapsed)
            history.dimensions[.automaticity, default: SkillEstimate()].add(timed, window: window)
        }
    }

    private static func append(_ sample: MotorSample, to recent: inout [MotorSample], keeping window: Int) {
        recent.append(sample)
        let overflow = recent.count - window
        if overflow > 0 { recent.removeFirst(overflow) }
    }

    public var diagnosticErrors: MotorErrors { diagnosticErrors(device: nil) }

    public func diagnosticErrors(device: String?) -> MotorErrors {
        let samples = device.map { recentMotorByDevice[$0] ?? [] } ?? recentMotor
        var errors = MotorErrors()
        for item in samples { errors.add(expected: item.expected, actual: item.actual) }
        return errors
    }

    func omissionContexts(for key: StenoPhysicalKey, device: String?) -> (words: KeyErrors?, isolation: KeyErrors?) {
        let samples = device.map { recentMotorByDevice[$0] ?? [] } ?? recentMotor
        var words = MotorErrors()
        var isolation = MotorErrors()
        for sample in samples {
            if sample.isWord {
                words.add(expected: sample.expected, actual: sample.actual)
            } else if sample.expected.strokes == [Stroke(keys: [key])] {
                isolation.add(expected: sample.expected, actual: sample.actual)
            }
        }
        return (words.keys[key], isolation.keys[key])
    }

    public func omissionDiagnostics(minimumOmissions: Int = 2, device: String? = nil) -> [KeyDiagnostic] {
        diagnosticErrors(device: device).keys.compactMap { key, evidence -> KeyDiagnostic? in
            guard evidence.missing >= minimumOmissions, let rate = evidence.omissionRate else { return nil }
            let confidence = Double(evidence.expected) / (Double(evidence.expected) + parameters.confidenceScale)
            return KeyDiagnostic(key: key, omissions: evidence.missing, opportunities: evidence.expected, priority: rate * confidence)
        }.sorted { lhs, rhs in
            lhs.priority == rhs.priority ? lhs.key.rawValue < rhs.key.rawValue : lhs.priority > rhs.priority
        }
    }
}
