import Foundation

private struct RuntimeFailure: LocalizedError {
    var errorDescription: String?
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
        var uptime = 100.0

        let initial = PracticeSession(defaults: defaults, openHistory: open, monotonicTime: { uptime })
        try expect(initial.drill == .adaptive, "A new student should see Adaptive Practice")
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
        let restored = PracticeSession(defaults: defaults, openHistory: open, monotonicTime: { uptime })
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

        let next = PracticeSession(defaults: defaults, openHistory: open, monotonicTime: { uptime })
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
        let adaptiveRestored = PracticeSession(defaults: defaults, openHistory: open, monotonicTime: { uptime })
        try expect(adaptiveRestored.run.id == adaptiveID && adaptiveRestored.run.current == next.run.current,
                   "Adaptive next prompt and rationale must survive restart")
        print("Overlay runtime passed: recovery, phase clock, pause, skip, shortcuts, adaptive advancement and replay.")
    }

    private static func expect(_ result: @autoclosure () -> Bool, _ message: String) throws {
        if !result() { throw RuntimeFailure(errorDescription: message) }
    }
}
