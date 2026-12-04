import AVFoundation

@MainActor
protocol PracticeSpeech: AnyObject {
    func play(_ text: String, finished: @escaping (Bool) -> Void)
    func stop()
}

@MainActor
final class SystemPracticeSpeech: NSObject, PracticeSpeech, AVSpeechSynthesizerDelegate {
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()
    private var activeUtterance: ObjectIdentifier?
    private var completion: ((Bool) -> Void)?

    func play(_ text: String, finished: @escaping (Bool) -> Void) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        activeUtterance = ObjectIdentifier(utterance)
        completion = finished
        synthesizer.speak(utterance)
    }

    func stop() {
        let wasPlaying = activeUtterance != nil
        completion = nil
        activeUtterance = nil
        if wasPlaying { synthesizer.stopSpeaking(at: .immediate) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.complete(id, played: true) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.complete(id, played: false) }
    }

    private func complete(_ id: ObjectIdentifier, played: Bool) {
        guard activeUtterance == id else { return }
        let callback = completion
        activeUtterance = nil
        completion = nil
        callback?(played)
    }
}
