import Foundation
import AVFoundation

/// Conversa ao vivo com o Gemini (Live API): a IA ouve a sua voz direto e responde falando,
/// em tempo real, e você pode interromper. Usa a sua chave do Gemini.
final class LiveSession: NSObject, URLSessionWebSocketDelegate {
    enum Event {
        case ready
        case userText(String)
        case modelText(String)
        case speaking(Bool)
        case turnComplete
        case interrupted
        case toolCall(id: String, name: String, args: [String: Any])
        case closed(error: String?)
    }

    var onEvent: ((Event) -> Void)?

    private let key: String
    private var models: [String]
    private let system: String
    private let voice: String
    private let tools: [[String: Any]]

    private var urlSession: URLSession?
    private let wsLock = NSLock()
    private var _ws: URLSessionWebSocketTask?
    /// A conexão é usada por várias filas (microfone e principal): protegida por trava.
    private var ws: URLSessionWebSocketTask? {
        get {
            wsLock.lock()
            defer { wsLock.unlock() }
            return _ws
        }
        set {
            wsLock.lock()
            _ws = newValue
            wsLock.unlock()
        }
    }
    private var attempt = 0
    private var variant = 0
    private(set) var isReady = false
    private var closed = false
    private var closeReason: String?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private let sendQueue = DispatchQueue(label: "looi.live.send")
    private var pending: [Data] = []
    private var preroll: Data?
    private var engineRunning = false
    private(set) var echoCancel = false
    private var pendingBuffers = 0
    private var generation = 0
    private var turnDone = false
    private(set) var playing = false
    private var mutedUntil = Date.distantPast
    private var outLevel: Float = 0
    private var lastOutLevelAt = Date.distantPast
    private var userText = ""
    private var modelText = ""

    init(key: String, models: [String], system: String, voice: String, tools: [[String: Any]]) {
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.models = models
        self.system = system
        self.voice = voice
        self.tools = tools
        super.init()
    }

    /// Volume da fala da IA agora (0 a 1), para animar os olhos. -1 se não estiver falando.
    var level: CGFloat {
        guard playing, Date().timeIntervalSince(lastOutLevelAt) < 0.3 else { return -1 }
        return CGFloat(max(0, min(1, (20 * log10(max(outLevel, 0.0001)) + 45) / 40)))
    }

    // MARK: Início e fim

    private var connecting = false
    private var audioPrepared = false
    private(set) var activated = false

    /// Só abre a conexão (fica pronta esperando o "Hey Looi").
    func connectOnly() {
        guard !connecting else { return }
        connecting = true
        connect()
    }

    /// Prepara o microfone com cancelamento de eco (pode ser chamado antes de soltar o outro microfone).
    func prepareAudio() {
        guard !audioPrepared, !closed else { return }
        audioPrepared = true
        setupAudio()
    }

    /// Começa a conversa: liga microfone e alto-falante e manda o áudio guardado.
    /// preroll: últimos segundos (16 kHz, 16 bits) com o "Hey Looi" e o começo do pedido.
    func activate(preroll: Data?) {
        guard !closed else { return }
        activated = true
        let ready = isReady
        // O áudio guardado vai antes do microfone ao vivo (mesma fila, em ordem).
        sendQueue.async {
            self.preroll = preroll
            if ready { self.flushNow() }
        }
        prepareAudio()
        startEngine()
        if !connecting {
            connecting = true
            connect()
        }
    }

    func start(preroll: Data?) {
        activate(preroll: preroll)
    }

    func stop() {
        guard !closed else { return }
        closed = true
        ws?.cancel(with: .normalClosure, reason: nil)
        ws = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        stopAudio()
    }

    private func finish(_ error: String?) {
        guard !closed else { return }
        stop()
        let e = error
        DispatchQueue.main.async { self.onEvent?(.closed(error: e)) }
    }

    // MARK: Conexão

    static let variants = 4

    /// Ordem das tentativas: começa pela combinação que funcionou da última vez.
    private func plan(_ n: Int) -> (model: String, variant: Int) {
        var list: [(String, Int)] = []
        let d = UserDefaults.standard
        if let m = d.string(forKey: "live.okModel"), models.contains(m) {
            list.append((m, d.integer(forKey: "live.okVariant")))
        }
        for m in models {
            for v in 0..<LiveSession.variants where !list.contains(where: { $0.0 == m && $0.1 == v }) {
                list.append((m, v))
            }
        }
        let p = list[min(n, list.count - 1)]
        return (p.0, p.1)
    }

    private var totalPlans: Int { models.count * LiveSession.variants }
    private var currentModel = ""
    private(set) var failures: [String] = []

    /// Como conectou (para mostrar nos Ajustes).
    var connectedInfo: String {
        let kind = ["completo", "completo (formato novo)", "simplificado", "básico (sem funções)"][min(variant, 3)]
        return "\(currentModel), modo \(kind)"
    }

    private func connect() {
        guard !closed else { return }
        let p = plan(attempt)
        let model = p.model
        currentModel = model
        variant = p.variant
        let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        guard let url = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=\(k)") else {
            finish("Endereço inválido")
            return
        }
        let cfg = URLSessionConfiguration.default
        // A conexão fica parada esperando o "Hey Looi": não pode cair por inatividade.
        cfg.timeoutIntervalForRequest = 3600
        cfg.timeoutIntervalForResource = 24 * 3600
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        urlSession = s
        let task = s.webSocketTask(with: url)
        task.maximumMessageSize = 16 * 1024 * 1024
        ws = task
        closeReason = nil
        task.resume()
        send(setupMessage(model: model, variant: variant))
        receive(task)
        let myAttempt = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self = self, !self.closed, !self.isReady, self.attempt == myAttempt else { return }
            self.retryOrFail("O Gemini Live demorou para responder.")
        }
    }

    private func retryOrFail(_ reason: String) {
        guard !closed, !isReady else { return }
        failures.append("\(currentModel) v\(variant): \(reason)")
        ws?.cancel(with: .normalClosure, reason: nil)
        ws = nil
        urlSession?.invalidateAndCancel()
        urlSession = nil
        attempt += 1
        if attempt < totalPlans {
            connect()
        } else {
            // Mostra o primeiro motivo (o mais completo) e o último.
            let first = failures.first ?? reason
            finish(failures.count > 1 && first != reason ? "\(first) | último: \(reason)" : reason)
        }
    }

    /// Variantes do pedido inicial, da mais completa para a mais simples:
    /// 0 = completo (generationConfig), 1 = completo no formato novo (campos direto no setup),
    /// 2 = simplificado (só funções do robô, sem pesquisa, voz e ajuste de pausa), 3 = básico (só conversa).
    private func setupMessage(model: String, variant: Int) -> [String: Any] {
        var setup: [String: Any] = ["model": "models/\(model)"]
        let speech: [String: Any] = ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": voice]]]
        switch variant {
        case 0:
            setup["generationConfig"] = ["responseModalities": ["AUDIO"], "speechConfig": speech]
        case 1:
            setup["responseModalities"] = ["AUDIO"]
            setup["speechConfig"] = speech
        default:
            setup["responseModalities"] = ["AUDIO"]
        }
        var text = system
        if variant == 3 { text += "\n(Nesta conversa você não tem funções: só converse, sem dizer que vai usar funções.)" }
        setup["systemInstruction"] = ["parts": [["text": text]]]
        if variant <= 1 && !tools.isEmpty {
            setup["tools"] = tools
        } else if variant == 2 {
            let onlyFunctions = tools.filter { $0["functionDeclarations"] != nil }
            if !onlyFunctions.isEmpty { setup["tools"] = onlyFunctions }
        }
        if variant <= 2 {
            setup["inputAudioTranscription"] = [String: Any]()
            setup["outputAudioTranscription"] = [String: Any]()
        }
        if variant <= 1 {
            setup["realtimeInputConfig"] = [
                "automaticActivityDetection": [
                    "silenceDurationMs": 500,
                    "prefixPaddingMs": 200
                ]
            ]
        }
        return ["setup": setup]
    }

    private func send(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return }
        ws?.send(.string(text)) { _ in }
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self = self, task === self.ws else { return }
            switch result {
            case .failure(let e):
                // Espera um instante: o motivo real (mandado pelo Google) chega junto do fechamento.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    let reason = self.closeText(task) ?? self.closeReason ?? self.httpText(task) ?? e.localizedDescription
                    if self.isReady {
                        self.finish(self.closeText(task) ?? self.closeReason)
                    } else {
                        self.retryOrFail(reason)
                    }
                }
            case .success(let msg):
                var data: Data?
                switch msg {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: data = nil
                }
                if let d = data, let json = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                    DispatchQueue.main.async { self.handle(json) }
                }
                self.receive(task)
            }
        }
    }

    /// Motivo que o servidor mandou ao fechar.
    private func closeText(_ task: URLSessionWebSocketTask) -> String? {
        guard task.closeCode != .invalid else { return nil }
        if let r = task.closeReason, let s = String(data: r, encoding: .utf8), !s.isEmpty {
            return "Gemini: \(s) (código \(task.closeCode.rawValue))"
        }
        return "Gemini fechou a conexão (código \(task.closeCode.rawValue))"
    }

    /// Resposta HTTP quando o servidor recusou a conexão.
    private func httpText(_ task: URLSessionWebSocketTask) -> String? {
        guard let h = task.response as? HTTPURLResponse, h.statusCode != 101 else { return nil }
        switch h.statusCode {
        case 400: return "Gemini recusou o pedido (HTTP 400)"
        case 401, 403: return "A chave do Gemini não tem acesso à conversa ao vivo (HTTP \(h.statusCode))"
        case 404: return "Endereço da conversa ao vivo não encontrado (HTTP 404)"
        case 429: return "Limite de uso do Gemini atingido (HTTP 429)"
        default: return "Gemini respondeu HTTP \(h.statusCode)"
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        if let r = reason, let s = String(data: r, encoding: .utf8), !s.isEmpty {
            closeReason = "Gemini Live: \(s) (código \(closeCode.rawValue))"
        } else {
            closeReason = "Gemini Live fechou a conexão (código \(closeCode.rawValue))"
        }
    }

    // MARK: Mensagens do servidor (fila principal)

    private func handle(_ json: [String: Any]) {
        guard !closed else { return }
        if json["setupComplete"] != nil {
            isReady = true
            UserDefaults.standard.set(currentModel, forKey: "live.okModel")
            UserDefaults.standard.set(variant, forKey: "live.okVariant")
            if activated { flushPending() }
            onEvent?(.ready)
            return
        }
        if let sc = json["serverContent"] as? [String: Any] {
            if (sc["interrupted"] as? Bool) == true {
                interruptPlayback()
                onEvent?(.interrupted)
            }
            if let t = (sc["inputTranscription"] as? [String: Any])?["text"] as? String, !t.isEmpty {
                userText += t
                onEvent?(.userText(userText))
            }
            if let turn = sc["modelTurn"] as? [String: Any], let parts = turn["parts"] as? [[String: Any]] {
                for p in parts {
                    if let inline = (p["inlineData"] as? [String: Any]) ?? (p["inline_data"] as? [String: Any]),
                       let b64 = inline["data"] as? String, let bytes = Data(base64Encoded: b64) {
                        let mime = (inline["mimeType"] as? String) ?? (inline["mime_type"] as? String) ?? ""
                        playPCM(bytes, rate: LiveSession.rate(in: mime))
                    }
                }
            }
            if let t = (sc["outputTranscription"] as? [String: Any])?["text"] as? String, !t.isEmpty {
                modelText += t
                onEvent?(.modelText(modelText))
            }
            if (sc["turnComplete"] as? Bool) == true {
                turnDone = true
                userText = ""
                modelText = ""
                onEvent?(.turnComplete)
                checkDrained()
            }
        }
        if let tc = json["toolCall"] as? [String: Any], let calls = tc["functionCalls"] as? [[String: Any]] {
            for c in calls {
                let id = Brain.text(c["id"])
                let name = (c["name"] as? String) ?? ""
                let args = (c["args"] as? [String: Any]) ?? [:]
                onEvent?(.toolCall(id: id, name: name, args: args))
            }
        }
        if json["goAway"] != nil {
            finish(nil)
        }
    }

    static func rate(in mime: String) -> Double {
        if let r = mime.range(of: "rate=") {
            return Double(mime[r.upperBound...].prefix { $0.isNumber }) ?? 24000
        }
        return 24000
    }

    /// Responde a uma chamada de função do robô.
    func respond(id: String, name: String, result: [String: Any]) {
        send(["toolResponse": ["functionResponses": [["id": id, "name": name, "response": result]]]])
    }

    /// Manda uma foto da câmera para a IA ver.
    func sendImage(_ jpeg: Data) {
        send(["realtimeInput": ["video": ["data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"]]])
    }

    func sendText(_ text: String) {
        send(["realtimeInput": ["text": text]])
    }

    // MARK: Microfone

    private func setupAudio() {
        do {
            try AudioSessionHelper.activate()
            let input = engine.inputNode
            // Cancelamento de eco: a IA não ouve a própria voz e você pode interromper.
            do {
                try input.setVoiceProcessingEnabled(true)
                echoCancel = true
                if #available(iOS 17.0, *) {
                    input.voiceProcessingOtherAudioDuckingConfiguration =
                        AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                }
            } catch {
                echoCancel = false
            }
            let inFormat = input.outputFormat(forBus: 0)
            guard inFormat.sampleRate > 0, inFormat.channelCount > 0,
                  let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
                  let converter = AVAudioConverter(from: inFormat, to: target) else {
                finish("Microfone indisponível")
                return
            }
            input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
                let ratio = 16000 / inFormat.sampleRate
                let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
                guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
                var fed = false
                var err: NSError?
                converter.convert(to: out, error: &err) { _, status in
                    if fed {
                        status.pointee = .noDataNow
                        return nil
                    }
                    fed = true
                    status.pointee = .haveData
                    return buffer
                }
                guard out.frameLength > 0, let ch = out.int16ChannelData?[0] else { return }
                let data = Data(bytes: ch, count: Int(out.frameLength) * 2)
                self?.micChunk(data)
            }
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: outFormat)
            engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                guard let ch = buffer.floatChannelData?[0] else { return }
                let n = Int(buffer.frameLength)
                guard n > 0 else { return }
                var sum: Float = 0
                for i in 0..<n { sum += ch[i] * ch[i] }
                let rms = sqrt(sum / Float(n))
                DispatchQueue.main.async {
                    self?.outLevel = rms
                    self?.lastOutLevelAt = Date()
                }
            }
            engine.prepare()
        } catch {
            finish("Não consegui abrir o microfone: \(error.localizedDescription)")
        }
    }

    private func startEngine() {
        guard !engineRunning, !closed else { return }
        do {
            try engine.start()
            player.volume = 1
            engine.mainMixerNode.outputVolume = 1
            // Com cancelamento de eco o iPhone usa o volume de "ligação": força o alto-falante.
            try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
            player.play()
            engineRunning = true
        } catch {
            finish("Não consegui abrir o microfone: \(error.localizedDescription)")
        }
    }

    private func stopAudio() {
        guard audioPrepared else { return }
        audioPrepared = false
        if engineRunning {
            engineRunning = false
            player.stop()
            engine.stop()
        }
        engine.inputNode.removeTap(onBus: 0)
        engine.mainMixerNode.removeTap(onBus: 0)
        if echoCancel { try? engine.inputNode.setVoiceProcessingEnabled(false) }
        playing = false
    }

    private func micChunk(_ data: Data) {
        sendQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.isReady {
                self.pending.append(data)
                if self.pending.count > 120 { self.pending.removeFirst(self.pending.count - 120) }
                return
            }
            // Sem cancelamento de eco, não manda o microfone enquanto a IA fala (senão ela se ouve).
            if !self.echoCancel && Date() < self.mutedUntil { return }
            self.sendAudio(data)
        }
    }

    private func sendAudio(_ data: Data) {
        send(["realtimeInput": ["audio": ["data": data.base64EncodedString(), "mimeType": "audio/pcm;rate=16000"]]])
    }

    private func flushPending() {
        sendQueue.async { [weak self] in self?.flushNow() }
    }

    /// Só na fila de envio.
    private func flushNow() {
        do {
            if let pre = self.preroll, !pre.isEmpty {
                // Em pedaços de ~100 ms.
                var i = 0
                while i < pre.count {
                    let end = min(pre.count, i + 3200)
                    self.sendAudio(pre.subdata(in: i..<end))
                    i = end
                }
            }
            self.preroll = nil
            for d in self.pending { self.sendAudio(d) }
            self.pending.removeAll()
        }
    }

    // MARK: Voz da IA

    private func playPCM(_ bytes: Data, rate: Double) {
        guard engineRunning else { return }
        let inCount = bytes.count / 2
        guard inCount > 0 else { return }
        var samples = [Float](repeating: 0, count: inCount)
        bytes.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Int16.self)
            for i in 0..<inCount { samples[i] = Float(Int16(littleEndian: p[i])) / 32768 }
        }
        // O tocador está em 24 kHz; reamostra se vier em outra taxa.
        if abs(rate - 24000) > 1 {
            let outCount = Int(Double(inCount) * 24000 / rate)
            var res = [Float](repeating: 0, count: max(1, outCount))
            for i in 0..<res.count {
                let src = Double(i) * rate / 24000
                let a = Int(src)
                let b = min(inCount - 1, a + 1)
                let f = Float(src - Double(a))
                res[i] = samples[min(a, inCount - 1)] * (1 - f) + samples[b] * f
            }
            samples = res
        }
        guard let buf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buf.floatChannelData?[0] else { return }
        buf.frameLength = AVAudioFrameCount(samples.count)
        // Mais volume (com limitador suave para não distorcer).
        let g = gain
        for i in 0..<samples.count { ch[i] = LiveSession.limit(samples[i] * g) }
        if !playing {
            playing = true
            turnDone = false
            onEvent?(.speaking(true))
        }
        pendingBuffers += 1
        let gen = generation
        let seconds = Double(samples.count) / 24000
        sendQueue.async { [weak self] in
            guard let self = self else { return }
            self.mutedUntil = max(self.mutedUntil, Date()).addingTimeInterval(seconds)
        }
        player.scheduleBuffer(buf) { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, gen == self.generation else { return }
                self.pendingBuffers = max(0, self.pendingBuffers - 1)
                self.checkDrained()
            }
        }
        if !player.isPlaying { player.play() }
    }

    private func checkDrained() {
        guard playing, turnDone, pendingBuffers == 0 else { return }
        playing = false
        sendQueue.async { [weak self] in self?.mutedUntil = Date().addingTimeInterval(0.25) }
        onEvent?(.speaking(false))
    }

    /// Ganho da voz ao vivo (o cancelamento de eco deixa a voz mais baixa).
    var gain: Float { echoCancel ? 2.6 : 1.6 }

    static func limit(_ x: Float) -> Float {
        let a = abs(x)
        if a <= 0.8 { return x }
        let y = 0.8 + (1 - exp(-(a - 0.8) * 5)) * 0.19
        return x < 0 ? -y : y
    }

    /// Para a voz na hora (você interrompeu ou tocou na tela).
    func interruptPlayback() {
        generation += 1
        pendingBuffers = 0
        player.stop()
        player.play()
        sendQueue.async { [weak self] in self?.mutedUntil = Date() }
        if playing {
            playing = false
            onEvent?(.speaking(false))
        }
    }
}
