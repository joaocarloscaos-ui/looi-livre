import Foundation
import AVFoundation
import Speech
import Combine

enum AudioSessionHelper {
    static func activate() throws {
        let s = AVAudioSession.sharedInstance()
        if s.category != .playAndRecord || !s.categoryOptions.contains(.defaultToSpeaker) {
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
        }
        try s.setActive(true)
    }
}

/// Detecta a frase de ativação ("Ok Looi") num texto transcrito.
/// Aceita vários jeitos de o iPhone escrever "Looi": Lui, Luí, Lói, Louie, Lu, Lo...
enum WakeWord {
    static let prefixes = ["hey", "ei", "hei", "rei", "rey", "ey", "hay", "e", "ok", "okay", "okey", "okei", "oke", "okai",
                           "oquei", "oque", "o k", "oi", "ola", "e ai"]
    static let mergedPrefixes = ["okay", "okey", "okei", "oquei", "ok", "hey", "hei", "rei", "ei"]
    static let looiVariants = ["looi", "lui", "luy", "loui", "louie", "louis", "luis", "luiz", "lue", "loi", "loy",
                               "lu i", "loo i", "lo i", "lu e", "lo e", "lo y"]
    /// Aceitos sozinhos quando são a primeira palavra ouvida (o iPhone às vezes "come" o "Ok").
    static let aloneAtStart = ["looi", "lui", "loui", "louie", "loi"]
    /// Aceitos sozinhos em qualquer ponto da frase: "Looi, que horas são?".
    /// Jeitos que o iPhone escreve o nome na SUA voz (aprendidos no treino) + nome personalizado.
    static var learned: Set<String> = []
    static let aloneAnywhere: Set<String> = ["looi", "lui", "loui", "louie", "loi", "looy", "lowi", "luii", "lôi"]

    static func normalize(_ s: String) -> String {
        let folded = s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
        let chars: [Character] = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(chars).split(separator: " ").joined(separator: " ")
    }

    static func names(for robotName: String) -> [String] {
        var list = looiVariants
        let custom = normalize(robotName)
        if !custom.isEmpty && !list.contains(custom) { list.append(custom) }
        return list
    }

    /// "l" + "o"/"u" + até 3 vogais: lu, lo, lui, loi, loo, looi, lue, louie, luy...
    static func isLooiLike(_ t: String) -> Bool {
        guard t.count >= 2, t.count <= 5, t.first == "l", !["lua", "luau", "loa"].contains(t) else { return false }
        let rest = t.dropFirst()
        guard let f = rest.first, f == "o" || f == "u" else { return false }
        return rest.allSatisfy { "aeiouwy".contains($0) }
    }

    /// Se o texto tiver "Ok <nome>", devolve o que veio depois (pode ser vazio). Se não tiver, devolve nil.
    static func remainder(in transcript: String, names: [String]) -> String? {
        guard let w = wakeIndex(in: transcript, names: names) else { return nil }
        let words = transcript.split(separator: " ").map(String.init)
        let rest = words.suffix(from: min(words.count, w + 1)).joined(separator: " ")
        return rest.trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:-").union(.whitespaces))
    }

    /// Palavras depois das primeiras `count` palavras (quando o iPhone "corrige" o nome no meio do caminho).
    static func after(_ transcript: String, words count: Int) -> String {
        let words = transcript.split(separator: " ").map(String.init)
        guard count < words.count else { return "" }
        return words.suffix(from: max(0, count)).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:-").union(.whitespaces))
    }

    /// Índice (em palavras) do fim da frase de ativação mais recente.
    static func wakeIndex(in transcript: String, names: [String]) -> Int? {
        let words = transcript.split(separator: " ").map(String.init)
        var tokens: [(text: String, word: Int)] = []
        for (i, w) in words.enumerated() {
            for t in normalize(w).split(separator: " ") {
                tokens.append((text: String(t), word: i))
            }
        }
        let prefixSeqs = prefixes.map { $0.split(separator: " ").map(String.init) }
        let nameSeqs = names.map { $0.split(separator: " ").map(String.init) }.filter { !$0.isEmpty }

        var lastWord: Int?
        if let first = tokens.first, aloneAtStart.contains(first.text) {
            lastWord = first.word
        }
        for t in tokens where aloneAnywhere.contains(t.text) || learned.contains(t.text) {
            lastWord = max(lastWord ?? -1, t.word)
        }
        var i = 0
        while i < tokens.count {
            // "Ok" + nome
            for p in prefixSeqs where matches(tokens, at: i, p) {
                let j = i + p.count
                for n in nameSeqs where matches(tokens, at: j, n) {
                    lastWord = tokens[j + n.count - 1].word
                }
                if j < tokens.count && isLooiLike(tokens[j].text) {
                    lastWord = max(lastWord ?? -1, tokens[j].word)
                }
            }
            // "Okluí" tudo junto
            let t = tokens[i].text
            for mp in mergedPrefixes where t.hasPrefix(mp) && t.count > mp.count {
                let tail = String(t.dropFirst(mp.count))
                if isLooiLike(tail) || names.contains(tail) {
                    lastWord = max(lastWord ?? -1, tokens[i].word)
                }
            }
            i += 1
        }
        guard let w = lastWord, w >= 0 else { return nil }
        return w
    }

    private static func matches(_ tokens: [(text: String, word: Int)], at i: Int, _ seq: [String]) -> Bool {
        guard i >= 0, i + seq.count <= tokens.count else { return false }
        for k in 0..<seq.count where tokens[i + k].text != seq[k] { return false }
        return true
    }
}

/// Ouve você em português com o reconhecimento de voz do próprio iPhone.
/// Dois modos: esperando a frase de ativação ("Ok Looi") e ouvindo um pedido.
final class Listener: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var isWaiting = false
    @Published private(set) var partial = ""
    /// Diagnóstico: o que o iPhone está entendendo enquanto espera o "Ok Looi".
    @Published private(set) var heard = ""
    @Published var status = "Desligado"

    var onFinal: ((String) -> Void)?
    var onNothing: (() -> Void)?
    var onError: ((String) -> Void)?
    var onWake: (() -> Void)?
    /// Gravação pronta (WAV) para transcrever pela IA quando o reconhecimento da Apple não funciona.
    var onAudio: ((Data) -> Void)?
    /// Avisa quando o Ditado do iPhone está desligado.
    var onDictationOff: (() -> Void)?
    /// Pode gravar e mandar para a IA transcrever (tem chave do Gemini).
    var fallbackAvailable = false
    /// O iPhone está com Siri e Ditado desligados (o "Hey Looi" não funciona assim).
    @Published private(set) var dictationOff = false
    private let recordQueue = DispatchQueue(label: "looi.record")

    var wakeNames: [String] = WakeWord.looiVariants
    var contextual: [String] = ["Hey Looi", "Ei Looi", "Ok Looi", "Looi"]

    var worksOffline: Bool { recognizer?.supportsOnDeviceRecognition ?? false }

    /// Recebe o áudio do microfone (para perceber sons do ambiente).
    var audioTap: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?

    /// Idioma do reconhecimento: "pt-BR" ou "en-US" (modo professor de inglês).
    var language = "pt-BR" {
        didSet {
            guard language != oldValue else { return }
            recognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
        }
    }

    private enum Purpose { case wake, command, record }

    private var recognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?
    private var noSpeechTimer: Timer?
    private var recycleTimer: Timer?
    private var purpose: Purpose = .command
    private var fromWake = false
    private var session = 0
    private var text = ""
    private var tapInstalled = false
    private var wakeErrors = 0
    private var wakeWordCount = 0
    /// Últimos segundos de áudio (16 kHz), para a conversa ao vivo ouvir o pedido desde o "Hey Looi".
    let preroll = PrerollBuffer()

    /// Pede o reconhecimento de voz e o microfone. done(reconhecimento liberado, microfone liberado).
    static func requestPermissions(_ done: @escaping (Bool, Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            let speech = status == .authorized
            AVAudioSession.sharedInstance().requestRecordPermission { mic in
                DispatchQueue.main.async { done(speech, mic) }
            }
        }
    }

    /// Sem permissão de reconhecimento: só grava e manda para a IA.
    var forceRecord = false

    /// Fica esperando "Ok Looi" (sem limite de tempo).
    func startWake() {
        begin(.wake, noSpeechTimeout: 0)
    }

    /// Ouve um pedido agora (depois de tocar na tela).
    func start(noSpeechTimeout: TimeInterval) {
        if (dictationOff || forceRecord) && fallbackAvailable {
            record(noSpeechTimeout: noSpeechTimeout)
            return
        }
        begin(.command, noSpeechTimeout: noSpeechTimeout)
    }

    static let dictationHelp = "Ative o Ditado do iPhone: Ajustes > Geral > Teclado > Ativar Ditado."

    /// Erro "Siri and Dictation are disabled".
    static func isDictationOff(_ error: Error) -> Bool {
        let ns = error as NSError
        let s = ns.localizedDescription.lowercased()
        return s.contains("dictation") || s.contains("ditado") || s.contains("siri")
            || (ns.domain == "kAFAssistantErrorDomain" && ns.code == 1700)
    }

    private func begin(_ p: Purpose, noSpeechTimeout: TimeInterval) {
        stop()
        guard let recognizer = recognizer, recognizer.isAvailable else {
            status = "Reconhecimento de voz indisponível agora (confira a internet e o Ditado do iPhone)."
            if p == .command {
                if fallbackAvailable {
                    record(noSpeechTimeout: noSpeechTimeout)
                } else {
                    onError?("O reconhecimento de voz não está disponível agora. Confira a internet e o Ditado do iPhone.")
                }
            } else {
                scheduleWakeRetry(after: 10)
            }
            return
        }
        do {
            try AudioSessionHelper.activate()
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.addsPunctuation = true
            req.contextualStrings = contextual
            if recognizer.supportsOnDeviceRecognition {
                req.requiresOnDeviceRecognition = true
            }
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                if p == .command { onError?("O microfone não está disponível.") } else { scheduleWakeRetry(after: 3) }
                return
            }
            let tap = audioTap
            let pre = preroll
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, when in
                req.append(buffer)
                tap?(buffer, when)
                pre.add(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()

            request = req
            purpose = p
            fromWake = false
            session += 1
            let my = session
            text = ""
            partial = ""
            isListening = p == .command
            isWaiting = p == .wake
            status = p == .wake
                ? (recognizer.supportsOnDeviceRecognition ? "Esperando a frase (reconhecimento no iPhone)" : "Esperando a frase (reconhecimento pela internet)")
                : "Ouvindo um pedido"

            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                DispatchQueue.main.async {
                    self?.handle(result: result, error: error, session: my)
                }
            }

            if p == .command {
                armNoSpeech(noSpeechTimeout)
            } else {
                // Recomeça de tempos em tempos para o texto não crescer sem fim.
                let limit: TimeInterval = recognizer.supportsOnDeviceRecognition ? 120 : 50
                recycleTimer = Timer.scheduledTimer(withTimeInterval: limit, repeats: false) { [weak self] _ in
                    guard let self = self, self.session == my, self.purpose == .wake else { return }
                    self.startWake()
                }
            }
        } catch {
            stop()
            if p == .command {
                onError?("Não consegui abrir o microfone.")
            } else {
                scheduleWakeRetry(after: 3)
            }
        }
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?, session my: Int) {
        guard session == my else { return }
        if let r = result {
            if dictationOff { dictationOff = false }
            let full = r.bestTranscription.formattedString
            switch purpose {
            case .wake:
                wakeErrors = 0
                heard = String(full.suffix(80))
                if let rest = WakeWord.remainder(in: full, names: wakeNames) {
                    // Ouviu "Ok Looi": passa a ouvir o pedido na mesma gravação.
                    purpose = .command
                    fromWake = true
                    wakeWordCount = (WakeWord.wakeIndex(in: full, names: wakeNames) ?? -1) + 1
                    recycleTimer?.invalidate()
                    isWaiting = false
                    isListening = true
                    text = rest
                    partial = rest
                    status = "Ouvi a frase de ativação!"
                    let before = session
                    onWake?()
                    // A conversa ao vivo pode ter assumido o microfone.
                    guard session == before else { return }
                    if rest.isEmpty { armNoSpeech(7) } else { armSilence() }
                } else if r.isFinal || full.count > 250 {
                    startWake()
                }
            case .command:
                var t = full
                if fromWake {
                    t = WakeWord.remainder(in: full, names: wakeNames) ?? WakeWord.after(full, words: wakeWordCount)
                }
                if t != text {
                    text = t
                    partial = t
                    if !t.isEmpty {
                        noSpeechTimer?.invalidate()
                        armSilence()
                    }
                }
                if r.isFinal { finish() }
            case .record:
                break
            }
        } else if let e = error, Listener.isDictationOff(e) {
            let wasOff = dictationOff
            dictationOff = true
            status = "O Ditado do iPhone está desligado, por isso o \"Hey Looi\" não funciona. " + Listener.dictationHelp
            if !wasOff { onDictationOff?() }
            switch purpose {
            case .wake:
                scheduleWakeRetry(after: 30)
            case .command:
                if text.isEmpty && fallbackAvailable {
                    record(noSpeechTimeout: 7)
                } else if text.isEmpty {
                    stop()
                    onError?("Não consigo te ouvir porque o Ditado do iPhone está desligado. Ative em Ajustes, Geral, Teclado, Ativar Ditado.")
                } else {
                    finish()
                }
            case .record:
                break
            }
        } else if error != nil {
            switch purpose {
            case .wake:
                wakeErrors += 1
                if let e = error { status = "Erro no reconhecimento: \(e.localizedDescription)" }
                scheduleWakeRetry(after: wakeErrors > 3 ? 5 : 0.5)
            case .command:
                if text.isEmpty {
                    stop()
                    onNothing?()
                } else {
                    finish()
                }
            case .record:
                break
            }
        }
    }

    // MARK: Gravação de reserva (a IA transcreve)

    /// Grava até você parar de falar e entrega o áudio em WAV (16 kHz) por onAudio.
    func record(noSpeechTimeout: TimeInterval) {
        stop()
        do {
            try AudioSessionHelper.activate()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                onError?("O microfone não está disponível.")
                return
            }
            session += 1
            let my = session
            let state = RecordState(rate: format.sampleRate, noSpeech: max(3, noSpeechTimeout))
            let q = recordQueue
            let tap = audioTap
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, when in
                tap?(buffer, when)
                guard let ch = buffer.floatChannelData?[0] else { return }
                let samples = Array(UnsafeBufferPointer(start: ch, count: Int(buffer.frameLength)))
                q.async {
                    guard let outcome = state.add(samples) else { return }
                    DispatchQueue.main.async { self?.finishRecording(my, outcome) }
                }
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            purpose = .record
            fromWake = false
            text = ""
            partial = ""
            isWaiting = false
            isListening = true
            status = "Ouvindo um pedido (pela IA, porque o Ditado está desligado)"
        } catch {
            stop()
            onError?("Não consegui abrir o microfone.")
        }
    }

    private func finishRecording(_ my: Int, _ outcome: RecordState.Outcome) {
        guard session == my else { return }
        stop()
        switch outcome {
        case .audio(let wav): onAudio?(wav)
        case .silence: onNothing?()
        }
    }

    private func scheduleWakeRetry(after delay: TimeInterval) {
        stop()
        let my = session
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.session == my else { return }
            self.startWake()
        }
    }

    private func armNoSpeech(_ timeout: TimeInterval) {
        noSpeechTimer?.invalidate()
        let my = session
        noSpeechTimer = Timer.scheduledTimer(withTimeInterval: max(2, timeout), repeats: false) { [weak self] _ in
            guard let self = self, self.session == my, self.text.isEmpty else { return }
            self.stop()
            self.onNothing?()
        }
    }

    private func armSilence() {
        silenceTimer?.invalidate()
        let my = session
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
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
        recycleTimer?.invalidate()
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
        if isWaiting {
            isWaiting = false
            if status.hasPrefix("Esperando") { status = "Pausado (falando, pensando ou ouvindo)" }
        }
    }
}

/// Fala com a voz natural do Gemini (usa a sua chave) ou, se não der, com a voz do iPhone.
final class Voice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published private(set) var isSpeaking = false
    var onFinish: (() -> Void)?

    var voiceId = ""
    var rate: Float = 0.5
    var pitch: Float = 1.1
    var useGemini = true
    var geminiKey = ""
    var geminiVoice = "Puck"
    var ttsModel = Voice.defaultTTSModel
    /// Modo professor de inglês: fala inglês e português.
    var englishMode = false
    private(set) var lastEngine = ""
    /// Diagnóstico: qual voz falou por último e, se falhou, por quê.
    @Published private(set) var lastInfo = ""

    private let synth = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var player: AVAudioPlayer?
    private var token = 0
    private let http: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 60
        return URLSession(configuration: c)
    }()

    struct GeminiVoice: Identifiable {
        let name: String
        let label: String
        var id: String { name }
    }

    static let geminiVoices: [GeminiVoice] = [
        GeminiVoice(name: "Puck", label: "Puck (animado)"),
        GeminiVoice(name: "Achird", label: "Achird (amigável)"),
        GeminiVoice(name: "Aoede", label: "Aoede (leve)"),
        GeminiVoice(name: "Leda", label: "Leda (jovem)"),
        GeminiVoice(name: "Zephyr", label: "Zephyr (brilhante)"),
        GeminiVoice(name: "Kore", label: "Kore (firme)"),
        GeminiVoice(name: "Sulafat", label: "Sulafat (acolhedora)"),
        GeminiVoice(name: "Laomedeia", label: "Laomedeia (alegre)"),
        GeminiVoice(name: "Callirrhoe", label: "Callirrhoe (tranquila)"),
        GeminiVoice(name: "Fenrir", label: "Fenrir (empolgado)"),
        GeminiVoice(name: "Charon", label: "Charon (informativo)"),
        GeminiVoice(name: "Umbriel", label: "Umbriel (descontraído)"),
        GeminiVoice(name: "Sadachbia", label: "Sadachbia (animada)"),
        GeminiVoice(name: "Iapetus", label: "Iapetus (clara)"),
        GeminiVoice(name: "Despina", label: "Despina (suave)"),
        GeminiVoice(name: "Vindemiatrix", label: "Vindemiatrix (gentil)"),
        GeminiVoice(name: "Zubenelgenubi", label: "Zubenelgenubi (casual)")
    ]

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

    /// Volume da fala agora (0 a 1), para animar os olhos. -1 quando não dá para medir.
    var level: CGFloat {
        guard let p = player, p.isPlaying else { return -1 }
        p.updateMeters()
        let db = p.averagePower(forChannel: 0)
        return CGFloat(max(0, min(1, (db + 45) / 40)))
    }

    func speak(_ text: String) {
        stop()
        token += 1
        let my = token
        isSpeaking = true
        let key = geminiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard useGemini, !key.isEmpty else {
            lastInfo = useGemini ? "Voz do iPhone (falta a chave do Gemini)" : "Voz do iPhone (voz do Gemini desligada)"
            speakLocal(text)
            return
        }
        fetchGemini(text: text, key: key) { [weak self] audio in
            guard let self = self, self.token == my else { return }
            if let audio = audio, self.play(wavData: audio) {
                self.lastEngine = "Gemini"
                return
            }
            self.speakLocal(text)
        }
    }

    private func speakLocal(_ text: String) {
        try? AudioSessionHelper.activate()
        lastEngine = "iPhone"
        let u = AVSpeechUtterance(string: text)
        var voice: AVSpeechSynthesisVoice?
        if englishMode { voice = AVSpeechSynthesisVoice(language: "en-US") }
        if voice == nil && !voiceId.isEmpty { voice = AVSpeechSynthesisVoice(identifier: voiceId) }
        if voice == nil { voice = Voice.portugueseVoices().first(where: { $0.language == "pt-BR" }) }
        if voice == nil { voice = AVSpeechSynthesisVoice(language: "pt-BR") }
        u.voice = voice
        u.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, rate))
        u.pitchMultiplier = max(0.5, min(2.0, pitch))
        u.preUtteranceDelay = 0.05
        current = u
        isSpeaking = true
        synth.speak(u)
    }

    static let defaultTTSModel = "gemini-3.8-flash-lite-tts"

    /// Modelos antigos usam o formato de pedido antigo.
    static func isModern(_ m: String) -> Bool {
        !(m.contains("2.5") || m.contains("3.1-flash-tts") || m.contains("preview-tts"))
    }

    private var speechStyle: String {
        englishMode
            ? "friendly, cheerful teacher; very clear; calm pace; English with an American accent and Portuguese with a Brazilian accent"
            : "alegre, simpático e carismático, como um robozinho de estimação; voz bem clara e natural, ritmo tranquilo, sotaque brasileiro"
    }

    private func fetchGemini(text: String, key: String, done: @escaping (Data?) -> Void) {
        let chosen = ttsModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = chosen.isEmpty ? Voice.defaultTTSModel : chosen
        attemptTTS(text: text, key: key, model: model, modern: Voice.isModern(model), tries: 0, done: done)
    }

    /// 4.0: os dois modelos de voz têm cotas separadas; se um acabar, tenta o outro.
    static func otherTTS(_ model: String) -> String {
        model == defaultTTSModel ? "gemini-3.8-flash-tts" : defaultTTSModel
    }

    private func attemptTTS(text: String, key: String, model: String, modern: Bool, tries: Int, done: @escaping (Data?) -> Void) {
        if Quota.shared.isBlocked(model) {
            let other = Voice.otherTTS(model)
            if tries < 2 && !Quota.shared.isBlocked(other) {
                attemptTTS(text: text, key: key, model: other, modern: true, tries: tries + 1, done: done)
                return
            }
            DispatchQueue.main.async {
                self.lastInfo = "Voz do iPhone (a cota grátis da voz do Gemini acabou; volta às \(Quota.resetHour))"
                done(nil)
            }
            return
        }
        let m = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):generateContent") else {
            done(nil)
            return
        }
        var part: [String: Any]
        let voiceConfig: [String: Any]
        if modern {
            part = ["text": text, "speech_metadata": ["style": speechStyle]]
            voiceConfig = ["voice": geminiVoice]
        } else {
            let prefix = englishMode
                ? "Read aloud in a cheerful, friendly and very clear voice, at a calm pace. Say the English parts with an American accent and the Portuguese parts with a Brazilian accent"
                : "Fale em português do Brasil, com voz alegre, amigável e bem clara, num ritmo tranquilo"
            part = ["text": "\(prefix): \(text)"]
            voiceConfig = ["prebuiltVoiceConfig": ["voiceName": geminiVoice]]
        }
        let config: [String: Any] = ["responseModalities": ["AUDIO"], "speechConfig": ["voiceConfig": voiceConfig]]
        let body: [String: Any] = ["contents": [["role": "user", "parts": [part]]], "generationConfig": config]
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        // Textos longos (histórias, resumo do dia) demoram mais para virar áudio.
        r.timeoutInterval = min(45, 12 + Double(text.count) / 35)
        http.dataTask(with: r) { [weak self] data, response, error in
            guard let self = self else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any]
            if code == 200, let audio = Voice.extractAudio(json) {
                Quota.shared.used(model)
                DispatchQueue.main.async {
                    self.lastInfo = "Voz do Gemini (\(model))"
                    done(audio)
                }
                return
            }
            let msg = ((json?["error"] as? [String: Any])?["message"] as? String) ?? error?.localizedDescription ?? "sem áudio"
            let raw = String(data: data ?? Data(), encoding: .utf8) ?? ""
            if tries < 2 && code == 400 && !raw.lowercased().contains("quota") && !msg.lowercased().contains("not found") {
                self.attemptTTS(text: text, key: key, model: model, modern: !modern, tries: tries + 1, done: done)
                return
            }
            if code != 0 && Quota.shared.handle(model: model, code: code, body: raw) == .tryNext && tries < 2 {
                let other = Voice.otherTTS(model)
                if !Quota.shared.isBlocked(other) {
                    self.attemptTTS(text: text, key: key, model: other, modern: true, tries: tries + 1, done: done)
                    return
                }
            }
            Diag.log("Voz \(model): \(code == 0 ? "sem conexão" : "erro \(code)") \(msg.prefix(140))")
            let info = "Voz do iPhone (a do Gemini falhou: \(code == 0 ? "sem conexão" : "erro \(code)") \(msg))"
            DispatchQueue.main.async {
                self.lastInfo = info
                done(nil)
            }
        }.resume()
    }

    /// Pega o áudio da resposta. Os modelos novos já mandam WAV; os antigos mandam PCM puro.
    static func extractAudio(_ json: [String: Any]?) -> Data? {
        guard let cands = json?["candidates"] as? [[String: Any]],
              let content = cands.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else { return nil }
        for p in parts {
            guard let inline = (p["inlineData"] as? [String: Any]) ?? (p["inline_data"] as? [String: Any]),
                  let b64 = inline["data"] as? String,
                  let bytes = Data(base64Encoded: b64), !bytes.isEmpty else { continue }
            if bytes.count > 44 && bytes.prefix(4) == Data("RIFF".utf8) {
                if let (pcm, rate) = pcmFromWAV(bytes) { return wav(louder(pcm), rate: rate) }
                return bytes
            }
            let mime = (inline["mimeType"] as? String) ?? (inline["mime_type"] as? String) ?? ""
            var rate = 24000
            if let range = mime.range(of: "rate=") {
                rate = Int(mime[range.upperBound...].prefix { $0.isNumber }) ?? 24000
            }
            return wav(louder(bytes), rate: rate)
        }
        return nil
    }

    /// Tira o áudio PCM 16 bits de um WAV (se for 16 bits, mono).
    static func pcmFromWAV(_ d: Data) -> (Data, Int)? {
        let b = [UInt8](d)
        guard b.count > 44 else { return nil }
        func u32(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        var i = 12
        var rate = 24000
        var bits = 16
        var channels = 1
        while i + 8 <= b.count {
            let id = String(bytes: b[i..<(i + 4)], encoding: .ascii) ?? ""
            let size = u32(i + 4)
            if id == "fmt " && i + 24 <= b.count {
                channels = u16(i + 10)
                rate = u32(i + 12)
                bits = u16(i + 22)
            } else if id == "data" {
                guard bits == 16, channels == 1 else { return nil }
                let start = i + 8
                let end = min(b.count, start + size)
                return (Data(b[start..<end]), rate)
            }
            i += 8 + size + (size % 2)
        }
        return nil
    }

    /// Normaliza o volume da fala (pico perto do máximo, ganho até 4x).
    static func louder(_ pcm: Data) -> Data {
        let n = pcm.count / 2
        guard n > 0 else { return pcm }
        var samples = [Int16](repeating: 0, count: n)
        _ = samples.withUnsafeMutableBytes { pcm.copyBytes(to: $0) }
        var peak: Int32 = 1
        for s in samples { peak = max(peak, abs(Int32(Int16(littleEndian: s)))) }
        let g = min(4.0, 0.92 * 32767 / Double(peak))
        guard g > 1.05 else { return pcm }
        var out = Data(capacity: n * 2)
        for s in samples {
            let v = Double(Int16(littleEndian: s)) * g
            var o = Int16(max(-32767, min(32767, v))).littleEndian
            withUnsafeBytes(of: &o) { out.append(contentsOf: $0) }
        }
        return out
    }

    private func play(wavData: Data) -> Bool {
        try? AudioSessionHelper.activate()
        guard let p = try? AVAudioPlayer(data: wavData) else { return false }
        p.delegate = self
        p.isMeteringEnabled = true
        p.prepareToPlay()
        player = p
        isSpeaking = true
        return p.play()
    }

    static func wav(_ pcm: Data, rate: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8))
        u32(UInt32(36 + pcm.count))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8))
        u32(16)
        u16(1)
        u16(1)
        u32(UInt32(rate))
        u32(UInt32(rate * 2))
        u16(2)
        u16(16)
        d.append(contentsOf: Array("data".utf8))
        u32(UInt32(pcm.count))
        d.append(pcm)
        return d
    }

    func stop() {
        token += 1
        current = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        player?.stop()
        player = nil
        isSpeaking = false
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            guard p === self.player else { return }
            self.player = nil
            self.isSpeaking = false
            self.onFinish?()
        }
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

/// Junta o áudio gravado e percebe quando a pessoa parou de falar (fila própria).
final class RecordState {
    enum Outcome {
        case audio(Data)
        case silence
    }

    private let rate: Double
    private let noSpeech: Double
    private let step: Int
    private var pcm = Data()
    private var started = false
    private var silence = 0.0
    private var total = 0.0
    private var floor: Float = 0.01
    private var done = false

    init(rate: Double, noSpeech: Double) {
        self.rate = rate
        self.noSpeech = noSpeech
        step = max(1, Int((rate / 16000).rounded()))
    }

    /// Acrescenta um pedaço de áudio. Devolve o resultado quando a gravação terminou.
    func add(_ s: [Float]) -> Outcome? {
        guard !done, !s.isEmpty else { return nil }
        var sum: Float = 0
        for v in s { sum += v * v }
        let rms = sqrt(sum / Float(s.count))
        let dur = Double(s.count) / rate
        total += dur
        let threshold = max(0.012, floor * 3.2)
        if rms > threshold {
            started = true
            silence = 0
        } else if started {
            silence += dur
        } else {
            floor = floor * 0.9 + rms * 0.1
        }
        // Reduz para 16 kHz (média de cada grupo de amostras).
        var i = 0
        while i + step <= s.count {
            var acc: Float = 0
            for k in 0..<step { acc += s[i + k] }
            let v = max(-1, min(1, acc / Float(step)))
            var sample = Int16(v * 32767).littleEndian
            withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
            i += step
        }
        if started && silence >= 1.1 {
            done = true
            return .audio(Voice.wav(pcm, rate: Int(rate) / step))
        }
        if total >= 12 {
            done = true
            return started ? .audio(Voice.wav(pcm, rate: Int(rate) / step)) : .silence
        }
        if !started && total >= noSpeech {
            done = true
            return .silence
        }
        return nil
    }
}

/// Guarda os últimos segundos do microfone em 16 kHz / 16 bits (seguro entre filas).
final class PrerollBuffer {
    private let lock = NSLock()
    private var data = Data()
    private let capacity = 16000 * 2 * 4

    func add(_ buffer: AVAudioPCMBuffer) {
        guard let ch = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        guard n > 0, rate > 0 else { return }
        let step = max(1, Int((rate / 16000).rounded()))
        var out = Data(capacity: n / step * 2 + 2)
        var i = 0
        while i + step <= n {
            var acc: Float = 0
            for k in 0..<step { acc += ch[i + k] }
            var v = Int16(max(-1, min(1, acc / Float(step))) * 32767).littleEndian
            withUnsafeBytes(of: &v) { out.append(contentsOf: $0) }
            i += step
        }
        lock.lock()
        data.append(out)
        if data.count > capacity { data.removeFirst(data.count - capacity) }
        lock.unlock()
    }

    /// Entrega os últimos `seconds` segundos e limpa.
    func take(seconds: Double) -> Data {
        lock.lock()
        defer {
            data.removeAll()
            lock.unlock()
        }
        let bytes = min(data.count, Int(seconds * 16000) * 2)
        return Data(data.suffix(bytes))
    }
}
