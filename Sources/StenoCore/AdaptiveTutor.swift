import Foundation

public enum ExerciseHintPolicy: String, Codable, Sendable {
    case none, introduceOutline, onRequest
}

public enum ExerciseSelectionPolicy: String, Codable, Sendable {
    case adaptivePool, ordered
}

public enum ExerciseCompletionPolicy: String, Codable, Sendable {
    case correctOrSkip, singleSubmission
}

public enum ExerciseDelivery: String, Codable, Sendable {
    case visual, localDictation
}

public struct ExerciseDefinition: Codable, Equatable, Sendable {
    public let id: String
    public let version: Int
    public let cue: String
    public let target: PracticeTarget
    public let skills: [SkillDefinition]
    public let source: String
    public let selection: ExerciseSelectionPolicy
    public let hints: ExerciseHintPolicy
    public let completion: ExerciseCompletionPolicy
    public let difficulty: Int
    public let utility: Double
    public var theoryID: String? = nil
    public var dictionaryRevision: String? = nil
    public var delivery: ExerciseDelivery? = nil
    public var contrast: ChordContrast? = nil
    public var transfer: WordTransfer? = nil
    public var transferEligible: Bool? = nil
    public var instruction: String? = nil
    public var foundationStage: FoundationStage? = nil
    var theoryExamples: [String: Outline]? = nil
    public var theoryApplication: TheoryApplication? = nil
    var connectedPracticeSourceID: String? = nil

    public init(id: String, version: Int = 1, cue: String, target: PracticeTarget,
                skills: [SkillDefinition], source: String, selection: ExerciseSelectionPolicy = .adaptivePool,
                hints: ExerciseHintPolicy = .none, completion: ExerciseCompletionPolicy = .correctOrSkip,
                difficulty: Int, utility: Double, theoryID: String? = nil, dictionaryRevision: String? = nil,
                delivery: ExerciseDelivery? = nil) {
        self.id = id
        self.version = version
        self.cue = cue
        self.target = target
        self.skills = skills
        self.source = source
        self.selection = selection
        self.hints = hints
        self.completion = completion
        self.difficulty = difficulty
        self.utility = utility
        self.theoryID = theoryID
        self.dictionaryRevision = dictionaryRevision
        self.delivery = delivery
    }
}

public enum ReviewTrigger: String, Codable, Sendable {
    case error, assisted, hesitant, comfortable, unmeasured, delayedSuccess, regression
}

public struct ReviewState: Equatable, Sendable {
    public let trigger: ReviewTrigger
    public let due: Date
    public let interveningUntil: Int?

    public func isDue(at date: Date, opportunity: Int) -> Bool {
        date >= due || (interveningUntil.map { opportunity >= $0 } ?? false)
    }
}

public struct AdaptiveParameters: Codable, Equatable, Sendable {
    public var version = 9
    public var paceFoundations = false
    public var foundationWindow = 12
    public var foundationMinimumAttempts = 8
    public var foundationAdvanceAccuracy = 0.80
    public var letterVariety = 6
    public var combinationVariety = 4
    public var starterWordVariety = 4
    public var weaknessWeight = 0.30
    public var reviewWeight = 0.25
    public var utilityWeight = 0.20
    public var diagnosticWeight = 0.15
    public var noveltyWeight = 0.10
    public var shortlist = 12
    public var cooldown = 3
    public var dailyTransferAttempts = 2
    public var establishedSkillHintMisses = 2
    public var connectedApplicationSeconds = 24.0 * 3_600
    public var failedIntervening = 3
    public var assistedIntervening = 5
    public var hesitantIntervening = 8
    public var earlyReviewFallbackSeconds = 10.0 * 60
    public var comfortableFirstSeconds = 3_600.0
    public var comfortableRepeatedSeconds = 20.0 * 3_600
    public var delayedReviewSeconds = 3.0 * 86_400
    public var difficultyWindow = 8
    public var difficultyConfirmations = 2
    public var investigateBelow = 0.75
    public var advanceAbove = 0.95
    public var maxDifficulty = 5

    public init() {}
}

public struct ReviewScheduler: Sendable {
    public var parameters: AdaptiveParameters

    public init(parameters: AdaptiveParameters = AdaptiveParameters()) { self.parameters = parameters }

    public func state(for history: SkillHistory, comfortableSeconds: TimeInterval?) -> ReviewState? {
        guard let last = history.latest.last else { return nil }
        func soon(_ trigger: ReviewTrigger, _ intervening: Int) -> ReviewState {
            ReviewState(trigger: trigger, due: last.date.addingTimeInterval(parameters.earlyReviewFallbackSeconds),
                        interveningUntil: last.opportunity + max(1, intervening))
        }
        if !last.correct {
            let previouslyRetained = history.estimate(.retention).recent.contains(where: \.correct)
            return soon(previouslyRetained ? .regression : .error, parameters.failedIntervening)
        }
        if last.assistance != .none { return soon(.assisted, parameters.assistedIntervening) }
        if let elapsed = last.elapsed, let comfortableSeconds, elapsed > comfortableSeconds {
            return soon(.hesitant, parameters.hesitantIntervening)
        }
        if let delayed = history.estimate(.retention).recent.last, delayed.correct, delayed.eventID == last.eventID {
            return ReviewState(trigger: .delayedSuccess,
                               due: last.date.addingTimeInterval(parameters.delayedReviewSeconds), interveningUntil: nil)
        }
        let consecutive = history.latest.reversed().prefix {
            guard $0.correct, $0.assistance == .none else { return false }
            guard let elapsed = $0.elapsed, let comfortableSeconds else { return true }
            return elapsed <= comfortableSeconds
        }.count
        let wait = consecutive >= 2 ? parameters.comfortableRepeatedSeconds : parameters.comfortableFirstSeconds
        return ReviewState(trigger: last.elapsed == nil || comfortableSeconds == nil ? .unmeasured : .comfortable,
                           due: last.date.addingTimeInterval(wait), interveningUntil: nil)
    }
}

public enum RecommendationReason: String, Codable, Sendable {
    case foundationPractice, keyOmission, keyContrast, wordTransfer, guidedDiagnostic, delayedTransfer, theoryCoaching, theoryApplication, connectedApplication, dueReview, weakSkill, fluency, newMaterial, reinforcement
}

public struct AdaptiveRecommendation: Codable, Equatable, Sendable {
    public let exercise: ExerciseDefinition
    public let reason: RecommendationReason
    public let explanation: String
    public let showInitialHint: Bool
}

public struct AdaptiveState: Codable, Sendable {
    public private(set) var difficulty = 1
    public private(set) var selectedIDs: [String] = []
    private var seed: UInt64
    private var sample: [Response] = []
    private var direction = 0
    private var agreements = 0
    private var selections = 0
    fileprivate var pendingContrast: AdaptiveRecommendation? = nil

    private struct Response: Codable, Sendable {
        let correct: Bool
        let assisted: Bool
        let comfortable: Bool?
    }

    public init(seed: UInt64, initialDifficulty: Int = 1) {
        self.seed = seed
        difficulty = max(1, initialDifficulty)
    }

    public mutating func observe(correct: Bool, assistance: Assistance, elapsed: TimeInterval?,
                                 comfortableSeconds: TimeInterval?, parameters: AdaptiveParameters) {
        sample.append(Response(correct: correct, assisted: assistance != .none,
                               comfortable: elapsed.flatMap { elapsed in comfortableSeconds.map { elapsed <= $0 } }))
        guard sample.count >= max(1, parameters.difficultyWindow) else { return }
        let independent = sample.filter { !$0.assisted }
        let accuracy = Double(independent.filter(\.correct).count) / Double(max(1, independent.count))
        let timed = independent.compactMap(\.comfortable)
        let comfortable = Double(timed.filter { $0 }.count) / Double(max(1, timed.count))
        let enoughIndependent = independent.count * 4 >= sample.count * 3
        var proposed = 0
        if enoughIndependent, accuracy < parameters.investigateBelow { proposed = -1 }
        if enoughIndependent, accuracy > parameters.advanceAbove,
           timed.count < 4 || comfortable >= 0.75 { proposed = 1 }
        sample.removeAll(keepingCapacity: true)

        if proposed != 0, proposed == direction {
            agreements += 1
        } else {
            direction = proposed
            agreements = proposed == 0 ? 0 : 1
        }
        if agreements >= max(1, parameters.difficultyConfirmations) {
            difficulty = max(1, min(parameters.maxDifficulty, difficulty + direction))
            agreements = 0
        }
    }

    fileprivate mutating func randomUnit() -> Double {
        // SplitMix64 produces reproducible draws on every supported Swift platform.
        seed &+= 0x9e3779b97f4a7c15
        var value = seed
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        value ^= value >> 31
        return Double(value >> 11) / 9_007_199_254_740_992
    }

    fileprivate var rotation: Int { selections % 6 }

    fileprivate mutating func selected(_ id: String, cooldown: Int) {
        selections += 1
        selectedIDs.append(id)
        let overflow = selectedIDs.count - max(1, cooldown)
        if overflow > 0 { selectedIDs.removeFirst(overflow) }
    }
}

public struct AdaptiveTrainer: Sendable {
    public let parameters: AdaptiveParameters

    public init(parameters: AdaptiveParameters = AdaptiveParameters()) { self.parameters = parameters }

    public func startingDifficulty(from exercises: [ExerciseDefinition], learner: LearnerModel) -> Int {
        var difficultyBySkill: [String: Int] = [:]
        for exercise in exercises where exercise.difficulty >= 2 {
            guard let skill = exercise.skills.first, let observations = learner.skills[skill.id] else { continue }
            let dimension: LearningDimension = exercise.target.requiresRecall ? .recall : .motor
            guard observations.estimate(dimension).standing(learner.parameters) == .strong else { continue }
            difficultyBySkill[skill.id] = max(difficultyBySkill[skill.id] ?? 1, exercise.difficulty)
        }
        let known = difficultyBySkill.values
        if known.filter({ $0 >= 4 }).count >= 2 { return 4 }
        if known.filter({ $0 >= 3 }).count >= 2 { return 3 }
        if known.filter({ $0 >= 2 }).count >= 3 { return 2 }
        return 1
    }

    public func isWithinFoundationPacing(_ exercise: ExerciseDefinition, from exercises: [ExerciseDefinition],
                                         learner: LearnerModel) -> Bool {
        !parameters.paceFoundations || FoundationPacing.evaluate(exercises: exercises, learner: learner, parameters: parameters)
            .allows(exercise)
    }

    public func recommend(from exercises: [ExerciseDefinition], learner: LearnerModel, at date: Date,
                          state: inout AdaptiveState, device: String? = nil, episode: UUID? = nil) -> AdaptiveRecommendation? {
        let pacing = parameters.paceFoundations
            ? FoundationPacing.evaluate(exercises: exercises, learner: learner, parameters: parameters) : nil
        let allowsAdvanced = pacing == nil || pacing?.stage == .openPractice
        if state.pendingContrast == nil, state.rotation == 2,
           let coaching = learner.guidedTransferDiagnostic(from: exercises, excludingRecent: state.selectedIDs, device: device)
                ?? learner.theoryCoaching(from: exercises, excludingRecent: state.selectedIDs, device: device) {
            state.selected(coaching.exercise.id, cooldown: parameters.cooldown)
            return coaching
        }
        if state.pendingContrast == nil, state.rotation == 5,
           let sentence = learner.connectedApplication(from: exercises, excludingRecent: state.selectedIDs,
                                                       at: date, maximumAge: parameters.connectedApplicationSeconds) {
            state.selected(sentence.exercise.id, cooldown: parameters.cooldown)
            return sentence
        }
        if state.pendingContrast == nil, state.rotation == 4,
           let transfer = learner.transferRecommendation(from: exercises, at: date, episode: episode, device: device,
                                                         excludingRecent: state.selectedIDs, attemptLimit: parameters.dailyTransferAttempts) {
            state.selected(transfer.exercise.id, cooldown: parameters.cooldown)
            return transfer
        }
        if state.pendingContrast == nil, state.rotation == 5,
           let application = learner.theoryApplication(from: exercises, at: date, episode: episode, excludingRecent: state.selectedIDs) {
            state.selected(application.exercise.id, cooldown: parameters.cooldown)
            return application
        }
        if let next = contrastRecommendation(learner: learner, state: &state, device: device) { return next }
        let diagnostics = Dictionary(uniqueKeysWithValues: learner.omissionDiagnostics(device: device).map {
            (SkillDefinition.key($0.key).id, $0)
        })
        let reviews = ReviewScheduler(parameters: parameters)
        let candidates = exercises.filter { $0.selection == .adaptivePool && (pacing?.allows($0) ?? true) }
        let nearby = candidates.filter { exercise in
            if !allowsAdvanced || pacing?.prepared(exercise) == true { return true }
            if exercise.difficulty <= state.difficulty + 1 { return true }
            // Keep previously practiced material eligible for review when current difficulty falls.
            guard let id = exercise.skills.first?.id, let history = learner.skills[id] else { return false }
            let comfortable = learner.parameters.comfortableSeconds(for: exercise.target)
            return reviews.state(for: history, comfortableSeconds: comfortable)?
                .isDue(at: date, opportunity: learner.firstAttempts) == true
        }
        let corrections = nearby.filter {
            pacing?.correction(for: $0, parameters: parameters) != nil && !state.selectedIDs.contains($0.id)
        }
        let frontier = nearby.filter { $0.foundationStage == pacing?.stage }
        let staged = !allowsAdvanced && !frontier.isEmpty && state.rotation.isMultiple(of: 2)
        let playable: [ExerciseDefinition]
        if state.rotation == 0, !corrections.isEmpty {
            playable = corrections
        } else {
            playable = staged ? frontier : (nearby.isEmpty ? candidates : nearby)
        }
        let fresh = playable.filter { !state.selectedIDs.contains($0.id) }
        let available = fresh.isEmpty ? playable : fresh
        let difficulty = state.difficulty
        let fluency = learner.fluency.assessments(device: device)
        var ranked: [Candidate] = available.map { exercise in
            score(exercise, learner: learner, diagnostics: diagnostics, reviews: reviews, at: date,
                  difficulty: difficulty, pacing: pacing, fluency: fluency[exercise.id])
        }
        ranked.sort { lhs, rhs in
            if lhs.score == rhs.score { return lhs.exercise.id < rhs.exercise.id }
            return lhs.score > rhs.score
        }
        guard !ranked.isEmpty else { return nil }

        let focused: [Candidate]
        switch state.rotation {
        case 1: focused = ranked.filter { $0.reason == .keyOmission }
        case 3: focused = ranked.filter { $0.due }
        case 5:
            let prepared = ranked.filter { $0.novel && pacing?.prepared($0.exercise) == true }
            let vocabulary = prepared.filter { $0.exercise.target.text != nil }
            focused = vocabulary.isEmpty ? (prepared.isEmpty ? ranked.filter(\.novel) : prepared) : vocabulary
        default: focused = []
        }
        let pool = Array((focused.isEmpty ? ranked : focused).prefix(max(1, parameters.shortlist)))
        let weights = pool.map { pow(max(0.01, $0.score), 2) }
        var ticket = state.randomUnit() * weights.reduce(0, +)
        var choice = pool[0]
        for (item, weight) in zip(pool, weights) {
            choice = item
            ticket -= weight
            if ticket < 0 { break }
        }
        state.selected(choice.exercise.id, cooldown: parameters.cooldown)
        let guidance = adaptiveAssistance(for: choice.exercise, learner: learner)
        return AdaptiveRecommendation(exercise: choice.exercise, reason: choice.reason,
                                      explanation: choice.novel ? choice.explanation : (guidance ?? choice.explanation),
                                      showInitialHint: guidance != nil)
    }

    private func contrastRecommendation(learner: LearnerModel, state: inout AdaptiveState,
                                        device: String?) -> AdaptiveRecommendation? {
        if let next = state.pendingContrast {
            state.pendingContrast = nil
            state.selected(next.exercise.id, cooldown: parameters.cooldown)
            return next
        }
        guard state.rotation == 1 || state.rotation == 4 else { return nil }
        for (pair, observation, replacement) in learner.contrasts(device: device) {
            let focus = pair.matchedRole
            guard !state.selectedIDs.contains(pair.skillID), !state.selectedIDs.contains(focus.skillID) else { continue }
            guard !learner.hasRepeatedContrastSuccess(pair, device: device) else { continue }
            state.pendingContrast = focus.recommendation(observation: observation, substitution: replacement)
            let first = pair.recommendation(observation: observation, substitution: replacement)
            state.selected(first.exercise.id, cooldown: parameters.cooldown)
            return first
        }
        return nil
    }

    private struct Candidate {
        let exercise: ExerciseDefinition
        let score: Double
        let due: Bool
        let novel: Bool
        let reason: RecommendationReason
        let explanation: String
    }

    private func score(_ exercise: ExerciseDefinition, learner: LearnerModel, diagnostics: [String: KeyDiagnostic],
                       reviews: ReviewScheduler, at date: Date, difficulty: Int, pacing: FoundationPacing?,
                       fluency: FluencyHistory.Assessment?) -> Candidate {
        let skill = exercise.skills.first
        let history = skill.flatMap { learner.skills[$0.id] } ?? SkillHistory()
        let motor = history.estimate(.motor)
        let recognition = history.estimate(.recognition)
        let recall = history.estimate(.recall)
        let estimate = exercise.target.requiresRecall && recall.count > 0 ? recall : (motor.count > 0 ? motor : recognition)
        let settings = learner.parameters
        let comfortable = fluency?.responseLimit ?? settings.comfortableSeconds(for: exercise.target)
        let review = reviews.state(for: history, comfortableSeconds: comfortable)
        let due = review?.isDue(at: date, opportunity: learner.firstAttempts) ?? false
        let novel = history.firstTryCount == 0
        let isWeak = estimate.standing(settings) == .weak
        let weakness = isWeak ? max(0, 1 - (estimate.accuracy(settings) ?? 1)) : 0
        let diagnosis = skill.flatMap { diagnostics[$0.id] }
        let independentTiming = exercise.target.requiresRecall ? recall : motor
        let provisionalSlow = comfortable.map { (independentTiming.medianLatency ?? 0) > $0 } == true
            && independentTiming.count >= settings.minimumEvidence
        let slow = !isWeak && (fluency?.isHesitant ?? provisionalSlow)
        let distance = abs(Double(exercise.difficulty) - Double(difficulty))
        let diagnosticScore = diagnosis.map { min(1, 0.5 + $0.priority) } ?? (slow ? 0.35 : 0)
        let prerequisiteMotor = (skill?.prerequisites ?? []).compactMap { learner.skills[$0]?.estimate(.motor) }
        let weakPrerequisites = prerequisiteMotor.filter { $0.standing(settings) == .weak }.count
        let adjust = 1 / (1 + 0.22 * distance + 0.1 * Double(weakPrerequisites))
        let rawScore = parameters.weaknessWeight * weakness + parameters.reviewWeight * (due ? 1 : 0)
            + parameters.utilityWeight * min(1, max(0, exercise.utility)) + parameters.diagnosticWeight * diagnosticScore
            + parameters.noveltyWeight * (novel ? 1 : 0)
        let reason: RecommendationReason
        let explanation: String
        if let diagnosis {
            reason = .keyOmission
            explanation = "Try \(diagnosis.key.rawValue) in isolation. \(diagnosis.omissions) of the last \(diagnosis.opportunities) relevant raw strokes omitted it."
        } else if let correction = pacing?.correction(for: exercise, parameters: parameters) {
            reason = .foundationPractice
            explanation = correction
        } else if let fluency, fluency.isHesitant, !isWeak {
            reason = .fluency
            explanation = "Revisit \(exercise.cue). \(fluency.recent.count) correct unassisted responses took longer than your usual \(fluency.cohort.kind.label)."
        } else if due {
            reason = .dueReview
            explanation = "Time to review \(exercise.cue). The last attempt was \(reviewDescription(review?.trigger))."
        } else if isWeak {
            reason = .weakSkill
            let misses = estimate.recent.filter { !$0.correct }.count
            explanation = "Reinforce \(exercise.cue). \(misses) of \(estimate.recent.count) recent first attempts missed."
        } else if slow {
            reason = .fluency
            explanation = "Practice \(exercise.cue) again to build speed. Recent correct responses took longer than the initial practice target."
        } else if novel {
            reason = .newMaterial
            explanation = pacing?.prepared(exercise) == true
                ? "Try \(exercise.cue). You’ve already used the individual keys in its outline."
                : "Try \(exercise.cue) to build an initial practice history."
        } else {
            reason = .reinforcement
            explanation = estimate.count < settings.minimumEvidence
                ? "Try \(exercise.cue) again. There are only a few independent observations so far."
                : "Revisit \(exercise.cue) while rotating through other skills."
        }
        let familiarKey = exercise.foundationStage == .letters && !due && diagnosis == nil && !isWeak
            && history.latest.suffix(3).count == 3 && history.latest.suffix(3).allSatisfy(\.correct)
        return Candidate(exercise: exercise, score: rawScore * adjust * (familiarKey ? 0.15 : 1),
                         due: due, novel: novel, reason: reason,
                         explanation: explanation)
    }

    private func reviewDescription(_ trigger: ReviewTrigger?) -> String {
        switch trigger {
        case .error, .regression: return "a miss"
        case .assisted: return "assisted"
        case .hesitant: return "correct with a longer response"
        case .comfortable, .unmeasured: return "correct"
        case .delayedSuccess: return "correct after a delay"
        case nil: return "recorded earlier"
        }
    }
}
