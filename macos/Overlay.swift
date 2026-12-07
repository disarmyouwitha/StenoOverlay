import AppKit
import Carbon
import SwiftUI

enum PracticeMode: String, CaseIterable {
    case keys = "Keys"
    case drill = "Drill"
    case text = "Text"
}

enum StrokeSource: String, CaseIterable {
    case automatic = "Auto"
    case keyboard = "Keyboard"
    case plover = "Plover"
    case javelin = "Javelin tape"
    case stenoSquidTelemetry = "StenoSquid USB"
    case typedOutlines = "Typed outlines"
    case ploverHID = "Plover HID"

    var label: String {
        switch self {
        case .javelin: return "Javelin"
        case .stenoSquidTelemetry: return "StenoSquid"
        default: return rawValue
        }
    }
}

@MainActor
final class PracticeSession: ObservableObject {
    @Published var mode = PracticeMode.drill {
        didSet {
            guard !restoringCheckpoint, mode != oldValue else { return }
            if oldValue == .drill { pauseDrillTiming() }
            resetChord()
            resumeDrillTiming()
        }
    }
    @Published var source = StrokeSource.automatic {
        didSet {
            guard source != oldValue else { return }
            pauseDrillTiming()
            diagnosticDevice = nil
            lastWriterTrace = nil
            defaults.set(source.rawValue, forKey: "strokeInputSource")
            receivedTypedOutline = false
            resetChord()
            resumeDrillTiming()
        }
    }
    @Published var logOverride: URL? {
        didSet { defaults.set(logOverride, forKey: "ploverStrokeLog") }
    }
    @Published var alwaysShowOutlines = false {
        didSet {
            defaults.set(alwaysShowOutlines, forKey: "adaptiveAlwaysShowOutlines")
            if revealAutomaticOutline() { persist([evidence(.hintRevealed, prompt: run.current)]) }
        }
    }
    @Published var shortcutsEnabled = true {
        didSet { defaults.set(shortcutsEnabled, forKey: "practiceShortcutsEnabled") }
    }
    @Published private(set) var ploverSettings = PloverSettings.read()
    @Published private(set) var configuringPlover = false
    @Published private(set) var ploverError: String?
    @Published private(set) var writerStatus = WriterHIDFeed.Status()
    @Published private(set) var lastWriterTrace: WriterChordTrace?
    private lazy var writerFeed: WriterHIDFeed = {
        let feed = WriterHIDFeed()
        feed.onStroke = { [weak self] stroke, origin, device, trace in
            guard let self, self.capturing, self.mode != .text else { return }
            self.accept(stroke, origin: origin, device: device, trace: trace)
        }
        feed.onStatus = { [weak self] status in
            if self?.writerStatus != status { self?.writerStatus = status }
        }
        return feed
    }()
    @Published var drill = PracticeDrill.adaptive {
        didSet {
            if !restoringCheckpoint && drill != oldValue { restart(ending: oldValue) }
        }
    }
    @Published var wordLimit = 300 {
        didSet {
            defaults.set(wordLimit, forKey: "drillWordLimit")
            restart()
        }
    }
    @Published var roundSize = 20 {
        didSet {
            defaults.set(roundSize, forKey: "drillRoundSize")
            restart()
        }
    }
    @Published private(set) var progress = PracticeProgress()
    @Published private(set) var run = DrillRun(prompts: [])
    @Published private(set) var historyError: String?
    @Published private(set) var learner = LearnerModel()
    private var restoringCheckpoint = false
    private let historyID: String
    @Published private(set) var diagnosticDevice: String?
    @Published private(set) var isPracticePaused = false
    enum DictationStatus { case awaitingPlayback, playing, readyForAnswer }

    @Published private(set) var dictationStatus = DictationStatus.awaitingPlayback
    @Published private(set) var library = PracticeLibrary()
    @Published private(set) var libraryError: String?
    private let libraryURL: URL?
    private var librarySetID: String?
    private var personalDictionary = DictionaryResolver(dictionaries: [])
    private var adaptiveExercises = AdaptiveCatalog.exercises
    private let defaults: UserDefaults
    private let openHistory: () throws -> EventStore
    private let monotonicTime: () -> TimeInterval
    private let speech: PracticeSpeech
    private var deliveryStartedAt: TimeInterval?
    private var history: EventStore?
    private var hasStartedRun = false
    private var timingActive = false
    private var practiceEpisodeID: UUID?
    private var recovering = false
    private var clock = PracticeClock()
    private let trainer: AdaptiveTrainer
    private var pendingWrites: [(events: [PracticeEvent], checkpoint: Data?)] = []

    init(defaults: UserDefaults = .standard,
         openHistory: @escaping () throws -> EventStore = EventStore.openPracticeHistory,
         libraryURL: URL? = PracticeContent.defaultURL, speech: PracticeSpeech? = nil,
         paceFoundations: Bool = true,
         monotonicTime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.defaults = defaults
        historyID = PracticeCheckpoint.historyID(from: defaults)
        self.openHistory = openHistory
        self.libraryURL = libraryURL
        self.speech = speech ?? SystemPracticeSpeech()
        self.monotonicTime = monotonicTime
        var adaptiveParameters = AdaptiveParameters()
        adaptiveParameters.paceFoundations = paceFoundations
        trainer = AdaptiveTrainer(parameters: adaptiveParameters)
        source = StrokeSource(rawValue: defaults.string(forKey: "strokeInputSource") ?? "") ?? .automatic
        logOverride = defaults.url(forKey: "ploverStrokeLog")
        wordLimit = defaults.object(forKey: "drillWordLimit") as? Int ?? 300
        roundSize = defaults.object(forKey: "drillRoundSize") as? Int ?? 20
        alwaysShowOutlines = defaults.object(forKey: "adaptiveAlwaysShowOutlines") as? Bool ?? false
        shortcutsEnabled = defaults.object(forKey: "practiceShortcutsEnabled") as? Bool ?? true
        progress = PracticeProgress.load(defaults: defaults, studentID: historyID)
        do {
            applyLibrary(try PracticeContent.load(from: libraryURL))
        } catch {
            libraryError = error.localizedDescription
        }
        do {
            let store = try loadHistory()
            if let saved = try restoreCheckpoint(from: store, for: historyID) { restoreRun(saved) }
        } catch {
            historyError = "Practice history: " + error.localizedDescription
        }
        if !hasStartedRun { run = makeRun() }
    }
    @Published private(set) var roundVersion = 0
    @Published var text = ""
    @Published var capturing = false
    @Published private(set) var recent: [StenoStroke] = []
    @Published private(set) var chordKeys = Set<String>()
    private lazy var recorder = ChordRecorder(lapwing: ploverSettings.usesLapwing)
    private var settleTask: Task<Void, Never>?
    private var typedStream = TypedOutlineStream()
    private var typedKeysDown = Set<UInt16>()
    private var typedSettleTask: Task<Void, Never>?
    @Published private(set) var receivedTypedOutline = false
    private var lastRelease: TimeInterval = 0
    private static let releaseGap: TimeInterval = 0.03
    private static let typedEchoWindow: TimeInterval = 0.45
    private struct CompletedStroke {
        let stroke: Stroke
        let origin: InputOrigin
        let session: UUID
        let nextPrompt: Int
        let time: TimeInterval
    }
    private var lastCompletedStroke: CompletedStroke?

    var canPractice: Bool { capturing && !isPracticePaused }
    var isDictation: Bool { run.current?.definition?.delivery == .localDictation }
    var canSubmitPrompt: Bool { canPractice && (!isDictation || dictationStatus == .readyForAnswer) }
    var canEditText: Bool { canPractice && usesTypedWords && (!isDictation || dictationStatus != .awaitingPlayback) }
    var usesTypedWords: Bool {
        guard mode == .drill else { return false }
        if let validation = run.current?.definition?.target.mode {
            return validation == .translatedText || validation == .freeWriting
        }
        return drill.usesTranslatedInput
    }

    var needsExplicitTextSubmit: Bool { usesTypedWords && run.current?.definition != nil }
    var pendingOutlineLabel: String? {
        guard let strokes = run.pendingStrokes, !strokes.isEmpty else { return nil }
        return strokes.map(\.notation).joined(separator: "/")
    }
    var usesTypedOutlines: Bool { mode != .text && !usesTypedWords && source == .typedOutlines }

    var usesPloverLog: Bool {
        if usesTypedOutlines { return false }
        if source == .plover { return true }
        guard source == .automatic,
              ploverSettings.usesWriter || ploverSettings.usesStrokeLog || logOverride != nil else { return false }
        // Prefer the live writer feed when the same writing can also reach the log.
        if writerStatus.javelinWriters + writerStatus.telemetryWriters > 0 { return false }
        return !(writerStatus.hidWriters > 0 && ploverSettings.machine.caseInsensitiveCompare("Plover HID") == .orderedSame)
    }

    var usesKeyboardInput: Bool {
        if usesTypedWords || usesTypedOutlines { return false }
        if source == .keyboard { return true }
        return source == .automatic && !usesPloverLog
            && writerStatus.directWriters == 0
            && writerStatus.waitingJavelin == 0 && writerStatus.unavailableJavelin == 0
    }

    var writerOptions: WriterHIDFeed.Options? {
        guard mode != .text, capturing, mode != .drill || !isPracticePaused else { return nil }
        let hid = source == .automatic || source == .ploverHID
        let javelin = source == .automatic || source == .javelin
        let telemetry = source == .stenoSquidTelemetry
        guard hid || javelin || telemetry else { return nil }
        return WriterHIDFeed.Options(ploverHID: hid, javelin: javelin, telemetry: telemetry, lapwing: ploverSettings.usesLapwing)
    }

    var logURL: URL { logOverride ?? ploverSettings.logURL }
    var hasPloverLog: Bool { ploverSettings.usesStrokeLog || logOverride != nil }
    var showsPloverSetup: Bool {
        usesPloverLog && !hasPloverLog
            && (source == .plover || writerStatus.directWriters == 0)
    }

    func startWriters(_ options: WriterHIDFeed.Options?) {
        writerFeed.start(options)
    }

    func stopWriters() {
        writerFeed.stop()
    }

    func reloadPloverSettings() {
        let settings = PloverSettings.read()
        guard settings != ploverSettings else { return }
        let layoutChanged = settings.usesLapwing != ploverSettings.usesLapwing
        ploverSettings = settings
        if layoutChanged { resetChord() }
    }

    func connectPlover() async {
        guard !configuringPlover else { return }
        reloadPloverSettings()
        guard !ploverSettings.usesStrokeLog else { return }
        ploverError = nil
        guard let application = NSRunningApplication.runningApplications(withBundleIdentifier: PloverSettings.bundleIdentifier).first,
              let executable = application.executableURL else {
            ploverError = "Open Plover and try again."
            return
        }
        configuringPlover = true
        defer { configuringPlover = false }
        do {
            try await PloverSettings.enableStrokeLogging(using: executable)
            for _ in 0..<20 {
                reloadPloverSettings()
                if ploverSettings.usesStrokeLog { return }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            // The setup control stays available if Plover rejects the command.
        }
        ploverError = "Enable Log strokes in Plover’s Logging settings."
    }

    var displayedKeys: Set<String> { chordKeys.isEmpty ? recent.first?.keys ?? [] : chordKeys }
    var canClear: Bool { mode == .text ? !text.isEmpty : !recent.isEmpty }

    func clear() {
        if mode == .text {
            text = ""
        } else {
            recent.removeAll()
            resetChord()
        }
    }

    private var uptime: TimeInterval { monotonicTime() }

    func restart() { restart(ending: drill) }

    private func restart(ending previousDrill: PracticeDrill, startingWith recommendation: AdaptiveRecommendation? = nil) {
        stopDictation()
        if hasStartedRun {
            let events = [evidence(.sessionAbandoned, exercise: previousDrill)]
            hasStartedRun = false
            persist(events)
        }
        run = makeRun(startingWith: recommendation)
        roundVersion += 1
        timingActive = false
        recovering = false
        resetChord()
        resumeDrillTiming()
    }

    func importDictionary(from url: URL) throws {
        let data = try PracticeContent.readImport(at: url, limit: 32 * 1_024 * 1_024)
        let dictionary = try PloverDictionary(name: url.deletingPathExtension().lastPathComponent, json: data)
        try editLibrary { $0.add(dictionary) }
    }

    func importExercises(from url: URL) throws {
        let data = try PracticeContent.readImport(at: url, limit: 2 * 1_024 * 1_024)
        let format = ExerciseFileFormat(rawValue: url.pathExtension.lowercased()) ?? .text
        let set = try ImportedExerciseSet(name: url.deletingPathExtension().lastPathComponent, data: data, format: format)
        try editLibrary { $0.add(set) }
    }

    func moveDictionary(_ id: String, by delta: Int) throws {
        try editLibrary { $0.moveDictionary(id, by: delta) }
    }

    func startLibraryPractice(setID: String? = nil) {
        librarySetID = setID
        if drill == .library { restart() } else { drill = .library }
        mode = .drill
        if isPracticePaused { togglePracticePause() }
    }

    var dictionaryContentDescription: String {
        "\(personalDictionary.conflictingOutlines) conflicting outlines · \(personalDictionary.contextDependentOutlines) formatting entries excluded"
    }

    private func editLibrary(_ edit: (inout PracticeLibrary) -> Void) throws {
        var changed = library
        edit(&changed)
        try PracticeContent.save(changed, to: libraryURL)
        applyLibrary(changed)
        libraryError = nil
    }

    private func applyLibrary(_ changed: PracticeLibrary) {
        personalDictionary = DictionaryResolver(dictionaries: changed.dictionaries)
        adaptiveExercises = personalDictionary.overlayVocabulary(AdaptiveCatalog.exercises, extraLimit: 200, maximumStrokes: 3)
        library = changed
    }

    private func makeRun(startingWith recommendation: AdaptiveRecommendation? = nil) -> DrillRun {
        if drill == .library {
            let definitions = library.imports.first(where: { $0.id == librarySetID })?.exercises
                ?? personalDictionary.exercises(limit: 400, maximumStrokes: 12)
            return DrillRun(prompts: definitions.map(DrillPrompt.init(exercise:)))
        }
        var newRun = DrillRun(prompts: drill.prompts(wordLimit: wordLimit, roundSize: roundSize, progress: progress))
        if drill == .adaptive {
            let selection = initialAdaptiveSelection(startingWith: recommendation)
            newRun.replaceAdaptivePrompt(selection.recommendation.map(DrillPrompt.init(recommendation:)), state: selection.state)
        }
        return newRun
    }

    private func initialAdaptiveSelection(startingWith requested: AdaptiveRecommendation? = nil)
        -> (recommendation: AdaptiveRecommendation?, state: AdaptiveState) {
        let exercises = adaptiveExercises
        let difficulty = trainer.startingDifficulty(from: exercises, learner: learner)
        var state = AdaptiveState(seed: UInt64(learner.firstAttempts) &+ 0xd1b54a32d192ed03, initialDifficulty: difficulty)
        if let requested {
            state.selected(requested.exercise.id, cooldown: trainer.parameters.cooldown)
            return (requested, state)
        }
        let recommendation = trainer.recommend(from: exercises, learner: learner, at: Date(), state: &state, device: diagnosticDevice)
        return (recommendation, state)
    }

    var recommendedPractice: AdaptiveRecommendation? {
        if drill == .adaptive, let current = run.current?.recommendation { return current }
        return initialAdaptiveSelection().recommendation
    }

    var bottlenecks: [PracticeBottleneck] { learner.bottlenecks(from: adaptiveExercises, device: diagnosticDevice) }

    func openRecommendedPractice(_ recommendation: AdaptiveRecommendation? = nil) {
        if let recommendation {
            let previous = drill
            if drill != .adaptive {
                restoringCheckpoint = true
                drill = .adaptive
                restoringCheckpoint = false
            }
            restart(ending: previous, startingWith: recommendation)
        } else if drill != .adaptive {
            drill = .adaptive
        }
        mode = .drill
        if isPracticePaused { togglePracticePause() }
    }

    func togglePracticePause() {
        guard mode == .drill, run.current != nil else { return }
        isPracticePaused.toggle()
        if isPracticePaused {
            if timingActive {
                pauseDrillTiming()
            } else if hasStartedRun {
                persist([evidence(.sessionPaused, prompt: run.current)])
            }
            resetChord()
            stopWriters()
        } else {
            resumeDrillTiming()
        }
    }

    var hasOptionalHint: Bool {
        guard let exercise = run.current?.definition, exercise.hints != .none else { return false }
        return exercise.target.requiresRecall && !exercise.target.outlines.isEmpty
    }

    var hasVisibleFullOutline: Bool {
        run.assistance == .full && (run.automaticFullOutline != true || alwaysShowOutlines)
    }

    var visibleInstruction: String? {
        hasVisibleFullOutline ? run.current?.definition?.instruction : nil
    }

    private func revealAutomaticOutline() -> Bool {
        guard drill == .adaptive, alwaysShowOutlines, canPractice, timingActive, hasOptionalHint,
              run.assistance != .full else { return false }
        run.reveal(.full, automaticFullOutline: true)
        return true
    }

    var visibleHint: String? {
        guard let prompt = run.current else { return nil }
        if let hint = prompt.hint { return hint }
        guard let outline = prompt.definition?.target.outlines.first else { return nil }
        switch run.assistance {
        case .none: return nil
        case .partial:
            if let focus = prompt.definition?.transfer?.contrast.key {
                return "Include \(focus.rawValue)"
            }
            if outline.strokes.count > 1 { return outline.strokes.first!.notation() + "/…" }
            guard let key = outline.strokes.first?.keys.first else { return nil }
            return Stroke(keys: [key]).notation() + "…"
        case .full: return hasVisibleFullOutline ? outline.notation : nil
        }
    }

    func revealPracticeHint() {
        guard canPractice, timingActive, hasOptionalHint, !hasVisibleFullOutline else { return }
        run.reveal(.full)
        var reveal = evidence(.hintRevealed, prompt: run.current)
        reveal.activeDuration = clock.interact(at: uptime)
        persist([reveal])
    }

    func skipPracticePrompt() {
        guard canPractice, timingActive, let prompt = run.current else { return }
        stopDictation()
        var skipped = evidence(.promptSkipped, prompt: prompt)
        skipped.activeDuration = clock.interact(at: uptime)
        run.skip()
        chooseAdaptivePrompt(after: nil)
        persist([skipped] + followingPromptEvents())
        resetChord()
    }

    func playDictation() {
        guard canPractice, timingActive, dictationStatus != .playing, isDictation,
              let prompt = run.current, let text = prompt.definition?.target.text else { return }
        let playCount = run.deliveries ?? 0
        if playCount > 0 {
            run.reveal(.partial)
            persist([evidence(.hintRevealed, prompt: prompt)])
        }
        run.deliveries = playCount + 1
        deliveryStartedAt = uptime
        clock.present(at: uptime, active: false)
        dictationStatus = .playing
        persist([evidence(.deliveryStarted, prompt: prompt)])
        let sessionID = run.id
        let promptIndex = run.promptIndex
        speech.play(text) { [weak self] played in
            guard let self, self.run.id == sessionID, self.run.promptIndex == promptIndex else { return }
            self.finishDictation(played: played)
        }
    }

    private func finishDictation(played: Bool) {
        guard let start = deliveryStartedAt else { return }
        deliveryStartedAt = nil
        let now = uptime
        let ready = played && canPractice
        dictationStatus = ready ? .readyForAnswer : .awaitingPlayback
        clock.present(at: now, active: ready)
        var event = evidence(ready ? .deliveryFinished : .deliveryCancelled, prompt: run.current)
        event.deliveryDuration = max(0, now - start)
        persist([event])
    }

    private func stopDictation() {
        if deliveryStartedAt != nil { finishDictation(played: false) }
        speech.stop()
        dictationStatus = .awaitingPlayback
    }

    func accept(_ stroke: StenoStroke, origin: InputOrigin, device: String? = nil, trace: WriterChordTrace? = nil) {
        if let trace { lastWriterTrace = trace }
        if handleDrillShortcut(stroke.outline) { return }
        let keys = stroke.keys.compactMap(StenoPhysicalKey.init(rawValue:))
        let canonical = Stroke(keys: keys)
        let outline = Outline(strokes: [canonical])
        let target = run.current?.evidenceTarget(translated: false)
        if mode == .drill, !usesTypedWords, let target, isTypedEcho(canonical, origin: origin, target: target) { return }
        let quality: TimingQuality = origin == .keyboardChord || origin == .ploverHID ? .completedStroke : .unavailable
        let input = InputProvenance(origin: origin, timing: quality, deviceProfile: device)
        if (canSubmitPrompt || canEditText), input.exposesRawStroke, diagnosticDevice != device { diagnosticDevice = device }
        if usesTypedWords {
            if canEditText, timingActive, run.current != nil {
                persist([strokeEvidence(stroke.outline, outline: outline, input: input, trace: trace)])
            }
            return
        }
        recent.insert(stroke, at: 0)
        if recent.count > 8 { recent.removeLast() }
        if mode == .drill {
            let completed = run.completed
            let sessionID = run.id
            if let target, let outline, target.outlines.contains(where: { $0.strokes.count > 1 }) {
                acceptOutlinePart(stroke.outline, stroke: outline.strokes[0], input: input, target: target, trace: trace)
            } else {
                submitPracticeAnswer(stroke.outline, outline: outline, input: input, writerTrace: trace)
            }
            if outline != nil, run.id == sessionID, run.completed > completed {
                lastCompletedStroke = CompletedStroke(stroke: canonical, origin: origin, session: sessionID,
                                                      nextPrompt: run.promptIndex, time: uptime)
            }
        }
    }

    private func isTypedEcho(_ stroke: Stroke, origin: InputOrigin, target: PracticeTarget) -> Bool {
        guard let previous = lastCompletedStroke, previous.session == run.id, previous.nextPrompt == run.promptIndex,
              previous.stroke == stroke, origin == .typedOutline || previous.origin == .typedOutline,
              (0...Self.typedEchoWindow).contains(uptime - previous.time) else { return false }
        let partial = run.pendingStrokes?.map(\.stroke) ?? []
        let expected = target.mode == .alternativeOutlines ? target.outlines : Array(target.outlines.prefix(1))
        return !expected.contains { $0.strokes.starts(with: partial + [stroke]) }
    }

    private func acceptOutlinePart(_ notation: String, stroke: Stroke, input: InputProvenance, target: PracticeTarget, trace: WriterChordTrace?) {
        guard canSubmitPrompt, timingActive else { return }
        var parts = run.pendingStrokes ?? []
        if let previous = parts.last, previous.input.origin != input.origin || previous.input.deviceProfile != input.deviceProfile {
            parts.removeAll()
            clock.pause()
            clock.resume(at: uptime, recovering: true)
        }
        let now = uptime
        let duration = clock.interact(at: now)
        let elapsed = input.timing == .completedStroke ? clock.elapsed(at: now) : nil
        var observation = strokeEvidence(notation, outline: Outline(strokes: [stroke]), input: input, trace: trace)
        observation.activeDuration = duration
        observation.elapsed = elapsed
        if input.timing == .completedStroke, elapsed == nil {
            observation.input = InputProvenance(origin: input.origin, timing: .interrupted, deviceProfile: input.deviceProfile)
        }
        if let elapsed, let previous = parts.last?.sincePrompt, elapsed >= previous {
            observation.interstroke = [elapsed - previous]
        } else if parts.isEmpty {
            observation.firstStroke = elapsed
        }
        parts.append(DrillRun.CapturedStroke(stroke: stroke, notation: notation, input: input, sincePrompt: elapsed, activeDuration: duration))
        run.pendingStrokes = parts
        let strokes = parts.map(\.stroke)
        let valid = target.mode == .alternativeOutlines ? target.outlines : Array(target.outlines.prefix(1))
        let canContinue = valid.contains { $0.strokes.count > strokes.count && $0.strokes.starts(with: strokes) }
        let maximum = valid.map { $0.strokes.count }.max() ?? 1
        if !canContinue && (valid.contains { $0.strokes == strokes } || strokes.count >= maximum) {
            submitPendingOutline(recordedStroke: observation)
        } else {
            persist([observation])
        }
    }

    func submitPendingOutline() { submitPendingOutline(recordedStroke: nil) }

    func removePendingStroke() {
        guard canSubmitPrompt, var parts = run.pendingStrokes, let removed = parts.popLast() else { return }
        run.pendingStrokes = parts.isEmpty ? nil : parts
        var correction = evidence(.strokeRemoved, prompt: run.current)
        correction.outline = Outline(strokes: [removed.stroke])
        correction.submittedNotation = removed.notation
        correction.input = removed.input
        correction.activeDuration = clock.interact(at: uptime)
        persist([correction])
    }

    private struct OutlineTiming {
        let first: TimeInterval
        let last: TimeInterval
        let intervals: [TimeInterval]
        let measuredSeconds: TimeInterval
    }

    private func submitPendingOutline(recordedStroke: PracticeEvent?) {
        guard canSubmitPrompt, timingActive, let parts = run.pendingStrokes,
              let input = parts.last?.input, let outline = Outline(strokes: parts.map(\.stroke)) else { return }
        let draft = parts.map(\.notation).joined(separator: "/")
        run.pendingStrokes = nil
        let times = parts.compactMap(\.sincePrompt)
        let timing: OutlineTiming?
        if times.count == parts.count, clock.elapsed(at: uptime) != nil, let first = times.first, let last = times.last {
            timing = OutlineTiming(first: first, last: last, intervals: zip(times.dropFirst(), times).map { $0 - $1 },
                                   measuredSeconds: parts.compactMap(\.activeDuration).reduce(0, +))
        } else {
            timing = nil
        }
        submitPracticeAnswer(draft, outline: outline, input: input, recordedStroke: recordedStroke,
                             strokesAlreadyRecorded: true, outlineTiming: timing)
    }

    private func handleDrillShortcut(_ outline: String) -> Bool {
        guard canPractice, shortcutsEnabled, mode == .drill, let shortcut = DrillShortcut(rawValue: outline) else { return false }
        switch shortcut {
        case .restart: restart()
        case .previous: drill = drill.adjacent(by: -1)
        case .next: drill = drill.adjacent(by: 1)
        }
        return true
    }

    func resumeDrillTiming() {
        guard canPractice, mode == .drill, run.current != nil, !timingActive else { return }
        timingActive = true
        practiceEpisodeID = UUID()
        if hasStartedRun {
            if let prompt = run.current, let exercise = prompt.recommendation?.exercise,
               !trainer.isWithinFoundationPacing(exercise, from: adaptiveExercises, learner: learner) {
                let skipped = evidence(.promptSkipped, prompt: prompt)
                run.skip()
                chooseAdaptivePrompt(after: nil)
                persist([skipped] + followingPromptEvents())
                recovering = false
                return
            }
            if !isDictation { clock.resume(at: uptime, recovering: recovering) }
            recovering = false
            let exposed = revealAutomaticOutline()
            let resumed = evidence(.sessionResumed, prompt: run.current)
            persist(exposed ? [resumed, evidence(.hintRevealed, prompt: run.current)] : [resumed])
        } else {
            hasStartedRun = true
            clock.present(at: uptime, active: !isDictation)
            persist([evidence(.sessionStarted)] + presentationEvents())
        }
    }

    func pauseDrillTiming() {
        guard timingActive else { return }
        timingActive = false
        stopDictation()
        clock.pause()
        if hasStartedRun {
            persist([evidence(.sessionPaused, prompt: run.current)])
        }
    }

    private func presentationEvents() -> [PracticeEvent] {
        guard let prompt = run.current else { return [] }
        let exposed = revealAutomaticOutline()
        let presented = evidence(.promptPresented, prompt: prompt)
        if exposed || prompt.hint != nil { return [presented, evidence(.hintRevealed, prompt: prompt)] }
        return [presented]
    }

    private func evidence(_ kind: PracticeEventKind, prompt: DrillPrompt? = nil, index: Int? = nil,
                          exercise: PracticeDrill? = nil) -> PracticeEvent {
        let definition = prompt?.definition
        var event = PracticeEvent(studentID: historyID, sessionID: run.id, kind: kind,
                                  exerciseID: definition?.id ?? (exercise ?? drill).evidenceID)
        event.exerciseVersion = definition?.version ?? 1
        event.contrast = definition?.contrast
        event.transfer = definition?.transfer
        event.theoryApplication = definition?.theoryApplication
        event.connectedPracticeSourceID = definition?.connectedPracticeSourceID
        if kind == .promptPresented || kind == .hintRevealed, run.assistance == .full {
            event.shownInstruction = definition?.instruction
        }
        event.practiceEpisodeID = practiceEpisodeID
        if kind == .promptPresented, let recommendation = prompt?.recommendation {
            event.recommendationReason = recommendation.reason
            event.recommendationExplanation = recommendation.explanation
            event.adaptiveParametersVersion = trainer.parameters.version
        }
        event.theory = definition?.theoryID ?? ploverSettings.system
        event.inputSystem = ploverSettings.system
        event.dictionaryRevision = definition?.dictionaryRevision
        if let prompt {
            event.promptID = String(index ?? run.promptIndex)
            event.cue = prompt.cue
            event.target = prompt.evidenceTarget(translated: drill.usesTranslatedInput)
            event.skillIDs = prompt.evidenceSkills
            event.assistance = run.assistance
        }
        return event
    }

    private func strokeEvidence(_ answer: String, outline: Outline?, input: InputProvenance,
                                trace: WriterChordTrace? = nil) -> PracticeEvent {
        var stroke = evidence(.strokeReceived, prompt: run.current)
        stroke.submittedNotation = answer
        stroke.outline = outline
        stroke.input = input
        if trace != nil { stroke.inputSystem = "StenoSquid onboard Javelin" }
        stroke.writerChordTrace = trace
        stroke.attemptNumber = run.nextAttemptNumber
        return stroke
    }

    private func loadHistory() throws -> EventStore {
        let store = try openHistory()
        var rebuilt = LearnerModel()
        try store.replay { rebuilt.observe($0) }
        learner = rebuilt
        history = store
        return store
    }

    private func restoreCheckpoint(from store: EventStore, for id: String) throws -> PracticeCheckpoint? {
        guard let data = try store.checkpoint(student: id) else { return nil }
        return try JSONDecoder().decode(PracticeCheckpoint.self, from: data)
    }

    private func restoreRun(_ saved: PracticeCheckpoint?) {
        restoringCheckpoint = true
        defer { restoringCheckpoint = false }
        drill = saved?.drill ?? .adaptive
        mode = .drill
        hasStartedRun = saved != nil
        practiceEpisodeID = nil
        recovering = saved != nil
        isPracticePaused = saved?.manuallyPaused ?? false
        librarySetID = saved?.librarySetID
        run = saved?.run ?? makeRun()
    }

    func exportPractice(to url: URL) throws {
        try flushPracticeHistory().export(to: url)
    }

    func backUpPractice(to url: URL) throws {
        try flushPracticeHistory().backup(to: url, replaceExisting: true)
    }

    private func flushPracticeHistory() throws -> EventStore {
        let store = try history ?? loadHistory()
        while let write = pendingWrites.first {
            try store.append(write.events, checkpoint: write.checkpoint)
            pendingWrites.removeFirst()
            let observations = write.events.filter(\.affectsLearner)
            if !observations.isEmpty {
                var updated = learner
                for observation in observations { updated.observe(observation) }
                learner = updated
            }
        }
        historyError = nil
        return store
    }

    private func persist(_ events: [PracticeEvent]) {
        do {
            let checkpoint = hasStartedRun ? try JSONEncoder().encode(PracticeCheckpoint(drill: drill, run: run, manuallyPaused: isPracticePaused, librarySetID: librarySetID)) : nil
            pendingWrites.append((events, checkpoint))
            _ = try flushPracticeHistory()
        } catch {
            historyError = "Practice history: " + error.localizedDescription
        }
    }

    @discardableResult private func submitPracticeAnswer(
        _ answer: String, outline: Outline? = nil, input: InputProvenance, submittedText: String? = nil,
        recordedStroke: PracticeEvent? = nil, strokesAlreadyRecorded: Bool = false, outlineTiming: OutlineTiming? = nil,
        writerTrace: WriterChordTrace? = nil
    ) -> Bool {
        guard canSubmitPrompt, mode == .drill, timingActive, let prompt = run.current else { return false }
        let target = prompt.evidenceTarget(translated: usesTypedWords)
        let correct = target.mode == .exactOutline && target.outlines.isEmpty
            ? answer == prompt.outline : target.accepts(outline: outline, text: usesTypedWords ? answer : nil)
        let now = uptime
        let duration = clock.interact(at: now)
        let elapsed = strokesAlreadyRecorded ? outlineTiming?.last : (input.timing == .unavailable ? nil : clock.elapsed(at: now))
        let index = run.promptIndex
        var events: [PracticeEvent] = []
        if let recordedStroke {
            events.append(recordedStroke)
        } else if outline != nil && !strokesAlreadyRecorded {
            events.append(strokeEvidence(answer, outline: outline, input: input, trace: writerTrace))
        }
        var submitted = evidence(.answerSubmitted, prompt: prompt)
        var provenance = input
        if elapsed == nil && provenance.timing != .unavailable {
            provenance = InputProvenance(origin: input.origin, timing: .interrupted, deviceProfile: input.deviceProfile)
        }
        guard let attempt = run.submit(answer, correct: correct) else { return false }
        submitted.attemptNumber = attempt.number
        submitted.correct = correct
        submitted.elapsed = elapsed
        submitted.activeDuration = duration
        submitted.input = provenance
        if writerTrace != nil || recordedStroke?.writerChordTrace != nil {
            submitted.inputSystem = "StenoSquid onboard Javelin"
        }
        submitted.outline = outline
        submitted.writerChordTrace = writerTrace
        submitted.submittedNotation = outline == nil ? nil : answer
        submitted.text = submittedText
        if provenance.timing == .completedStroke, attempt.firstTry { submitted.firstStroke = outlineTiming?.first ?? elapsed }
        if let outlineTiming {
            submitted.interstroke = outlineTiming.intervals
            submitted.directlyMeasuredStrokeSeconds = outlineTiming.measuredSeconds
        }
        events.append(submitted)

        if attempt.firstTry, prompt.definition?.contrast == nil, prompt.definition?.transfer == nil, var state = run.adaptiveState {
            let comfortable = learner.parameters.comfortableSeconds(for: target)
            state.observe(correct: correct, assistance: submitted.assistance ?? .none, elapsed: elapsed,
                          comfortableSeconds: comfortable, parameters: trainer.parameters)
            run.adaptiveState = state
        }
        if attempt.correct {
            var completed = evidence(.promptCompleted, prompt: prompt, index: index)
            completed.assistance = submitted.assistance
            chooseAdaptivePrompt(after: submitted)
            events.append(completed)
            events += followingPromptEvents()
        } else if shouldStepBack(after: submitted, from: prompt, misses: attempt.number) {
            events.append(evidence(.promptSkipped, prompt: prompt))
            run.skip()
            chooseAdaptivePrompt(after: submitted)
            events += followingPromptEvents()
        } else if let exercise = prompt.definition, hasOptionalHint, let outline = exercise.target.outlines.first {
            if run.assistance == .none,
               trainer.shouldRevealPartialHint(for: exercise, learner: learner, afterMisses: attempt.number) {
                let partialIsFull = outline.strokes.count == 1 && outline.strokes[0].keys.count == 1
                run.reveal(partialIsFull ? .full : .partial)
                events.append(evidence(.hintRevealed, prompt: prompt))
            } else if run.assistance == .partial {
                run.reveal(.full)
                events.append(evidence(.hintRevealed, prompt: prompt))
            }
        }
        persist(events)
        if let word = attempt.prompt.word, drill != .library, !target.isConnectedText {
            progress.record(word: word, correct: correct, onFirstTry: attempt.firstTry, elapsed: elapsed)
        }
        if correct && run.current == nil && drill != .adaptive {
            progress.finish(PracticeRound(date: Date(), template: drill.rawValue, completed: run.completed,
                                          firstTry: run.firstTry, attempts: run.attempts))
        }
        if attempt.prompt.word != nil || run.current == nil { progress.save(defaults: defaults, studentID: historyID) }
        return correct
    }

    private func shouldStepBack(after attempt: PracticeEvent, from prompt: DrillPrompt, misses: Int) -> Bool {
        guard let exercise = prompt.recommendation?.exercise, misses >= 2 else { return false }
        return !trainer.isWithinFoundationPacing(exercise, from: adaptiveExercises, learner: projectedLearner(after: attempt))
    }

    private func projectedLearner(after latest: PracticeEvent?) -> LearnerModel {
        var projected = learner
        for write in pendingWrites {
            for event in write.events where event.affectsLearner { projected.observe(event) }
        }
        if let latest { projected.observe(latest) }
        return projected
    }

    private func chooseAdaptivePrompt(after latest: PracticeEvent?) {
        guard var state = run.adaptiveState else { return }
        let projected = projectedLearner(after: latest)
        let next = trainer.recommend(from: adaptiveExercises, learner: projected, at: latest?.date ?? Date(), state: &state, device: diagnosticDevice, episode: practiceEpisodeID)
        run.replaceAdaptivePrompt(next.map(DrillPrompt.init(recommendation:)), state: state)
    }

    private func followingPromptEvents() -> [PracticeEvent] {
        dictationStatus = .awaitingPlayback
        if run.current != nil {
            clock.present(at: uptime, active: canPractice && !isDictation)
            return presentationEvents()
        }
        hasStartedRun = false
        timingActive = false
        return [evidence(.sessionCompleted)]
    }

    @discardableResult func submitTypedInput(_ text: String) -> Bool {
        guard usesTypedWords, canSubmitPrompt, let token = text.split(whereSeparator: \.isWhitespace).last else { return false }
        if handleDrillShortcut(token.uppercased()) { return true }
        let answer = needsExplicitTextSubmit ? text : token.lowercased().trimmingCharacters(in: .punctuationCharacters)
        return !answer.isEmpty && submitPracticeAnswer(answer, input: .init(origin: .translatedText, timing: .submissionOnly),
                                                       submittedText: text)
    }

    private func handleTypedOutlineEvent(_ event: NSEvent) -> Bool {
        guard source == .automatic || source == .javelin || source == .typedOutlines else { return false }
        guard source == .typedOutlines || writerStatus.directWriters == 0 else { return false }
        if event.type == .keyUp { return typedKeysDown.remove(event.keyCode) != nil }
        if typedKeysDown.contains(event.keyCode) { return true }
        guard event.keyCode != UInt16(kVK_Tab), event.keyCode != UInt16(kVK_Escape) else { return false }

        // Where Plover supplies a raw stroke, its synthetic text is a second representation of it.
        if usesPloverLog, hasPloverLog,
           let eventPID = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID),
           eventPID > 0, eventPID <= Int64(Int32.max),
           NSRunningApplication(processIdentifier: Int32(eventPID))?.bundleIdentifier == PloverSettings.bundleIdentifier {
            return true
        }

        let characters = event.characters ?? ""
        let editing = event.keyCode == UInt16(kVK_Delete)
        guard typedStream.hasPendingInput || (!editing && !characters.isEmpty && (
            usesTypedOutlines || source == .javelin || !usesKeyboardInput
            || TypedOutlineStream.startsOutline(characters)
        )) else { return false }
        guard editing || characters.contains(where: { character in
            character.isWhitespace || (32...126).contains(character.asciiValue ?? 0)
        }) else { return false }

        typedKeysDown.insert(event.keyCode)
        if event.isARepeat && !editing { return true }
        if editing {
            typedStream.deleteLastCharacter()
        } else {
            let strokes = typedStream.append(characters, allowLowercase: usesTypedOutlines)
            for stroke in strokes { acceptTypedOutline(stroke) }
        }

        typedSettleTask?.cancel()
        if typedStream.hasPendingInput {
            typedSettleTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(240))
                guard !Task.isCancelled else { return }
                self?.finishTypedOutline()
            }
        }
        return true
    }

    private func acceptTypedOutline(_ stroke: StenoStroke) {
        receivedTypedOutline = true
        accept(stroke, origin: .typedOutline)
    }

    private func finishTypedOutline() {
        for stroke in typedStream.finish(allowLowercase: usesTypedOutlines) {
            acceptTypedOutline(stroke)
        }
    }

    func resetChord() {
        settleTask?.cancel()
        settleTask = nil
        typedSettleTask?.cancel()
        typedSettleTask = nil
        typedStream = TypedOutlineStream()
        lastCompletedStroke = nil
        typedKeysDown.removeAll()
        recorder = ChordRecorder(lapwing: ploverSettings.usesLapwing)
        chordKeys.removeAll()
    }

    func suspendCapture() {
        pauseDrillTiming()
        capturing = false
        resetChord()
        stopWriters()
    }

    private func finishChord() {
        if let stroke = recorder.finish() {
            accept(stroke, origin: .keyboardChord, device: "Mac keyboard")
            chordKeys.removeAll()
        }
    }

    func handleChordEvent(_ event: NSEvent) -> Bool {
        guard mode != .text, !usesTypedWords, mode != .drill || !isPracticePaused,
              event.type == .keyDown || event.type == .keyUp else { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            resetChord()
            return false
        }
        if handleTypedOutlineEvent(event) { return true }
        if !usesKeyboardInput {
            // The writer feed supplies outlines. Keep any translated keys out of these views.
            return event.keyCode != UInt16(kVK_Tab) && event.keyCode != UInt16(kVK_Escape)
        }
        guard StenoKey.outlinesByCode[event.keyCode] != nil else { return false }

        switch event.type {
        case .keyDown where !event.isARepeat:
            settleTask?.cancel()
            // Some keyboard reports briefly reach all-up while delivering a single chord.
            if recorder.isComplete && (event.timestamp - lastRelease >= Self.releaseGap || recorder.contains(event.keyCode)) {
                finishChord()
            }
            recorder.press(event.keyCode)
            chordKeys = recorder.keys
        case .keyUp:
            if recorder.release(event.keyCode) {
                lastRelease = event.timestamp
                settleTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Self.releaseGap))
                    guard !Task.isCancelled else { return }
                    self?.finishChord()
                }
            }
        default:
            break
        }
        return true
    }
}

final class PracticePanel: NSPanel {
    static let initialSize = NSSize(width: 394, height: 345)
    static let minimumSize = NSSize(width: 348, height: 304)
    let session: PracticeSession

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(session: PracticeSession) {
        self.session = session
        super.init(contentRect: NSRect(origin: .zero, size: Self.initialSize),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered, defer: false)
        title = "Steno Overlay"
        contentMinSize = Self.minimumSize
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        appearance = NSAppearance(named: .darkAqua)
    }

    override func sendEvent(_ event: NSEvent) {
        if isKeyWindow && session.handleChordEvent(event) { return }
        super.sendEvent(event)
    }
}

struct PracticeView: View {
    @ObservedObject var session: PracticeSession
    let hide: () -> Void
    @AppStorage("panelOpacity") private var opacity = 0.94
    @FocusState private var writing: Bool
    @FocusState private var enteringAnswer: Bool
    @State private var draft = ""
    @State private var evaluatedDraft = ""
    @State private var receivedPloverStroke = false
    private let mint = Color(red: 0.61, green: 0.92, blue: 0.76)

    private var activeLogURL: URL? {
        session.mode != .text && session.usesPloverLog && session.hasPloverLog && session.capturing
            && (session.mode != .drill || !session.isPracticePaused) ? session.logURL : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbar.opacity(opacity)
            modeContent
            controlStrip.opacity(opacity)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(red: 0.08, green: 0.12, blue: 0.11).opacity(opacity))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white.opacity(0.20 * opacity))
                .allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: session.mode) { _, mode in
            writing = mode == .text
            resetAnswer()
        }
        .onChange(of: session.roundVersion) { _, _ in resetAnswer() }
        .onChange(of: session.canEditText) { _, _ in resetAnswer() }
        .onChange(of: session.run.promptIndex) { _, _ in resetAnswer() }
        .onChange(of: session.source) { _, _ in resetAnswer() }
        .task(id: draft) {
            guard !session.needsExplicitTextSubmit else { return }
            let snapshot = draft
            try? await Task.sleep(for: .milliseconds(275))
            if !Task.isCancelled, draft == snapshot { submitDraft() }
        }
        .task(id: activeLogURL) { await followPloverLog(at: activeLogURL) }
        .onChange(of: session.writerOptions, initial: true) { _, options in session.startWriters(options) }
        .onDisappear { session.stopWriters() }
    }

    private var modePicker: some View {
        Picker("Mode", selection: $session.mode) {
            ForEach(PracticeMode.allCases, id: \.self) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
    }

    private func drillControls(compact: Bool) -> some View {
        HStack(spacing: 5) {
            Picker("Drill", selection: $session.drill) {
                ForEach(PracticeDrill.allCases) { drill in
                    Text(drill.rawValue).tag(drill)
                }
            }
            .labelsHidden()
            .frame(width: compact ? 90 : nil)
            .help("Previous drill (#-T) · Next drill (S-S)")
            Button {
                session.restart()
            } label: {
                if compact {
                    Image(systemName: "arrow.counterclockwise")
                } else {
                    Text("Restart")
                }
            }
            .help("Restart drill (R-R)")
            .accessibilityLabel("Restart drill")
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            modePicker
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 7))
                .foregroundStyle(.tertiary)
                .frame(minWidth: 20, maxWidth: .infinity, minHeight: 22)
                .overlay { DragRegion() }
                .help("Drag to move overlay")
                .accessibilityHidden(true)
            if session.mode == .drill {
                ViewThatFits(in: .horizontal) {
                    drillControls(compact: false)
                    drillControls(compact: true)
                }
                .layoutPriority(1)
            }
            Button(action: hide) {
                Image(systemName: "minus").frame(width: 15, height: 13)
            }
            .controlSize(.small)
            .help("Hide overlay")
            .accessibilityLabel("Hide overlay")
        }
    }

    @ViewBuilder private var modeContent: some View {
        switch session.mode {
        case .keys:
            chordPad
            HStack {
                recentStrokes
                Spacer(minLength: 0)
                clearButton.opacity(opacity)
            }
            .frame(height: 21)
        case .drill:
            drillView
        case .text:
            textView.opacity(opacity)
        }
    }

    private var controlStrip: some View {
        HStack(spacing: 6) {
            resizeGrip(left: true)
            Text("Opacity").font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Slider(value: $opacity, in: 0.30...1, step: 0.01) {
                Text("Opacity")
            }
            .labelsHidden()
            .controlSize(.mini)
            .accessibilityValue("\(Int((opacity * 100).rounded())) percent")
            .help("Fade the panel and controls")
            .frame(maxWidth: 92)
            Spacer(minLength: 0)
            if session.mode != .text && !session.usesTypedWords {
                Picker("Stroke input", selection: $session.source) {
                    ForEach(StrokeSource.allCases, id: \.self) { source in
                        Text(source.label).tag(source)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
            }
            resizeGrip(left: false)
        }
    }

    private func followPloverLog(at url: URL?) async {
        receivedPloverStroke = false
        guard let url else { return }
        var log = PloverStrokeLog(url: url)
        while !Task.isCancelled {
            for stroke in log.readNewStrokes() {
                receivedPloverStroke = true
                session.accept(stroke, origin: .ploverLog)
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
    }

    private var inputStatus: String {
        if !session.capturing { return "Click the panel to capture strokes." }
        if session.usesTypedOutlines { return "Listening for typed outlines such as KAT." }
        let writers = session.writerStatus
        if writers.telemetryWriters > 0 {
            let transport = writers.telemetryOverUSB ? "USB" : "Bluetooth"
            if let trace = session.lastWriterTrace {
                if let spread = trace.pressSpreadMilliseconds { return "StenoSquid \(transport) · \(spread) ms key spread" }
                return "StenoSquid \(transport) · Incomplete key timing"
            }
            return "StenoSquid \(transport) telemetry ready"
        }
        if writers.directWriters > 0 {
            let label = writers.directWriters == 1 ? "1 direct input" : "\(writers.directWriters) direct inputs"
            return session.usesPloverLog && session.hasPloverLog ? label + " + Plover" : label + " ready"
        }
        if session.receivedTypedOutline { return "Listening for typed outlines such as KAT." }
        if writers.unavailableJavelin > 0 && session.source == .javelin {
            return "Waiting for a typed outline such as KAT."
        }
        if writers.accessFailed { return "macOS couldn’t open the writer’s HID interface." }
        if session.usesPloverLog && !session.usesKeyboardInput {
            return receivedPloverStroke ? "Plover · \(session.ploverSettings.system)" : "Waiting for a stroke from Plover…"
        }
        if writers.waitingJavelin > 0 { return "Connecting to the Javelin paper tape…" }
        switch session.source {
        case .stenoSquidTelemetry: return "Connect StenoSquid over USB or Bluetooth…"
        case .ploverHID: return "Connect a writer in Plover HID mode."
        case .javelin: return "Connect a Javelin writer with paper tape support."
        case .typedOutlines: return "Write a literal steno outline."
        default: return "Press a chord and release all its keys."
        }
    }

    @ViewBuilder private var inputFeedback: some View {
        if session.showsPloverSetup {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Button(session.configuringPlover ? "Connecting…" : "Enable Stroke Logging") {
                        Task { await session.connectPlover() }
                    }
                    .controlSize(.small)
                    .disabled(session.configuringPlover)
                    Text("Plover saves strokes locally.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let error = session.ploverError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
            .opacity(opacity)
        } else {
            Text(inputStatus)
                .font(.caption)
                .foregroundStyle(session.capturing ? mint : .secondary)
                .opacity(session.capturing ? 1 : opacity)
                .lineLimit(1)
        }
    }

    private var chordPad: some View {
        GeometryReader { geometry in
            let usesLapwing = session.ploverSettings.usesLapwing
            let showsLegends = session.usesKeyboardInput
            let allRows = usesLapwing ? StenoKey.lapwingRows : StenoKey.rows
            let visibleRows = Array(allRows.enumerated()).filter { $0.offset != 0 || !usesLapwing || showsLegends }
            let reserved = session.showsPloverSetup ? (session.ploverError == nil ? 54.0 : 70.0) : 42.0
            let height = max(20, min(51, (geometry.size.height - reserved) / Double(visibleRows.count)))
            VStack(alignment: .leading, spacing: 4) {
                inputFeedback.padding(.bottom, 2)

                ForEach(visibleRows, id: \.offset) { rowIndex, row in
                    HStack(spacing: 3) {
                        ForEach(row, id: \.legend) { key in
                            let active = session.displayedKeys.contains(key.outline)
                            Group {
                                if rowIndex == 0 {
                                    HStack(spacing: 4) {
                                        Text(key.label).font(.system(.caption, design: .monospaced).bold())
                                        if showsLegends {
                                            Text(key.legend).font(.system(size: 9, design: .monospaced))
                                        }
                                    }
                                } else {
                                    VStack(spacing: 1) {
                                        Text(key.label).font(.system(.body, design: .monospaced).bold())
                                        if showsLegends {
                                            Text(key.legend).font(.system(size: 9, design: .monospaced))
                                        }
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: rowIndex == 0 ? height * 0.65 : height)
                            .foregroundStyle(active ? .black : .white)
                            .background(active ? mint : .white.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
                            .opacity(opacity)
                        }
                    }
                    .padding(.horizontal, rowIndex == 3 ? geometry.size.width * 0.23 : 0)
                }
                .accessibilityHidden(true)
            }
            .padding(7)
        }
        .background(.black.opacity(0.32 * opacity), in: RoundedRectangle(cornerRadius: 8))
    }

    private var drillView: some View {
        VStack(alignment: .leading, spacing: 7) {
            drillSettings.opacity(opacity)
            if let error = session.historyError {
                Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2)
            }
            VStack(spacing: 4) {
                if session.run.current != nil && !session.canPractice {
                    Text(session.isPracticePaused ? "Practice paused" : "Click the panel to practice")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                } else if let prompt = session.run.current {
                    Text(prompt.cue)
                        .font(.system(size: prompt.cue.count > 32 ? 19 : 28, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mint)
                        .multilineTextAlignment(.center)
                        .lineLimit(5)
                        .minimumScaleFactor(0.55)
                        .padding(.horizontal, 8)
                    if session.isDictation {
                        Button(session.dictationStatus == .playing ? "Playing…" : "Play dictation", action: session.playDictation)
                            .disabled(session.dictationStatus == .playing)
                        Text("End the sentence with a period.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let hint = session.visibleHint {
                        Text(hint)
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundStyle(mint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .padding(.horizontal, 8)
                            .accessibilityLabel(session.run.assistance == .partial ? "Partial hint. \(hint)" : "Steno outline \(hint)")
                    }
                    if let instruction = session.visibleInstruction {
                        Text(instruction)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .lineLimit(4)
                            .padding(.horizontal, 8)
                    }
                    if let recommendation = prompt.recommendation {
                        Text(session.alwaysShowOutlines && session.hasVisibleFullOutline && recommendation.exercise.transfer != nil
                             ? "Copy the full outline shown above."
                             : recommendation.explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 8)
                    }
                    if let pending = session.pendingOutlineLabel {
                        HStack {
                            Text(pending).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Button("Undo stroke", action: session.removePendingStroke).controlSize(.small)
                            Button("Check outline", action: session.submitPendingOutline).controlSize(.small)
                        }
                    }
                    if let miss = session.run.missedStroke {
                        Text(session.usesTypedWords ? "Got “\(miss)”. Try again." : "You stroked \(miss).")
                            .foregroundStyle(.orange)
                            .opacity(opacity)
                            .font(.caption)
                            .lineLimit(1)
                    }
                } else if session.run.prompts.isEmpty {
                    Text(session.drill == .trouble ? "No trouble words yet" : "No practice exercises available")
                        .font(.headline).opacity(opacity)
                    Text(session.drill == .library ? "Open Steno → Practice Library to import or select exercises."
                         : session.drill == .adaptive ? "Restart Adaptive Practice to try again."
                         : "Try Common words or Rhyme to build a practice history.")
                        .font(.caption).foregroundStyle(.secondary).opacity(opacity)
                } else {
                    Text("Round complete").font(.title3.bold()).foregroundStyle(mint)
                }
                if !session.run.prompts.isEmpty {
                    Text(session.drill == .adaptive
                         ? "\(session.run.completed) completed · \(session.run.firstTry) first try"
                         : "\(session.run.completed)/\(session.run.prompts.count) · \(session.run.firstTry) first try · \(session.run.attempts) attempts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .opacity(opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.32 * opacity), in: RoundedRectangle(cornerRadius: 8))

            if session.canEditText && session.run.current != nil {
                HStack {
                    answerField
                    if session.needsExplicitTextSubmit {
                        Button("Check", action: submitDraft)
                            .disabled(!session.canSubmitPrompt || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .opacity(opacity)
            } else if session.canPractice && !session.usesTypedWords && session.run.current != nil {
                inputFeedback
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var drillSettings: some View {
        HStack(spacing: 6) {
            if session.drill == .adaptive {
                Toggle("Always show outlines", isOn: $session.alwaysShowOutlines)
                    .toggleStyle(.checkbox)
                    .help("Show the full outline whenever Adaptive Practice has one available.")
            }
            if session.drill == .commonWords {
                Picker("Word pool", selection: $session.wordLimit) {
                    ForEach([300, 500, 1000], id: \.self) { Text("Top \($0)").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            if session.drill == .commonWords || session.drill == .trouble {
                Picker("Round length", selection: $session.roundSize) {
                    ForEach([10, 20, 50], id: \.self) { Text("\($0) words").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Spacer(minLength: 0)
            if session.run.current != nil {
                if session.hasOptionalHint && !session.hasVisibleFullOutline {
                    Button("Hint", action: session.revealPracticeHint).disabled(!session.canPractice)
                }
                Button("Skip", action: session.skipPracticePrompt).disabled(!session.canPractice)
                Button(session.isPracticePaused ? "Resume" : "Pause", action: session.togglePracticePause)
            }
            Menu {
                Toggle("Steno shortcuts", isOn: $session.shortcutsEnabled)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Practice settings")
        }
        .controlSize(.small)
    }

    private var answerField: some View {
        TextField("Write with Javelin or Plover", text: $draft)
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .focused($enteringAnswer)
            .onSubmit {
                if session.needsExplicitTextSubmit {
                    submitDraft()
                    return
                }
                let round = session.roundVersion
                let answer = draft
                Task { @MainActor in
                    // Give the raw stroke feed time to resolve a shortcut that typed Return.
                    try? await Task.sleep(for: .milliseconds(125))
                    if session.roundVersion == round, draft == answer { submitDraft() }
                }
            }
    }

    private func resetAnswer() {
        draft = ""
        evaluatedDraft = ""
        enteringAnswer = session.canSubmitPrompt && session.usesTypedWords
    }

    private func submitDraft() {
        guard session.canSubmitPrompt, session.usesTypedWords, draft != evaluatedDraft,
              draft.contains(where: { !$0.isWhitespace }) else { return }
        evaluatedDraft = draft
        if session.submitTypedInput(draft) { resetAnswer() }
    }

    private var textView: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextEditor(text: $session.text)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .focused($writing)
                .accessibilityLabel("Plover practice text")
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("Click here and write with your steno setup.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                clearButton
            }
        }
    }

    private var clearButton: some View {
        Button("Clear", action: session.clear)
            .disabled(!session.canClear)
            .controlSize(.small)
    }

    @ViewBuilder private var recentStrokes: some View {
        if session.recent.isEmpty {
            Text("Recent strokes appear here").font(.caption).foregroundStyle(.secondary).opacity(opacity)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(Array(session.recent.enumerated()), id: \.offset) { index, stroke in
                        Text(stroke.outline)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(index == 0 ? mint : .white)
                            .opacity(index == 0 ? 1 : opacity)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.10 * opacity), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .scrollIndicators(.hidden)
            .accessibilityLabel("Recent strokes")
        }
    }

    private func resizeGrip(left: Bool) -> some View {
        Image(systemName: left ? "arrow.down.left.and.arrow.up.right" : "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(width: 19, height: 19)
            .overlay { ResizeRegion(left: left) }
            .help("Drag to resize")
            .accessibilityHidden(true)
    }
}

private struct DragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

private struct ResizeRegion: NSViewRepresentable {
    let left: Bool

    func makeNSView(context: Context) -> ResizeView { ResizeView(left: left) }
    func updateNSView(_ view: ResizeView, context: Context) {}

    final class ResizeView: NSView {
        let left: Bool
        private var startPoint = NSPoint.zero
        private var startFrame = NSRect.zero

        init(left: Bool) {
            self.left = left
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            startPoint = NSEvent.mouseLocation
            startFrame = window.frame
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, !startFrame.isEmpty else { return }
            let pointer = NSEvent.mouseLocation
            let dx = pointer.x - startPoint.x
            let dy = pointer.y - startPoint.y
            let width = max(window.contentMinSize.width, startFrame.width + (left ? -dx : dx))
            let height = max(window.contentMinSize.height, startFrame.height - dy)
            let x = left ? startFrame.maxX - width : startFrame.minX
            window.setFrame(NSRect(x: x, y: startFrame.maxY - height, width: width, height: height), display: true)
        }
    }
}
