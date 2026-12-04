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
    case typedOutlines = "Typed outlines"
    case ploverHID = "Plover HID"

    var label: String { self == .javelin ? "Javelin" : rawValue }
}

@MainActor
final class PracticeSession: ObservableObject {
    @Published var mode = PracticeMode.drill {
        didSet {
            guard mode != oldValue else { return }
            if oldValue == .drill { pauseDrillTiming() }
            resetChord()
            resumeDrillTiming()
        }
    }
    @Published var source = StrokeSource(rawValue: UserDefaults.standard.string(forKey: "strokeInputSource") ?? "") ?? .automatic {
        didSet {
            guard source != oldValue else { return }
            pauseDrillTiming()
            UserDefaults.standard.set(source.rawValue, forKey: "strokeInputSource")
            receivedTypedOutline = false
            resetChord()
            resumeDrillTiming()
        }
    }
    @Published var logOverride = UserDefaults.standard.url(forKey: "ploverStrokeLog") {
        didSet { UserDefaults.standard.set(logOverride, forKey: "ploverStrokeLog") }
    }
    @Published private(set) var ploverSettings = PloverSettings.read()
    @Published private(set) var configuringPlover = false
    @Published private(set) var ploverError: String?
    @Published private(set) var writerStatus = WriterHIDFeed.Status()
    private lazy var writerFeed: WriterHIDFeed = {
        let feed = WriterHIDFeed()
        feed.onStroke = { [weak self] stroke, origin, device in
            guard let self, self.capturing, self.mode != .text else { return }
            self.accept(stroke, origin: origin, device: device)
        }
        feed.onStatus = { [weak self] status in
            if self?.writerStatus != status { self?.writerStatus = status }
        }
        return feed
    }()
    @Published var drill = PracticeDrill.adaptive {
        didSet {
            if drill != oldValue { restart(ending: oldValue) }
        }
    }
    @Published var wordLimit = UserDefaults.standard.object(forKey: "drillWordLimit") as? Int ?? 300 {
        didSet {
            UserDefaults.standard.set(wordLimit, forKey: "drillWordLimit")
            restart()
        }
    }
    @Published var roundSize = UserDefaults.standard.object(forKey: "drillRoundSize") as? Int ?? 20 {
        didSet {
            UserDefaults.standard.set(roundSize, forKey: "drillRoundSize")
            restart()
        }
    }
    @Published private(set) var progress = PracticeProgress.load()
    @Published private(set) var run = DrillRun(prompts: [])
    @Published private(set) var historyError: String?
    @Published private(set) var learner = LearnerModel()
    private var history: EventStore?
    private var hasStartedRun = false
    private var timingActive = false
    private var recovering = false
    private var clock = PracticeClock()
    private let trainer = AdaptiveTrainer()
    private var pendingWrites: [(events: [PracticeEvent], checkpoint: Data?)] = []

    init() {
        do {
            let store = try loadHistory()
            if let data = try store.checkpoint(student: EventStore.localStudent) {
                let saved = try JSONDecoder().decode(PracticeCheckpoint.self, from: data)
                drill = saved.drill
                run = saved.run
                mode = .drill
                hasStartedRun = true
                recovering = true
            }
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

    var usesTypedWords: Bool { mode == .drill && drill.usesTranslatedInput }
    var usesTypedOutlines: Bool { mode != .text && !usesTypedWords && source == .typedOutlines }

    var usesPloverLog: Bool {
        if usesTypedOutlines { return false }
        if source == .plover { return true }
        guard source == .automatic,
              ploverSettings.usesWriter || ploverSettings.usesStrokeLog || logOverride != nil else { return false }
        // Plover HID reports already reach the overlay directly in Auto.
        return !(writerStatus.hidWriters > 0 && ploverSettings.machine.caseInsensitiveCompare("Plover HID") == .orderedSame)
    }

    var usesKeyboardInput: Bool {
        if usesTypedWords || usesTypedOutlines { return false }
        if source == .keyboard { return true }
        return source == .automatic && !usesPloverLog
            && writerStatus.hidWriters == 0 && writerStatus.javelinWriters == 0
            && writerStatus.waitingJavelin == 0 && writerStatus.unavailableJavelin == 0
    }

    var writerOptions: WriterHIDFeed.Options? {
        guard mode != .text, capturing else { return nil }
        let hid = source == .automatic || source == .ploverHID
        let javelin = source == .automatic || source == .javelin
        guard hid || javelin else { return nil }
        return WriterHIDFeed.Options(ploverHID: hid, javelin: javelin, lapwing: ploverSettings.usesLapwing)
    }

    var logURL: URL { logOverride ?? ploverSettings.logURL }
    var hasPloverLog: Bool { ploverSettings.usesStrokeLog || logOverride != nil }
    var showsPloverSetup: Bool {
        usesPloverLog && !hasPloverLog
            && (source == .plover || (writerStatus.hidWriters == 0 && writerStatus.javelinWriters == 0))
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

    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func restart() { restart(ending: drill) }

    private func restart(ending previousDrill: PracticeDrill) {
        if hasStartedRun {
            let events = [evidence(.sessionCompleted, exercise: previousDrill)]
            hasStartedRun = false
            persist(events)
        }
        run = makeRun()
        roundVersion += 1
        timingActive = false
        resetChord()
        resumeDrillTiming()
    }

    private func makeRun() -> DrillRun {
        var newRun = DrillRun(prompts: drill.prompts(wordLimit: wordLimit, roundSize: roundSize, progress: progress))
        if drill == .adaptive {
            var state = AdaptiveState(seed: UInt64.random(in: .min ... .max))
            let next = trainer.recommend(from: AdaptiveCatalog.exercises, learner: learner, at: Date(), state: &state)
            newRun.replaceAdaptivePrompt(next.map(DrillPrompt.init(recommendation:)), state: state)
        }
        return newRun
    }

    func accept(_ stroke: StenoStroke, origin: InputOrigin, device: String? = nil) {
        if handleDrillShortcut(stroke.outline) { return }
        let keys = stroke.keys.compactMap(StenoPhysicalKey.init(rawValue:))
        let outline = Outline(strokes: [Stroke(keys: keys)])
        let quality: TimingQuality = origin == .keyboardChord || origin == .ploverHID ? .completedStroke : .unavailable
        let input = InputProvenance(origin: origin, timing: quality, deviceProfile: device)
        if usesTypedWords {
            if capturing, timingActive, run.current != nil {
                persist([strokeEvidence(stroke.outline, outline: outline, input: input)])
            }
            return
        }
        recent.insert(stroke, at: 0)
        if recent.count > 8 { recent.removeLast() }
        if mode == .drill {
            submitPracticeAnswer(stroke.outline, outline: outline, input: input)
        }
    }

    private func handleDrillShortcut(_ outline: String) -> Bool {
        guard capturing, mode == .drill, let shortcut = DrillShortcut(rawValue: outline) else { return false }
        switch shortcut {
        case .restart: restart()
        case .previous: drill = drill.adjacent(by: -1)
        case .next: drill = drill.adjacent(by: 1)
        }
        return true
    }

    func resumeDrillTiming() {
        guard capturing, mode == .drill, run.current != nil, !timingActive else { return }
        timingActive = true
        if hasStartedRun {
            clock.resume(at: uptime, recovering: recovering)
            recovering = false
            persist([evidence(.sessionResumed, prompt: run.current)])
        } else {
            hasStartedRun = true
            clock.present(at: uptime, active: true)
            persist([evidence(.sessionStarted)] + presentationEvents())
        }
    }

    func pauseDrillTiming() {
        guard timingActive else { return }
        timingActive = false
        clock.pause()
        if hasStartedRun {
            persist([evidence(.sessionPaused, prompt: run.current)])
        }
    }

    private func presentationEvents() -> [PracticeEvent] {
        guard let prompt = run.current else { return [] }
        let presented = evidence(.promptPresented, prompt: prompt)
        if prompt.hint != nil { return [presented, evidence(.hintRevealed, prompt: prompt)] }
        return [presented]
    }

    private func evidence(_ kind: PracticeEventKind, prompt: DrillPrompt? = nil, index: Int? = nil,
                          exercise: PracticeDrill? = nil) -> PracticeEvent {
        let definition = prompt?.recommendation?.exercise
        var event = PracticeEvent(studentID: EventStore.localStudent, sessionID: run.id, kind: kind,
                                  exerciseID: definition?.id ?? (exercise ?? drill).evidenceID)
        event.exerciseVersion = definition?.version ?? 1
        event.theory = ploverSettings.system
        if let prompt {
            event.promptID = String(index ?? run.completed)
            event.cue = prompt.cue
            event.target = prompt.evidenceTarget(translated: drill.usesTranslatedInput)
            event.skillIDs = prompt.evidenceSkills
            event.assistance = prompt.hint == nil ? Assistance.none : .full
        }
        return event
    }

    private func strokeEvidence(_ answer: String, outline: Outline?, input: InputProvenance) -> PracticeEvent {
        var stroke = evidence(.strokeReceived, prompt: run.current)
        stroke.submittedNotation = answer
        stroke.outline = outline
        stroke.input = input
        return stroke
    }

    private func loadHistory() throws -> EventStore {
        let store = try EventStore.openPracticeHistory()
        var rebuilt = LearnerModel()
        try store.replay(student: EventStore.localStudent) { rebuilt.observe($0) }
        learner = rebuilt
        history = store
        return store
    }

    private func persist(_ events: [PracticeEvent]) {
        do {
            let checkpoint = hasStartedRun ? try JSONEncoder().encode(PracticeCheckpoint(drill: drill, run: run)) : nil
            pendingWrites.append((events, checkpoint))
            let store = try history ?? loadHistory()
            while let write = pendingWrites.first {
                try store.append(write.events, checkpoint: write.checkpoint)
                pendingWrites.removeFirst()
                let attempts = write.events.filter { $0.kind == .answerSubmitted }
                if !attempts.isEmpty {
                    var updated = learner
                    for attempt in attempts { updated.observe(attempt) }
                    learner = updated
                }
            }
            historyError = nil
        } catch {
            historyError = "Practice history: " + error.localizedDescription
        }
    }

    @discardableResult private func submitPracticeAnswer(
        _ answer: String, outline: Outline? = nil, input: InputProvenance, submittedText: String? = nil
    ) -> Bool {
        guard capturing, mode == .drill, timingActive, let prompt = run.current else { return false }
        let target = prompt.evidenceTarget(translated: usesTypedWords)
        let correct = target.mode == .exactOutline && target.outlines.isEmpty
            ? answer == prompt.outline : target.accepts(outline: outline, text: usesTypedWords ? answer : nil)
        let elapsed = input.timing == .unavailable ? nil : clock.elapsed(at: uptime)
        var events: [PracticeEvent] = []
        if outline != nil { events.append(strokeEvidence(answer, outline: outline, input: input)) }
        var submitted = evidence(.answerSubmitted, prompt: prompt)
        var provenance = input
        if elapsed == nil && provenance.timing != .unavailable {
            provenance = InputProvenance(origin: input.origin, timing: .interrupted, deviceProfile: input.deviceProfile)
        }
        guard let attempt = run.submit(answer, correct: correct) else { return false }
        submitted.attemptNumber = attempt.number
        submitted.correct = correct
        submitted.elapsed = elapsed
        submitted.input = provenance
        submitted.outline = outline
        submitted.submittedNotation = outline == nil ? nil : answer
        submitted.text = submittedText
        if provenance.timing == .completedStroke, attempt.firstTry { submitted.firstStroke = elapsed }
        events.append(submitted)

        if var state = run.adaptiveState {
            if attempt.firstTry {
                let comfortable = target.text == nil ? learner.parameters.comfortableMotorSeconds : learner.parameters.comfortableRecallSeconds
                state.observe(correct: correct, assistance: submitted.assistance ?? .none, elapsed: elapsed,
                              comfortableSeconds: comfortable, parameters: trainer.parameters)
            }
            if correct {
                var projected = learner
                for write in pendingWrites {
                    for event in write.events where event.kind == .answerSubmitted { projected.observe(event) }
                }
                projected.observe(submitted)
                let next = trainer.recommend(from: AdaptiveCatalog.exercises, learner: projected, at: submitted.date, state: &state)
                run.replaceAdaptivePrompt(next.map(DrillPrompt.init(recommendation:)), state: state)
            } else {
                run.adaptiveState = state
            }
        }
        if attempt.correct {
            events.append(evidence(.promptCompleted, prompt: prompt, index: run.completed - 1))
            if run.current != nil {
                clock.present(at: uptime, active: true)
                events += presentationEvents()
            } else {
                hasStartedRun = false
                timingActive = false
                events.append(evidence(.sessionCompleted))
            }
        }
        persist(events)
        if let word = attempt.prompt.word {
            progress.record(word: word, correct: correct, onFirstTry: attempt.firstTry, elapsed: elapsed)
        }
        if correct && run.current == nil && drill != .adaptive {
            progress.finish(PracticeRound(date: Date(), template: drill.rawValue, completed: run.completed,
                                          firstTry: run.firstTry, attempts: run.attempts))
        }
        if attempt.prompt.word != nil || run.current == nil { progress.save() }
        return correct
    }

    @discardableResult func submitTypedInput(_ text: String) -> Bool {
        guard usesTypedWords, capturing, let token = text.split(whereSeparator: \.isWhitespace).last else { return false }
        if handleDrillShortcut(token.uppercased()) { return true }
        let answer = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
        return !answer.isEmpty && submitPracticeAnswer(answer, input: .init(origin: .translatedText, timing: .submissionOnly),
                                                       submittedText: text)
    }

    private func handleTypedOutlineEvent(_ event: NSEvent) -> Bool {
        guard source == .automatic || source == .javelin || source == .typedOutlines else { return false }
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
        if let stroke = typedStream.finish(allowLowercase: usesTypedOutlines) {
            acceptTypedOutline(stroke)
        }
    }

    func resetChord() {
        settleTask?.cancel()
        settleTask = nil
        typedSettleTask?.cancel()
        typedSettleTask = nil
        typedStream = TypedOutlineStream()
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
        guard mode != .text, !usesTypedWords,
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
        session.mode != .text && session.usesPloverLog && session.hasPloverLog && session.capturing ? session.logURL : nil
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
        .onChange(of: session.source) { _, _ in resetAnswer() }
        .task(id: draft) {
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
        if session.usesTypedOutlines || session.receivedTypedOutline { return "Listening for typed outlines such as KAT." }
        let writers = session.writerStatus
        if writers.unavailableJavelin > 0 {
            if session.source == .javelin { return "Waiting for a typed outline such as KAT." }
        }
        let direct = writers.hidWriters + writers.javelinWriters
        if direct > 0 {
            let label = direct == 1 ? "1 direct input" : "\(direct) direct inputs"
            return session.usesPloverLog && session.hasPloverLog ? label + " + Plover" : label + " ready"
        }
        if writers.accessFailed { return "macOS couldn’t open the writer’s HID interface." }
        if session.usesPloverLog && !session.usesKeyboardInput {
            return receivedPloverStroke ? "Plover · \(session.ploverSettings.system)" : "Waiting for a stroke from Plover…"
        }
        if writers.waitingJavelin > 0 { return "Connecting to the Javelin paper tape…" }
        switch session.source {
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
                if let prompt = session.run.current {
                    Text(prompt.cue)
                        .font(.system(size: 28, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mint)
                    if let hint = prompt.hint {
                        Text(hint)
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundStyle(mint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .padding(.horizontal, 8)
                            .accessibilityLabel("Steno outline \(hint)")
                    }
                    if let recommendation = prompt.recommendation {
                        Text(recommendation.explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 8)
                    }
                    if let miss = session.run.missedStroke {
                        Text(session.usesTypedWords ? "Got “\(miss)”. Try the word again." : "You stroked \(miss).")
                            .foregroundStyle(.orange)
                            .opacity(opacity)
                            .font(.caption)
                            .lineLimit(1)
                    }
                } else if session.run.prompts.isEmpty {
                    Text(session.drill == .adaptive ? "No practice exercises available" : "No trouble words yet")
                        .font(.headline).opacity(opacity)
                    Text(session.drill == .adaptive ? "Restart Adaptive Practice to try again."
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

            if session.usesTypedWords && session.run.current != nil {
                answerField.opacity(opacity)
            } else if session.run.current != nil {
                inputFeedback
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var drillSettings: some View {
        HStack(spacing: 6) {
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
        }
        .controlSize(.small)
    }

    private var answerField: some View {
        TextField("Write with Javelin or Plover", text: $draft)
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .focused($enteringAnswer)
            .onSubmit {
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
        enteringAnswer = session.usesTypedWords
    }

    private func submitDraft() {
        guard session.usesTypedWords, draft != evaluatedDraft,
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
