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
}

@MainActor
final class PracticeSession: ObservableObject {
    @Published var mode = PracticeMode.keys {
        didSet {
            showingProgress = false
            resetChord()
            resumeDrillTiming()
        }
    }
    @Published var source = StrokeSource(rawValue: UserDefaults.standard.string(forKey: "strokeInputSource") ?? "") ?? .automatic {
        didSet {
            UserDefaults.standard.set(source.rawValue, forKey: "strokeInputSource")
            resetChord()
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
        feed.onStroke = { [weak self] stroke in
            guard let self, self.capturing, self.mode != .text else { return }
            self.accept(stroke)
        }
        feed.onStatus = { [weak self] status in
            if self?.writerStatus != status { self?.writerStatus = status }
        }
        return feed
    }()
    @Published var drill = PracticeDrill.bothHands {
        didSet {
            showingProgress = false
            restart()
        }
    }
    @Published var showingProgress = false {
        didSet {
            if showingProgress {
                resetChord()
                stopWriters()
            } else {
                resumeDrillTiming()
            }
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
    @Published private(set) var run = DrillRun(.bothHands)
    @Published private(set) var roundVersion = 0
    @Published var text = ""
    @Published var capturing = false
    @Published private(set) var recent: [StenoStroke] = []
    @Published private(set) var chordKeys = Set<String>()
    private lazy var recorder = ChordRecorder(lapwing: ploverSettings.usesLapwing)
    private var settleTask: Task<Void, Never>?
    private var lastRelease: TimeInterval = 0
    private static let releaseGap: TimeInterval = 0.03

    var usesTypedWords: Bool { mode == .drill && drill.usesTranslatedInput }
    var usesTypedOutlines: Bool { mode != .text && !usesTypedWords && source == .typedOutlines }

    var usesPloverLog: Bool {
        if showingProgress || usesTypedWords || usesTypedOutlines { return false }
        if source == .plover { return true }
        guard source == .automatic,
              ploverSettings.usesWriter || ploverSettings.usesStrokeLog || logOverride != nil else { return false }
        // Plover HID reports already reach the overlay directly in Auto.
        return !(writerStatus.hidWriters > 0 && ploverSettings.machine.caseInsensitiveCompare("Plover HID") == .orderedSame)
    }

    var usesKeyboardInput: Bool {
        if showingProgress || usesTypedWords || usesTypedOutlines { return false }
        if source == .keyboard { return true }
        return source == .automatic && !usesPloverLog
            && writerStatus.hidWriters == 0 && writerStatus.javelinWriters == 0
            && writerStatus.waitingJavelin == 0 && writerStatus.unavailableJavelin == 0
    }

    var writerOptions: WriterHIDFeed.Options? {
        guard mode != .text, !showingProgress, !usesTypedWords, !usesTypedOutlines, capturing else { return nil }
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

    func restart() {
        run = DrillRun(prompts: drill.prompts(wordLimit: wordLimit, roundSize: roundSize, progress: progress))
        roundVersion += 1
        resetChord()
    }

    func accept(_ stroke: StenoStroke) {
        recent.insert(stroke, at: 0)
        if recent.count > 8 { recent.removeLast() }
        if mode == .drill && !usesTypedWords { submitPracticeAnswer(stroke.outline) }
    }

    func resumeDrillTiming() {
        if mode == .drill { run.resumeTiming() }
    }

    @discardableResult func submitPracticeAnswer(_ answer: String) -> Bool {
        guard mode == .drill, !showingProgress, let attempt = run.submit(answer) else { return false }
        if let word = attempt.prompt.word {
            progress.record(word: word, correct: attempt.correct, onFirstTry: attempt.firstTry, elapsed: attempt.elapsed)
        }
        if attempt.correct && run.current == nil {
            progress.finish(PracticeRound(date: Date(), template: drill.rawValue, completed: run.completed,
                                          firstTry: run.firstTry, attempts: run.attempts))
        }
        if attempt.prompt.word != nil || run.current == nil { progress.save() }
        return attempt.correct

    }

    @discardableResult func submitTypedInput(_ text: String) -> Bool {
        guard !showingProgress, let token = text.split(whereSeparator: \.isWhitespace).last else { return false }
        if usesTypedWords {
            let answer = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
            return !answer.isEmpty && submitPracticeAnswer(answer)
        }
        if usesTypedOutlines, let stroke = StenoNotation.parse(token.uppercased()) {
            accept(stroke)
            return true
        }
        return false
    }

    func resetChord() {
        settleTask?.cancel()
        settleTask = nil
        recorder = ChordRecorder(lapwing: ploverSettings.usesLapwing)
        chordKeys.removeAll()
    }

    func suspendCapture() {
        if recorder.isComplete { finishChord() }
        capturing = false
        resetChord()
        stopWriters()
    }

    private func finishChord() {
        if let stroke = recorder.finish() {
            accept(stroke)
            chordKeys.removeAll()
        }
    }

    func handleChordEvent(_ event: NSEvent) -> Bool {
        guard mode != .text, !showingProgress, !usesTypedWords, !usesTypedOutlines,
              event.type == .keyDown || event.type == .keyUp else { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            resetChord()
            return false
        }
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
    let setOpacity: (Double) -> Void
    @AppStorage("panelOpacity") private var opacity = 0.94
    @FocusState private var writing: Bool
    @FocusState private var enteringAnswer: Bool
    @State private var draft = ""
    @State private var evaluatedDraft = ""
    @State private var invalidOutline = false
    @State private var receivedPloverStroke = false
    private let mint = Color(red: 0.61, green: 0.92, blue: 0.76)

    private var activeLogURL: URL? {
        session.mode != .text && session.usesPloverLog && session.hasPloverLog && session.capturing ? session.logURL : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if session.mode == .drill {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        modePicker
                        Spacer(minLength: 2)
                        drillControls
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        modePicker
                        HStack {
                            Spacer(minLength: 0)
                            drillControls
                        }
                    }
                }
            } else {
                modePicker
            }
            modeContent
            controlStrip
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(red: 0.08, green: 0.12, blue: 0.11))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white.opacity(0.20))
                .allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: session.mode) { _, mode in
            writing = mode == .text
            resetAnswer()
        }
        .onChange(of: session.roundVersion) { _, _ in resetAnswer() }
        .onChange(of: session.source) { _, _ in resetAnswer() }
        .onChange(of: draft) { _, value in consumeFinishedOutlines(value) }
        .task(id: draft) {
            let snapshot = draft
            try? await Task.sleep(for: .milliseconds(275))
            if !Task.isCancelled, draft == snapshot { submitDraft() }
        }
        .onChange(of: opacity, initial: true) { _, value in setOpacity(value) }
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
        .fixedSize()
    }

    private var drillControls: some View {
        HStack(spacing: 5) {
            Picker("Drill", selection: $session.drill) {
                ForEach(PracticeDrill.allCases) { drill in
                    Text(drill.rawValue).tag(drill)
                }
            }
            .labelsHidden()
            Button("Restart") {
                session.showingProgress = false
                session.restart()
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var header: some View {
        HStack {
            Text("Steno Overlay").font(.headline)
            Spacer()
        }
        .overlay { DragRegion() }
        .overlay(alignment: .trailing) {
            Button(action: hide) {
                Image(systemName: "minus").frame(width: 23, height: 18)
            }
            .help("Hide overlay")
            .accessibilityLabel("Hide overlay")
        }
    }

    @ViewBuilder private var modeContent: some View {
        switch session.mode {
        case .keys:
            chordPad
            if session.usesTypedOutlines { answerField }
            HStack {
                recentStrokes
                Spacer(minLength: 0)
                clearButton
            }
            .frame(height: 21)
        case .drill:
            if session.showingProgress { progressView } else { drillView }
        case .text:
            textView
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
            .help("Overlay opacity")
            .frame(maxWidth: 92)
            Spacer(minLength: 0)
            if session.mode != .text && !session.usesTypedWords {
                Picker("Stroke input", selection: $session.source) {
                    ForEach(StrokeSource.allCases, id: \.self) { source in
                        Text(source.rawValue).tag(source)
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
                session.accept(stroke)
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
    }

    private var inputStatus: String {
        if session.usesTypedOutlines {
            return invalidOutline ? "Expected an outline such as TK-PB." : "Set Javelin to output literal outlines."
        }
        if !session.capturing { return "Click the panel to capture strokes." }
        let writers = session.writerStatus
        if writers.unavailableJavelin > 0 {
            if session.source == .javelin { return "Onboard text works in word drills. For raw strokes, use HID." }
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
        } else {
            Text(inputStatus)
                .font(.caption)
                .foregroundStyle(session.capturing ? mint : .secondary)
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
                        }
                    }
                    .padding(.horizontal, rowIndex == 3 ? geometry.size.width * 0.23 : 0)
                }
                .accessibilityHidden(true)
            }
            .padding(7)
        }
        .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 8))
    }

    private var drillView: some View {
        VStack(alignment: .leading, spacing: 7) {
            drillSettings
            VStack(spacing: 4) {
                if let prompt = session.run.current {
                    Text(prompt.cue)
                        .font(.system(size: 28, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mint)
                    if let miss = session.run.missedStroke {
                        Text(session.usesTypedWords ? "Got “\(miss)”. Try the word again." : "You stroked \(miss). Try \(prompt.outline).")
                            .foregroundStyle(.orange)
                            .font(.caption)
                            .lineLimit(1)
                    }
                } else if session.run.prompts.isEmpty {
                    Text("No trouble words yet").font(.headline)
                    Text("Try Common words or Rhyme to build a practice history.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Round complete").font(.title3.bold()).foregroundStyle(mint)
                }
                if !session.run.prompts.isEmpty {
                    Text("\(session.run.completed)/\(session.run.prompts.count) · \(session.run.firstTry) first try · \(session.run.attempts) attempts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 8))

            if (session.usesTypedWords || session.usesTypedOutlines) && session.run.current != nil {
                answerField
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
            Button("Progress") { session.showingProgress = true }
        }
        .controlSize(.small)
    }

    private var answerField: some View {
        TextField(session.usesTypedWords ? "Write with Javelin or Plover" : "Write a literal steno outline", text: $draft)
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .focused($enteringAnswer)
            .onSubmit(submitDraft)
    }

    private func resetAnswer() {
        draft = ""
        evaluatedDraft = ""
        invalidOutline = false
        enteringAnswer = !session.showingProgress && (session.usesTypedWords || session.usesTypedOutlines)
    }

    private func consumeFinishedOutlines(_ value: String) {
        guard session.usesTypedOutlines, !session.showingProgress else { return }
        let tokens = value.split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return }
        let endsWithSeparator = value.last?.isWhitespace == true
        let complete = endsWithSeparator ? tokens[...] : tokens.dropLast()
        guard !complete.isEmpty else { return }
        for token in complete {
            invalidOutline = !session.submitTypedInput(String(token))
        }
        evaluatedDraft = ""
        draft = endsWithSeparator ? "" : String(tokens.last!)
    }

    private func submitDraft() {
        guard !session.showingProgress, session.usesTypedWords || session.usesTypedOutlines,
              draft != evaluatedDraft, draft.contains(where: { !$0.isWhitespace }) else { return }
        evaluatedDraft = draft
        if session.submitTypedInput(draft) {
            resetAnswer()
        } else {
            invalidOutline = session.usesTypedOutlines
        }
    }

    private var progressView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Practice progress").font(.headline)
                Spacer()
                Button("Back to drill") {
                    session.showingProgress = false
                    resetAnswer()
                    session.resumeDrillTiming()
                }
                .controlSize(.small)
            }
            Text("\(session.progress.practicedCount) words practiced · \(session.progress.strong.count) strong · \(session.progress.trouble.count) to review")
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !session.progress.trouble.isEmpty {
                        wordRecords("Trouble words", records: session.progress.trouble)
                    }
                    if !session.progress.strong.isEmpty {
                        wordRecords("Strong words", records: session.progress.strong)
                    }
                    if !session.progress.rounds.isEmpty {
                        Text("Recent rounds").font(.caption.bold())
                        ForEach(Array(session.progress.rounds.prefix(8).enumerated()), id: \.offset) { _, round in
                            HStack {
                                Text(round.template)
                                Spacer()
                                Text("\(round.accuracy)% first try")
                                    .foregroundStyle(.secondary)
                                Text(round.date, format: .dateTime.month(.abbreviated).day())
                                    .foregroundStyle(.secondary)
                            }.font(.caption)
                        }
                    }
                    if session.progress.rounds.isEmpty && session.progress.practicedCount == 0 {
                        Text("Complete a round to see your progress here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func wordRecords(_ title: String, records: [(word: String, record: WordRecord)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold())
            ForEach(Array(records.prefix(12).enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.word)
                    Spacer()
                    Text("\(item.record.firstTry)/\(item.record.completed) first try · \(item.record.misses) misses")
                        .foregroundStyle(.secondary)
                    if item.record.completed > 0 {
                        Text(item.record.usualSeconds, format: .number.precision(.fractionLength(1)))
                            .foregroundStyle(.secondary)
                        Text("s").foregroundStyle(.secondary)
                    }
                }.font(.caption)
            }
        }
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
            Text("Recent strokes appear here").font(.caption).foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(Array(session.recent.enumerated()), id: \.offset) { index, stroke in
                        Text(stroke.outline)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(index == 0 ? mint : .white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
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
