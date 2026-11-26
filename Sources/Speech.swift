import Foundation
import AVFoundation
import Speech
import Combine

enum AudioSessionHelper {
    static func activate() throws {
        let s = AVAudioSession.sharedInstance()
        if s.category != .playAndRecord || !s.categoryOptions.contains(.defaultToSpeaker) {
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
        }
        try s.setActive(true)
    }
}

/// Ouve você em português (reconhecimento de voz do próprio iPhone, grátis).
final class Listener: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var partial = ""

    var onFinal: ((String) -> Void)?
    var onNothing: (() -> Void)?
    var onError: ((String) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?
    private var noSpeechTimer: Timer?
    private var session = 0
    private var text = ""
    private var tapInstalled = false

    static func requestPermissions(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                DispatchQueue.main.async { done(false) }
                return
            }
            AVAudioSession.sharedInstance().requestRecordPermission { ok in
                DispatchQueue.main.async { done(ok) }
            }
        }
    }

    func start(noSpeechTimeout: TimeInterval) {
        stop()
        guard let recognizer = recognizer, recognizer.isAvailable else {
            onError?("O reconhecimento de voz não está disponível agora. Confira a internet.")
            return
        }
        do {
            try AudioSessionHelper.activate()
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.addsPunctuation = true
            if recognizer.supportsOnDeviceRecognition {
                req.requiresOnDeviceRecognition = true
            }
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                onError?("O microfone não está disponível.")
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                req.append(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()

            request = req
            session += 1
            let my = session
            text = ""
            partial = ""
            isListening = true

            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self = self, self.session == my, self.isListening else { return }
                    if let r = result {
                        let t = r.bestTranscription.formattedString
                        if t != self.text {
                            self.text = t
                            self.partial = t
                            self.noSpeechTimer?.invalidate()
                            self.armSilence()
                        }
                        if r.isFinal { self.finish() }
                    } else if error != nil {
                        if self.text.isEmpty {
                            self.stop()
                            self.onNothing?()
                        } else {
                            self.finish()
                        }
                    }
                }
            }

            noSpeechTimer = Timer.scheduledTimer(withTimeInterval: noSpeechTimeout, repeats: false) { [weak self] _ in
                guard let self = self, self.session == my, self.text.isEmpty else { return }
                self.stop()
                self.onNothing?()
            }
        } catch {
            stop()
            onError?("Não consegui abrir o microfone.")
        }
    }

    private func armSilence() {
        silenceTimer?.invalidate()
        let my = session
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 1.3, repeats: false) { [weak self] _ in
            guard let self = self, self.session == my, !self.text.isEmpty else { return }
            self.finish()
        }
    }

    private func finish() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        stop()
        if t.isEmpty {
            onNothing?()
        } else {
            onFinal?(t)
        }
    }

    func stop() {
        session += 1
        silenceTimer?.invalidate()
        noSpeechTimer?.invalidate()
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        if isListening { isListening = false }
    }
}

/// Fala com a voz do iPhone (grátis).
final class Voice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isSpeaking = false
    var onFinish: (() -> Void)?

    var voiceId = ""
    var rate: Float = 0.52
    var pitch: Float = 1.25

    private let synth = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?

    override init() {
        super.init()
        synth.delegate = self
    }

    static func portugueseVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("pt") }
            .sorted { a, b in
                if a.language != b.language { return a.language == "pt-BR" }
                if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
                return a.name < b.name
            }
    }

    func speak(_ text: String) {
        try? AudioSessionHelper.activate()
        let u = AVSpeechUtterance(string: text)
        var voice: AVSpeechSynthesisVoice?
        if !voiceId.isEmpty { voice = AVSpeechSynthesisVoice(identifier: voiceId) }
        if voice == nil { voice = Voice.portugueseVoices().first(where: { $0.language == "pt-BR" }) }
        if voice == nil { voice = AVSpeechSynthesisVoice(language: "pt-BR") }
        u.voice = voice
        u.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, rate))
        u.pitchMultiplier = max(0.5, min(2.0, pitch))
        u.preUtteranceDelay = 0.05
        current = u
        isSpeaking = true
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        synth.speak(u)
    }

    func stop() {
        current = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        isSpeaking = false
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard utterance === self.current else { return }
            self.current = nil
            self.isSpeaking = false
            self.onFinish?()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard utterance === self.current else { return }
            self.current = nil
            self.isSpeaking = false
        }
    }
}
