import Foundation

public enum InputOrigin: String, Codable, Sendable {
    case keyboardChord, ploverHID, javelinTape, ploverLog, typedOutline, translatedText, stenoSquidTelemetry
}

public enum TimingQuality: String, Codable, Sendable {
    case unavailable, interrupted, submissionOnly, completedStroke
}

public struct InputProvenance: Codable, Equatable, Sendable {
    public let origin: InputOrigin
    public let timing: TimingQuality
    public var deviceProfile: String? = nil

    public init(origin: InputOrigin, timing: TimingQuality, deviceProfile: String? = nil) {
        self.origin = origin
        self.timing = timing
        self.deviceProfile = deviceProfile
    }

    public var exposesRawStroke: Bool {
        switch origin {
        case .keyboardChord, .ploverHID, .javelinTape, .ploverLog, .stenoSquidTelemetry: return true
        case .typedOutline, .translatedText: return false
        }
    }
}

public enum ValidationMode: String, Codable, Sendable {
    case exactOutline, alternativeOutlines, translatedText, preferredOutline, freeWriting
}

public enum Assistance: String, Codable, Sendable {
    case none, partial, full
}

public struct PracticeTarget: Codable, Equatable, Sendable {
    public let mode: ValidationMode
    public var text: String?
    public var outlines: [Outline]
    public var recallCue: String? = nil
    public var caseSensitive: Bool? = nil

    public var requiresRecall: Bool { text != nil || recallCue != nil }
    public var isConnectedText: Bool {
        caseSensitive == true || (text?.split(whereSeparator: \.isWhitespace).count ?? 0) > 1
    }

    public init(mode: ValidationMode, text: String? = nil, outlines: [Outline] = [], recallCue: String? = nil,
                caseSensitive: Bool? = nil) {
        self.mode = mode
        self.text = text
        self.outlines = outlines
        self.recallCue = recallCue
        self.caseSensitive = caseSensitive
    }

    public func accepts(outline: Outline?, text answer: String?) -> Bool {
        switch mode {
        case .exactOutline, .preferredOutline: return outline != nil && outline == outlines.first
        case .alternativeOutlines: return outline.map(outlines.contains) ?? false
        case .translatedText:
            guard let text, let answer else { return false }
            return normalizedText(answer) == normalizedText(text)
        case .freeWriting: return outline != nil || answer.map { !normalizedText($0).isEmpty } == true
        }
    }

    private func normalizedText(_ value: String) -> String {
        let spaced = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return caseSensitive == true ? spaced : spaced.lowercased()
    }
}

public enum PracticeEventKind: String, Codable, Sendable {
    case sessionStarted, promptPresented, strokeReceived, answerSubmitted, hintRevealed
    case promptSkipped, sessionPaused, sessionResumed, promptCompleted, sessionCompleted, sessionAbandoned
    case strokeRemoved, deliveryStarted, deliveryFinished, deliveryCancelled
}

public struct PracticeEvent: Codable, Equatable, Sendable {
    public var id = UUID()
    public var date = Date()
    public let studentID: String
    public let sessionID: UUID
    public var practiceEpisodeID: UUID? = nil
    public let kind: PracticeEventKind
    public let exerciseID: String
    public var exerciseVersion = 1
    public var promptID: String? = nil
    public var cue: String? = nil
    public var target: PracticeTarget? = nil
    public var skillIDs: [String] = []
    public var outline: Outline? = nil
    public var submittedNotation: String? = nil
    public var text: String? = nil
    public var attemptNumber: Int? = nil
    public var correct: Bool? = nil
    public var assistance: Assistance? = nil
    public var elapsed: TimeInterval? = nil
    public var activeDuration: TimeInterval? = nil
    public var firstStroke: TimeInterval? = nil
    public var interstroke: [TimeInterval]? = nil
    public var writerChordTrace: WriterChordTrace? = nil
    public var directlyMeasuredStrokeSeconds: TimeInterval? = nil
    public var deliveryDuration: TimeInterval? = nil
    public var input: InputProvenance? = nil
    public var theory: String? = nil
    public var inputSystem: String? = nil
    public var dictionaryRevision: String? = nil
    public var contrast: ChordContrast? = nil
    public var transfer: WordTransfer? = nil
    public var theoryApplication: TheoryApplication? = nil
    public var shownInstruction: String? = nil
    public var connectedPracticeSourceID: String? = nil
    public var recommendationReason: RecommendationReason? = nil
    public var recommendationExplanation: String? = nil
    public var adaptiveParametersVersion: Int? = nil

    public init(studentID: String, sessionID: UUID, kind: PracticeEventKind, exerciseID: String) {
        self.studentID = studentID
        self.sessionID = sessionID
        self.kind = kind
        self.exerciseID = exerciseID
    }

    public var firstAttempt: Bool { attemptNumber == 1 }

    public var affectsLearner: Bool {
        kind == .answerSubmitted || kind == .promptSkipped || activeDuration != nil
            || (kind == .strokeReceived && writerChordTrace != nil)
            || (kind == .promptPresented && (recommendationReason == .theoryCoaching || recommendationReason == .connectedApplication))
            || ((kind == .promptPresented || kind == .hintRevealed) && WordTransfer.wordKey(target?.text) != nil)
    }
}
