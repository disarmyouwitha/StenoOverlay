import Foundation

private struct RuntimeFailure: LocalizedError {
    var errorDescription: String?
}

@MainActor
private final class TestPracticeSpeech: PracticeSpeech {
    var spoken: String?
    private var completion: ((Bool) -> Void)?

    func play(_ text: String, finished: @escaping (Bool) -> Void) {
        spoken = text
        completion = finished
    }

    func finish() {
        let callback = completion
        completion = nil
        callback?(true)
    }

    func stop() { completion = nil }
}

@main
struct OverlayRuntimeTests {
    @MainActor static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "StenoOverlayRuntimeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let path = folder.appendingPathComponent("practice.sqlite3").path
        let open = { try EventStore(path: path) }
        let libraryPath = folder.appendingPathComponent("library.json")
        var uptime = 100.0
        let speech = TestPracticeSpeech()

        try testWriterSelection()
        try testWriterTelemetry(defaults: defaults, folder: folder)
        try testTypedStrokeEcho(defaults: defaults, folder: folder)
        try testOutlineCheckbox(defaults: defaults, folder: folder)
        defaults.set(false, forKey: "adaptiveAlwaysShowOutlines")

        let initial = PracticeSession(defaults: defaults, openHistory: open, libraryURL: libraryPath, monotonicTime: { uptime })
        try expect(initial.drill == .adaptive, "A new student should see Adaptive Practice")
        try expect(initial.run.current?.definition?.foundationStage == .letters,
                   "A new student should start with single keys")
        initial.drill = .bothHands
        initial.capturing = true
        initial.resumeDrillTiming()
        let roundID = initial.run.id
        let prompt = initial.run.current!
        let correct = StenoNotation.parse(prompt.outline)!
        let wrong = StenoNotation.parse(prompt.outline == "K" ? "T" : "K")!
        uptime += 1
        initial.accept(wrong, origin: .keyboardChord)
        try expect(initial.run.missedStroke == wrong.outline, "The incorrect key must appear as feedback")
        initial.togglePracticePause()
        initial.accept(correct, origin: .keyboardChord)
        try expect(initial.run.completed == 0, "Paused input must not submit an answer")

        uptime += 100
        let restored = PracticeSession(defaults: defaults, openHistory: open, libraryURL: libraryPath, monotonicTime: { uptime })
        try expect(restored.run.id == roundID && restored.run.current == prompt, "The open round must survive reopening")
        try expect(restored.isPracticePaused && restored.run.missedStroke == wrong.outline, "Pause and the incorrect attempt must survive reopening")
        restored.capturing = true
        restored.resumeDrillTiming()
        restored.togglePracticePause()
        uptime += 2
        restored.accept(correct, origin: .keyboardChord)
        try expect(restored.run.completed == 1, "Resumed answer should complete the original prompt")
        restored.skipPracticePrompt()
        try expect(restored.run.promptIndex == 2 && restored.run.completed == 1, "Skip must advance without scoring a success")

        let history = try open()
        let events = try history.events(student: EventStore.localStudent, session: roundID)
        let answers = events.filter { $0.kind == .answerSubmitted }
        try expect(answers.count == 2 && answers[0].correct == false && answers[1].attemptNumber == 2,
                   "Persisted history must include the miss and correction")
        try expect(answers[0].elapsed == 1 && answers[1].elapsed == nil && answers[1].input?.timing == .interrupted,
                   "Focus and process interruption must invalidate open prompt latency")
        try expect(events.filter { $0.kind == .promptSkipped }.count == 1, "Skip must be preserved as its own observation")
        try expect(restored.learner.metrics.skippedPrompts == 1, "Live metrics must include the skip")

        let next = PracticeSession(defaults: defaults, openHistory: open, libraryURL: libraryPath, monotonicTime: { uptime })
        try expect(next.run.id == roundID && next.run.promptIndex == 2, "Completed and skipped prompts must survive later reopening")
        try expect(next.learner == restored.learner, "Live learning must match replay")
        next.capturing = true
        next.resumeDrillTiming()
        let count = next.run.attempts
        next.accept(StenoNotation.parse("R-R")!, origin: .keyboardChord)
        try expect(next.run.attempts == 0 && next.run.id != roundID && count > 0, "Enabled shortcut must restart without scoring")
        next.shortcutsEnabled = false
        next.accept(StenoNotation.parse("R-R")!, origin: .keyboardChord)
        try expect(next.run.attempts == 1, "Disabled shortcuts must reach the practice runtime")
        next.openRecommendedPractice()
        let adaptiveID = next.run.id
        let adaptiveCue = next.run.current?.recommendation?.exercise.id
        guard let adaptiveOutline = next.run.current?.recommendation?.exercise.target.outlines.first else {
            throw RuntimeFailure(errorDescription: "Adaptive Practice has no outline prompt")
        }
        next.accept(StenoNotation.parse(adaptiveOutline.notation)!, origin: .keyboardChord)
        try expect(next.run.id == adaptiveID && next.run.completed == 1 && next.run.current?.recommendation?.exercise.id != adaptiveCue,
                   "Adaptive Practice must advance in the same session")
        let adaptiveRestored = PracticeSession(defaults: defaults, openHistory: open, libraryURL: libraryPath, speech: speech, monotonicTime: { uptime })
        try expect(adaptiveRestored.run.id == adaptiveID && adaptiveRestored.run.current == next.run.current,
                   "Adaptive next prompt and rationale must survive restart")
        let dictionary = folder.appendingPathComponent("personal.json")
        try Data(#"{"KAT":"cat","KAT/-S":"cat","KA":"cat"}"#.utf8).write(to: dictionary)
        try adaptiveRestored.importDictionary(from: dictionary)
        adaptiveRestored.capturing = true
        adaptiveRestored.resumeDrillTiming()
        adaptiveRestored.startLibraryPractice()
        let libraryRound = adaptiveRestored.run.id
        adaptiveRestored.accept(StenoNotation.parse("KAT")!, origin: .ploverHID)
        try expect(adaptiveRestored.run.completed == 0, "A valid shorter alternative must remain selectable when it is a prefix")
        adaptiveRestored.submitPendingOutline()
        try expect(adaptiveRestored.run.completed == 1, "A valid shorter alternative must be accepted on confirmation")
        let dictionaryAttempts = try history.events(student: EventStore.localStudent, session: libraryRound)
            .filter { $0.kind == .answerSubmitted }
        try expect(dictionaryAttempts.count == 1 && dictionaryAttempts[0].correct == true
                    && dictionaryAttempts[0].dictionaryRevision?.hasPrefix("stack:") == true,
                   "Dictionary attempts must retain source revision and validation")
        let textFile = folder.appendingPathComponent("sentences.txt")
        try Data("Write the full sentence.\n".utf8).write(to: textFile)
        try adaptiveRestored.importExercises(from: textFile)
        adaptiveRestored.startLibraryPractice(setID: adaptiveRestored.library.imports[0].id)
        try expect(adaptiveRestored.needsExplicitTextSubmit && !adaptiveRestored.submitTypedInput("sentence."),
                   "A connected text import must compare the entire entry")
        try expect(adaptiveRestored.submitTypedInput("Write the full sentence."), "The correct imported sentence must finish")
        let loadedLibrary = try PracticeContent.load(from: libraryPath)
        try expect(loadedLibrary.dictionaries.count == 1 && loadedLibrary.imports.count == 1,
                   "Dictionary and exercise files must reload from local storage")
        adaptiveRestored.drill = .advancedOutlines
        let sequenceRound = adaptiveRestored.run.id
        let sequence = adaptiveRestored.run.current!.definition!.target.outlines[0]
        try expect(sequence.strokes.count > 1, "The bundled advanced drill must start with a multistroke prompt")
        for stroke in sequence.strokes {
            uptime += 1
            adaptiveRestored.accept(StenoNotation.parse(stroke.notation())!, origin: .ploverHID, device: "Test writer")
        }
        let sequenceAnswer = try history.events(student: EventStore.localStudent, session: sequenceRound)
            .first { $0.kind == .answerSubmitted }
        try expect(sequenceAnswer?.outline == sequence && sequenceAnswer?.correct == true
                    && sequenceAnswer?.firstStroke == 1 && sequenceAnswer?.interstroke == Array(repeating: 1, count: sequence.strokes.count - 1),
                   "A multistroke answer must include the correct outline and timed completed-stroke intervals")

        adaptiveRestored.drill = .dictation
        let dictationRound = adaptiveRestored.run.id
        try expect(!adaptiveRestored.submitTypedInput("Early answer."), "An answer before dictation delivery must be ignored")
        adaptiveRestored.playDictation()
        try expect(adaptiveRestored.canEditText && !adaptiveRestored.canSubmitPrompt,
                   "The learner must be able to write a draft during playback")
        uptime += 5
        speech.finish()
        uptime += 2
        try expect(adaptiveRestored.submitTypedInput(speech.spoken!), "The delivered sentence must be accepted")
        let dictationEvents = try history.events(student: EventStore.localStudent, session: dictationRound)
        try expect(dictationEvents.first(where: { $0.kind == .deliveryFinished })?.deliveryDuration == 5
                    && dictationEvents.first(where: { $0.kind == .answerSubmitted })?.elapsed == 2,
                   "Speech duration must be separate from the student's response interval")
        try expect(adaptiveRestored.learner.skills["dictation:1"]?.estimate(.recall).count == 1,
                   "Connected dictation must contribute recall evidence")
        let oldSlot = UUID().uuidString
        try defaults.set(JSONSerialization.data(withJSONObject: ["activeID": oldSlot]), forKey: "localPracticeProfiles.v1")
        var preserved = PracticeEvent(studentID: oldSlot, sessionID: UUID(), kind: .answerSubmitted, exerciseID: "legacy")
        preserved.target = PracticeTarget(mode: .translatedText, text: "legacy")
        preserved.skillIDs = ["word:legacy"]
        preserved.correct = true
        preserved.attemptNumber = 1
        preserved.assistance = Assistance.none
        preserved.input = InputProvenance(origin: .translatedText, timing: .submissionOnly)
        let checkpoint = try JSONEncoder().encode(PracticeCheckpoint(drill: .dictation, run: adaptiveRestored.run))
        try history.append([preserved], checkpoint: checkpoint)
        let personal = PracticeSession(defaults: defaults, openHistory: open, libraryURL: libraryPath, paceFoundations: false, monotonicTime: { uptime })
        try expect(personal.learner.skills["word:legacy"]?.firstTryCount == 1
                    && personal.learner.skills["dictation:1"]?.firstTryCount == 1
                    && personal.run.id == dictationRound, "Prior storage slots must replay into one learner and preserve the last open round")
        let export = folder.appendingPathComponent("personal-history.json")
        try personal.exportPractice(to: export)
        let archive = try JSONDecoder().decode(PracticeArchive.self, from: Data(contentsOf: export))
        try expect(Set(archive.events.map(\.studentID)) == [EventStore.localStudent, oldSlot], "Personal export must preserve both old storage slots")
        personal.capturing = true
        personal.resumeDrillTiming()
        try testAdaptiveLoop(personal, history: history, folder: folder, id: oldSlot)
        try testInputAdapters()
        print("Overlay runtime passed: practice, recovery, inputs, imports, multistroke, simulated dictation, connected transfer, and personal history compatibility.")
    }

    @MainActor
    private static func testAdaptiveLoop(_ session: PracticeSession, history: EventStore, folder: URL, id: String) throws {
        func practiceSet(_ count: Int, named name: String) throws {
            let data = try JSONSerialization.data(withJSONObject: [
                "version": 1,
                "exercises": Array(repeating: ["cue": "cat", "text": "cat", "outlines": ["KAT"],
                                                "validation": "exactOutline"] as [String: Any], count: count)
            ])
            let url = folder.appendingPathComponent(name + ".json")
            try data.write(to: url)
            try session.importExercises(from: url)
            session.startLibraryPractice(setID: session.library.imports.last?.id)
        }
        try practiceSet(8, named: "diagnostic-opportunities")
        for _ in 0..<8 {
            session.accept(StenoNotation.parse("KA")!, origin: .ploverHID, device: "Test diagnostic writer")
            session.skipPracticePrompt()
        }
        session.openRecommendedPractice()
        var selectedProbe = false
        for _ in 0..<8 {
            guard let next = session.run.current?.recommendation,
                  let expected = next.exercise.target.outlines.first else { break }
            if next.reason == .keyOmission && next.exercise.id == "key:-T" { selectedProbe = true }
            for stroke in expected.strokes {
                session.accept(StenoNotation.parse(stroke.notation())!, origin: .ploverHID, device: "Test diagnostic writer")
            }
            if selectedProbe { break }
        }
        try expect(selectedProbe, "The native tutor must choose a final-T probe after repeated observed omissions")
        let rationale = try history.events(student: id).first {
            $0.recommendationReason == .keyOmission && $0.exerciseID == "key:-T"
        }
        try expect(rationale?.recommendationExplanation?.contains("relevant raw strokes") == true
                    && rationale?.adaptiveParametersVersion == AdaptiveParameters().version,
                   "The prompt evidence must retain the reason and algorithm revision")
        guard let finding = session.bottlenecks.first(where: { $0.practice.reason == .keyOmission }) else {
            throw RuntimeFailure(errorDescription: "Practice Progress should expose a grounded correction")
        }
        let previous = session.run.id
        session.openRecommendedPractice(finding.practice)
        try expect(session.run.id != previous && session.run.current?.recommendation == finding.practice,
                   "Starting a finding should open the exact exercise with its rationale")
        session.accept(StenoNotation.parse("-T")!, origin: .ploverHID, device: "Test diagnostic writer")
        var contrastRoles: [ChordContrast.Role: Int] = [:]
        for _ in 0..<20 {
            guard let next = session.run.current?.recommendation, let expected = next.exercise.target.outlines.first else { break }
            if let contrast = next.exercise.contrast, contrast.key == .rightT { contrastRoles[contrast.role, default: 0] += 1 }
            for stroke in expected.strokes {
                session.accept(StenoNotation.parse(stroke.notation())!, origin: .ploverHID, device: "Test diagnostic writer")
            }
            if contrastRoles[.focus] == 2 && contrastRoles[.comparison] == 2 { break }
        }
        try expect(contrastRoles[.focus] == 2 && contrastRoles[.comparison] == 2,
                   "The runtime should verify each member of the matched pair twice")
        let savedRoles = try history.events(student: id).compactMap { $0.kind == .answerSubmitted ? $0.contrast?.role : nil }
        try expect(Set(savedRoles) == [.comparison, .focus], "History should distinguish the two contrast roles")
        var testedNewWord = false
        for _ in 0..<12 {
            guard let next = session.run.current?.recommendation, let expected = next.exercise.target.outlines.first else { break }
            if let lesson = next.exercise.transfer, lesson.contrast.key == .rightT {
                testedNewWord = lesson.stage == .newWord && session.visibleHint == nil
            }
            for stroke in expected.strokes {
                session.accept(StenoNotation.parse(stroke.notation())!, origin: .ploverHID, device: "Test diagnostic writer")
            }
            if testedNewWord { break }
        }
        try expect(testedNewWord, "An unhinted word transfer must follow successful contrast")
        let transfer = try history.events(student: id).first { $0.kind == .answerSubmitted && $0.transfer != nil }
        try expect(transfer?.correct == true && transfer?.assistance == Assistance.none,
                   "The completed transfer must preserve its independent outcome")
        guard let sentence = session.run.current?.recommendation, let text = sentence.exercise.target.text else {
            throw RuntimeFailure(errorDescription: "The taught word should lead to connected practice")
        }
        try expect(sentence.reason == .connectedApplication && session.needsExplicitTextSubmit,
                   "Successful word transfer should open a related sentence in the translated text runtime")
        try expect(session.submitTypedInput(text), "The related sentence should accept a full translated answer")
        let connected = try history.events(student: id).first { $0.recommendationReason == .connectedApplication }
        try expect(connected?.connectedPracticeSourceID != nil && connected?.target?.mode == .translatedText,
                   "History must link connected practice to the earlier word and keep its text-only validation")
        try practiceSet(26, named: "verified-transfer")
        for _ in 0..<26 {
            session.accept(StenoNotation.parse("KAT")!, origin: .ploverHID, device: "Test diagnostic writer")
        }
        try expect(session.learner.omissionDiagnostics(device: "Test diagnostic writer").isEmpty,
                   "Sustained correct raw attempts must clear the recent diagnostic priority")
    }

    @MainActor
    private static func testOutlineCheckbox(defaults: UserDefaults, folder: URL) throws {
        let path = folder.appendingPathComponent("outline-checkbox.sqlite3").path
        let history = try EventStore(path: path)
        let exercise = ExerciseDefinition(id: "word.may", cue: "may",
            target: PracticeTarget(mode: .exactOutline, text: "may", outlines: [Outline("PHAEU")!]),
            skills: [SkillDefinition(id: "word:may", label: "may", domain: .word)],
            source: "test", hints: .onRequest, difficulty: 3, utility: 1)
        let recommendation = AdaptiveRecommendation(exercise: exercise, reason: .wordTransfer,
                                                    explanation: "Try this from memory.", showInitialHint: false)
        var run = DrillRun(prompts: [])
        run.replaceAdaptivePrompt(DrillPrompt(recommendation: recommendation), state: AdaptiveState(seed: 1))
        run.reveal(.partial)
        let checkpoint = try JSONEncoder().encode(PracticeCheckpoint(drill: .adaptive, run: run))
        let id = EventStore.localStudent
        let started = PracticeEvent(studentID: id, sessionID: run.id, kind: .sessionStarted, exerciseID: exercise.id)
        try history.append([started], checkpoint: checkpoint)

        let open = { try EventStore(path: path) }
        defaults.removeObject(forKey: "adaptiveAlwaysShowOutlines")
        let restored = PracticeSession(defaults: defaults, openHistory: open, libraryURL: nil, paceFoundations: false)
        restored.capturing = true
        restored.resumeDrillTiming()
        try expect(!restored.alwaysShowOutlines && restored.run.assistance == .partial,
                   "Adaptive assistance should be the default and restore partial exposure")
        restored.alwaysShowOutlines = true
        try expect(restored.visibleHint == "PHAEU" && restored.run.assistance == .full,
                   "The manual override should show and record the complete outline")
        restored.alwaysShowOutlines = false
        try expect(restored.visibleHint == nil && restored.run.assistance == .full,
                   "Unchecking should hide the outline without erasing assistance")
        let reopened = PracticeSession(defaults: defaults, openHistory: open, libraryURL: nil, paceFoundations: false)
        reopened.capturing = true
        reopened.resumeDrillTiming()
        try expect(!reopened.alwaysShowOutlines && reopened.visibleHint == nil, "The setting should persist across launches")
        reopened.revealPracticeHint()
        try expect(reopened.visibleHint == "PHAEU", "The one-off hint should still show the full outline")
        let events = try history.events(student: id)
        try expect(events.filter { $0.kind == .hintRevealed && $0.assistance == .full }.count == 2,
                   "Automatic and requested hints should retain their evidence across relaunch")

        let beginner = PracticeSession(defaults: defaults, openHistory: open, libraryURL: nil)
        beginner.capturing = true
        beginner.resumeDrillTiming()
        try expect(beginner.run.current?.definition?.foundationStage == .letters,
                   "A restored word beyond a beginner’s level should give way to single keys")
        let shifted = try history.events(student: id)
        try expect(shifted.contains { $0.kind == .promptSkipped && $0.exerciseID == exercise.id },
                   "Stepping back should preserve the old prompt and record the change")
    }

    @MainActor
    private static func testTypedStrokeEcho(defaults: UserDefaults, folder: URL) throws {
        let path = folder.appendingPathComponent("typed-echo.sqlite3").path
        let history = try EventStore(path: path)
        let open = { try EventStore(path: path) }
        let file = folder.appendingPathComponent("echo.tsv")
        try Data("first\tET\nsecond\tHR\nthird\tET\nfourth\tET\n".utf8).write(to: file)
        var now = 100.0
        let session = PracticeSession(defaults: defaults, openHistory: open,
                                      libraryURL: folder.appendingPathComponent("echo-library.json"), monotonicTime: { now })
        try session.importExercises(from: file)
        session.capturing = true
        session.startLibraryPractice(setID: session.library.imports[0].id)
        let et = StenoNotation.parse("ET")!
        let hr = StenoNotation.parse("HR")!
        session.accept(et, origin: .typedOutline)
        now += 0.20
        session.accept(et, origin: .typedOutline)
        try expect(session.run.attempts == 1 && session.run.missedStroke == nil,
                   "A fast typed echo must not count against the next prompt")
        now += 0.6
        session.accept(et, origin: .typedOutline)
        try expect(session.run.attempts == 2 && session.run.missedStroke == "ET",
                   "A later deliberate wrong answer must still be recorded")
        session.accept(hr, origin: .typedOutline)
        session.accept(et, origin: .ploverHID)
        session.accept(et, origin: .typedOutline)
        try expect(session.run.completed == 4, "A rapid repeat must be accepted when the next prompt expects that stroke")
        let events = try history.events(student: EventStore.localStudent)
        try expect(events.filter { $0.kind == .answerSubmitted }.count == 5,
                   "A swallowed echo must leave no attempt evidence")
    }

    @MainActor
    private static func testWriterSelection() throws {
        let bytes = StenoSquidTelemetryDecoder.reportBytes
        func selected(_ name: String, _ transport: String, bytes: Int,
                      explicit: Bool = false) -> String? {
            WriterHIDFeed.telemetryTransport(named: name, transport: transport,
                                             reportBytes: bytes, explicit: explicit)
        }

        try expect(selected("Steno Squid", "USB", bytes: bytes) == "USB",
                   "Auto and Javelin should use the direct feed for StenoSquid over USB")
        try expect(selected("BLECORNE", "Bluetooth", bytes: bytes) == "Bluetooth",
                   "Existing Boardsource Bluetooth pairings should use the direct feed")
        try expect(selected("Other Javelin writer", "USB", bytes: bytes) == nil,
                   "Other Javelin writers should keep using the paper-tape console")
        try expect(selected("Custom name", "USB", bytes: bytes, explicit: true) == "USB",
                   "Explicit StenoSquid input should accept a renamed device")
        try expect(selected("Steno Squid", "USB", bytes: bytes - 1) == nil,
                   "Only the telemetry report collection should match")
        let status = WriterHIDFeed.Status(telemetryWriters: 1)
        try expect(status.directWriters == 1, "Telemetry should suppress other input fallbacks")
    }

    @MainActor
    private static func testWriterTelemetry(defaults: UserDefaults, folder: URL) throws {
        let path = folder.appendingPathComponent("writer-telemetry.sqlite3").path
        let history = try EventStore(path: path)
        let session = PracticeSession(defaults: defaults, openHistory: { try EventStore(path: path) }, libraryURL: nil)
        session.drill = .bothHands
        session.capturing = true
        session.resumeDrillTiming()
        let prompt = session.run.current!
        let edges = [
            WriterKeyEdge(sequence: 0, milliseconds: 500, keyIndex: 0, pressed: true),
            WriterKeyEdge(sequence: 1, milliseconds: 520, keyIndex: 0, pressed: false)
        ]
        let trace = WriterChordTrace(stream: 32, sequence: 2, milliseconds: 520, edges: edges, complete: true)
        session.accept(StenoNotation.parse(prompt.outline)!, origin: .stenoSquidTelemetry, device: "Test writer", trace: trace)

        let stored = try history.events(student: EventStore.localStudent, session: session.run.id)
        let received = stored.first { $0.kind == .strokeReceived }
        let answer = stored.first { $0.kind == .answerSubmitted }
        try expect(received?.writerChordTrace == trace && answer?.writerChordTrace == trace,
                   "Raw, device-timestamped edges must survive SQLite replay")
        try expect(answer?.correct == true && answer?.elapsed == nil && answer?.input?.origin == .stenoSquidTelemetry,
                   "A valid raw chord can be graded without treating USB polling time as recall latency")
    }

    private static func testInputAdapters() throws {
        var text = TypedOutlineStream()
        try expect(text.append("T/", allowLowercase: false).isEmpty && text.hasPendingInput,
                   "A trailing slash must remain pending in a typed outline")
        try expect(text.append("-T ", allowLowercase: false).map(\.outline) == ["T", "-T"],
                   "Slash-separated text must preserve the hand identity and sequence")
        try expect(text.append("T//-T ", allowLowercase: false).isEmpty, "Malformed outline sequences must be discarded together")

        var hid = PloverHIDDecoder(lapwing: false)
        let pressed: [UInt8] = [0x40, 0, 0x20, 0, 0, 0, 0, 0]
        try expect(hid.receive(reportID: 0x50, bytes: pressed) == nil, "A HID keydown report is an incomplete stroke")
        try expect(hid.receive(reportID: 0x50, bytes: [0, 0]) == nil, "Malformed frames must not finish the stroke")
        let empty = Array(repeating: UInt8(0), count: 8)
        try expect(hid.receive(reportID: 0x50, bytes: empty)?.outline == "T-T", "HID all-up must complete the original stroke")
        try expect(hid.receive(reportID: 0x50, bytes: empty) == nil, "Repeated all-up reports must not duplicate a stroke")

        var tape = JavelinConsoleDecoder(channel: "c10")
        try expect(tape.receive(Array("c10 OK\nEV e: p\no: -".utf8)) == [.subscribed],
                   "The tape must retain a partial report until the newline")
        try expect(tape.receive(Array("T\n".utf8)).first == .stroke(StenoNotation.parse("-T")!),
                   "The tape must complete a fragmented final key")
        let log = #"2026-12-04 10:30:00,123 Stroke(-T : ['-T'])"#
        try expect(PloverStrokeLog.parse(log[...])?.keys == ["-T"], "Plover logs must preserve the final bank")
    }

    private static func expect(_ result: @autoclosure () -> Bool, _ message: String) throws {
        if !result() { throw RuntimeFailure(errorDescription: message) }
    }
}
