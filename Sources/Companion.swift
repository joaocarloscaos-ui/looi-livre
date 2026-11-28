import Foundation
import Combine
import UIKit
import Photos
import AVFoundation

/// Modo foco (Pomodoro): concentração ou pausa, até quando.
struct FocusState: Equatable {
    var resting: Bool
    var ends: Date
}

/// Garante que só uma de duas respostas concorrentes seja usada (foto da câmera ou tempo esgotado).
final class OnceFlag {
    private var used = false
    func take() -> Bool {
        if used { return false }
        used = true
        return true
    }
}

/// Conta tarefas paralelas e junta os problemas (tudo na fila principal).
final class TaskCounter {
    var pending = 0
    var problems: [String] = []
}

/// Junta tudo: rosto, corpo (Bluetooth), ouvido, voz, câmera e IA.
final class Companion: ObservableObject {
    let settings: AppSettings
    let robot = LooiRobot()
    let face = Face()
    let listener = Listener()
    let voice = Voice()
    let tracker = FaceTracker()
    let reminders = Reminders()
    let sfx = SoundFX()
    let agenda = Agenda()
    let lists = Lists()
    let pet = Pet()
    let sound = SoundSense()
    let home = SmartLife()
    let gallery = Gallery()
    private let brain = Brain()
    private var lastOKSign = Date.distantPast
    private var warnedDictation = false
    // Conversa ao vivo
    private var live: LiveSession?
    private var liveIdleWork: DispatchWorkItem?
    private var liveAfter: [() -> Void] = []
    private var liveFailed = false {
        didSet { if liveFailed && !oldValue { liveFailedAt = Date() } }
    }
    private var liveFailedAt = Date.distantPast
    private var lastListenerComplaint = Date.distantPast
    private var liveUser = ""
    private var liveModelText = ""
    @Published private(set) var liveActive = false
    @Published private(set) var liveStatus = ""
    /// Conexão ao vivo já aberta, esperando o "Hey Looi".
    private var warmLive: LiveSession?
    private var warmCreatedAt = Date.distantPast
    private var warmFailures = 0
    private var lastWarmCheck = Date.distantPast
    private var warmBackoff: TimeInterval = 0
    private var nextWarmAt = Date.distantPast
    @Published private(set) var liveWarmReady = false
    // Treino do nome
    @Published private(set) var trainingActive = false
    @Published private(set) var trainingSamples: [String] = []
    @Published private(set) var trainingListening = false
    // Vida própria
    private var lastAutonomy = Date()
    private var autonomyLines: [String] = []
    private var autonomyBusy = false
    private var labelSeen: [String: (first: Date, last: Date)] = [:]
    private var homeSyncWork: DispatchWorkItem?

    @Published private(set) var mode: BotMode = .idle
    @Published private(set) var caption = ""
    @Published private(set) var activeGame: GameModel?
    @Published private(set) var stayMode = false
    @Published private(set) var sceneLabels = ""
    @Published private(set) var focus: FocusState?
    @Published private(set) var guardOn = false
    @Published private(set) var englishMode = false
    @Published private(set) var rps: RPSGame?
    @Published private(set) var simon: SimonGame?
    @Published private(set) var photoCount: Int?
    @Published private(set) var photoFlash = false
    @Published private(set) var alarmRinging = false

    private var history: [ChatTurn] = []
    private var conversation = false
    private var listenAfterSpeech = false
    private var afterSpeech: (() -> Void)?
    private var lastUserText = ""
    private var lastActivity = Date()
    private var lastFaceSeen = Date.distantPast
    private var faceVisible = false
    private var lastGreeting = Date.distantPast
    private var lastFollow = Date.distantPast
    private var lastReaction = Date.distantPast
    private var lastGameLine = Date.distantPast
    private var drinkHits: [Date] = []
    private var foodHits: [Date] = []
    private var lastToast = Date.distantPast
    private var lastMeal = Date.distantPast
    private var taps: [(date: Date, near: Bool)] = []
    private var tapWork: DispatchWorkItem?
    private var nextIdleMove = Date().addingTimeInterval(40)
    private var idleTimer: Timer?
    private var bag = Set<AnyCancellable>()
    private var permissionsOK = false
    private var trackerOn = false
    private var wakeOn = false
    private var appActive = true
    private var stickyCaption = false
    private var started = false

    // 3.0
    private var guardArmedAt = Date.distantFuture
    private var lastGuardPhoto = Date.distantPast
    private var lastGuardSound = Date.distantPast
    private var smileStreak = 0
    private var lastSmileMirror = Date.distantPast
    private var lastSmileLine = Date.distantPast
    private var seriousSince: Date?
    private var lastAskOK = Date.distantPast
    private var wrist: [(date: Date, x: CGFloat)] = []
    private var handShape: HandShape?
    private var handSince = Date()
    private var lastWave = Date.distantPast
    private var lastPalm = Date.distantPast
    private var lastThumb = Date.distantPast
    private var lastFist = Date.distantPast
    private var soundHits: [SoundSense.Kind: [Date]] = [:]
    private var soundCooldown: [SoundSense.Kind: Date] = [:]
    private var lastSoundReaction = Date.distantPast
    private var lastLoud = Date.distantPast
    private var lastSpeechEnd = Date.distantPast
    private var alarmTimer: Timer?
    private var alarmStart = Date()
    private var alarmBeats = 0
    private var lastNeedy = Date()
    private var lastMinute = Date()
    private var lastPull = Date.distantPast
    private var lastListsPush = Date.distantPast
    private var numberGame: (target: Int, tries: Int)?
    private var sleepOnReturn = false
    private var cameraBorrowed = false
    private var briefingPending = false

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: Início

    func start() {
        guard !started else { return }
        started = true

        robot.onEvent = { [weak self] e in self?.robotEvent(e) }
        listener.onFinal = { [weak self] t in self?.heard(t) }
        listener.onNothing = { [weak self] in self?.nothingHeard() }
        listener.onError = { [weak self] m in self?.listenerProblem(m) }
        voice.onFinish = { [weak self] in self?.finishedSpeaking() }
        tracker.onFace = { [weak self] p in self?.faceUpdate(p) }
        listener.onWake = { [weak self] in self?.wakeHeard() }
        listener.onAudio = { [weak self] wav in self?.transcribeAndHear(wav) }
        listener.onDictationOff = { [weak self] in self?.dictationWarning() }
        face.levelProvider = { [weak self] in
            guard let self = self else { return -1 }
            if let l = self.live, l.playing { return l.level }
            return self.voice.level
        }
        tracker.onScene = { [weak self] labels in self?.sceneUpdate(labels) }
        tracker.onHand = { [weak self] h in self?.handUpdate(h) }
        tracker.onSmile = { [weak self] smiling in self?.smileUpdate(smiling) }
        sound.onSound = { [weak self] id, conf in self?.soundHeard(id, conf) }
        sound.onLoud = { [weak self] in self?.loudHeard() }
        let ears = sound
        listener.audioTap = { buffer, when in ears.feed(buffer, at: when) }

        applySettings()
        settings.objectWillChange
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.applySettings() }
            }
            .store(in: &bag)

        robot.connect()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.idleTick() }
        face.show(.happy, for: 2)
        refreshAgenda(force: true)
        pullLists()
        updateTheme()
        if home.ready && Date().timeIntervalSince(home.lastSync) > 6 * 3600 {
            home.sync()
        }
    }

    func sceneActive(_ active: Bool) {
        guard started else { return }
        if active {
            appActive = true
            robot.connect()
            if trackerOn || guardOn { tracker.start() }
            lastActivity = Date()
            refreshAgenda(force: true)
            if sleepOnReturn {
                sleepOnReturn = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.goToSleep() }
            }
            resumeWake()
        } else {
            appActive = false
            stopAlarm(byUser: false, quiet: true)
            endLive()
            dropWarmLive()
            listener.stop()
            voice.stop()
            robot.stop()
            tracker.stop()
            conversation = false
            setMode(.idle)
        }
    }

    private func applySettings() {
        face.color = settings.eyeColor.rgb
        face.mirror = settings.mirrorGaze
        robot.maxSpeed = Int(settings.maxSpeed)
        robot.cmPerSecAt30 = settings.cmPerSec
        robot.headCenter = Int(settings.headCenter)
        robot.handshakeMode = settings.handshakeMode
        voice.voiceId = settings.voiceId
        voice.rate = Float(settings.voiceRate)
        voice.pitch = Float(settings.voicePitch)
        sfx.enabled = settings.soundEffects
        tracker.setClassify(settings.foodReactions)
        tracker.setHands(settings.handGestures || rps != nil)
        tracker.setSmile(settings.smileMirror)
        sound.setEnabled(settings.soundReactions || guardOn)
        listener.fallbackAvailable = !settings.geminiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var learned = Set(settings.wakeVariants.map { WakeWord.normalize($0) }.filter { $0.count >= 2 })
        let custom = WakeWord.normalize(settings.robotName)
        if custom.count >= 3 && custom != "looi" { learned.insert(custom) }
        WakeWord.learned = learned
        updateTheme()
        if home.key != settings.tuyaKey {
            home.key = settings.tuyaKey
            homeSyncWork?.cancel()
            if home.ready && home.devices.isEmpty {
                let work = DispatchWorkItem { [weak self] in self?.home.sync() }
                homeSyncWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
            }
        }
        voice.useGemini = settings.geminiVoiceOn
        voice.geminiKey = settings.geminiKey
        voice.geminiVoice = settings.geminiVoice
        voice.ttsModel = settings.ttsModel
        let name = settings.robotName.trimmingCharacters(in: .whitespaces)
        listener.wakeNames = WakeWord.names(for: name)
        listener.contextual = ["Hey Looi", "Ei Looi", "Ok Looi", "Looi"] + (name.isEmpty ? [] : ["Hey \(name)", "Ok \(name)", name])
        if settings.wakeWord != wakeOn {
            wakeOn = settings.wakeWord
            if wakeOn {
                ensurePermissions { [weak self] _ in self?.resumeWake() }
            } else {
                if listener.isWaiting { listener.stop() }
                listener.status = "Desligado nos ajustes"
            }
        }
        if settings.faceTracking != trackerOn {
            trackerOn = settings.faceTracking
            if trackerOn {
                tracker.start()
            } else {
                if !guardOn && rps == nil && !cameraBorrowed { tracker.stop() }
                face.look(nil)
            }
        }
    }

    private func setMode(_ m: BotMode) {
        mode = m
        face.mode = m
        updateDim()
        if m == .idle || m == .sleeping {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self = self, self.mode == m else { return }
                self.resumeWake()
            }
        }
    }

    // MARK: "Ok Looi"

    private func ensurePermissions(_ done: @escaping (Bool) -> Void) {
        if permissionsOK {
            done(true)
            return
        }
        Listener.requestPermissions { [weak self] speech, mic in
            guard let self = self else { return }
            self.listener.forceRecord = !speech
            let ok = mic && (speech || self.listener.fallbackAvailable)
            self.permissionsOK = ok
            if !mic {
                self.listener.status = "Sem permissão do microfone. Libere em Ajustes do iPhone > Looi Livre > Microfone."
            } else if !speech {
                self.listener.status = "Sem permissão de Reconhecimento de Fala: o \"Hey Looi\" não funciona. Libere em Ajustes do iPhone > Looi Livre."
            }
            done(ok)
        }
    }

    /// Volta a esperar a frase de ativação quando o robô está parado ou dormindo.
    private func resumeWake() {
        guard settings.wakeWord, permissionsOK, appActive, !listener.forceRecord, !trainingActive,
              mode == .idle || mode == .sleeping,
              !listener.isListening, !listener.isWaiting, !voice.isSpeaking else { return }
        listener.startWake()
    }

    private func wakeHeard() {
        lastActivity = Date()
        if activeGame != nil { activeGame = nil }
        if rps != nil || simon != nil { endMiniGames() }
        if mode == .sleeping && robot.isReady { robot.play(.center) }
        conversation = true
        stickyCaption = false
        caption = ""
        face.show(.surprised, for: 0.35)
        setMode(.listening)
        sfx.play(.tick, volume: 0.25)
        if liveAvailable {
            // Prepara o microfone ao vivo antes de soltar o atual (não perde nenhum pedaço da frase),
            // e manda o áudio desde o "Hey Looi".
            let session = takeLiveSession()
            session.prepareAudio()
            let pre = listener.preroll.take(seconds: 3.0)
            listener.stop()
            beginLive(session, preroll: pre)
        }
    }

    // MARK: Interação

    /// Toque na tela: começa/para de ouvir, interrompe a fala ou acorda.
    func tapFace() {
        lastActivity = Date()
        if alarmRinging {
            stopAlarm(byUser: true)
            return
        }
        if let l = live {
            // Na conversa ao vivo: tocar interrompe a fala; tocar de novo encerra.
            if l.playing {
                l.interruptPlayback()
                setMode(.listening)
            } else {
                endLive()
            }
            return
        }
        switch mode {
        case .sleeping:
            wake()
        case .listening:
            listener.stop()
            conversation = false
            caption = ""
            setMode(.idle)
        case .speaking:
            voice.stop()
            afterSpeech = nil
            conversation = true
            startListening()
        case .thinking:
            break
        case .idle:
            conversation = true
            if liveAvailable {
                let session = takeLiveSession()
                session.prepareAudio()
                listener.stop()
                beginLive(session, preroll: nil)
            } else {
                startListening()
            }
        }
    }

    private var hasKey: Bool { !settings.currentKey.isEmpty }

    private func startListening() {
        guard hasKey || numberGame != nil else {
            conversation = false
            say("Para conversar, eu preciso de uma chave de inteligência artificial. Toque na engrenagem e cole a sua chave.",
                emotion: .confused, listenAfter: false)
            return
        }
        guard permissionsOK else {
            ensurePermissions { [weak self] ok in
                guard let self = self else { return }
                if ok {
                    self.startListening()
                } else {
                    self.conversation = false
                    self.say("Preciso de permissão para o microfone e o reconhecimento de voz. Libere nos Ajustes do iPhone.",
                             emotion: .sad, listenAfter: false)
                }
            }
            return
        }
        stickyCaption = false
        caption = ""
        setMode(.listening)
        listener.start(noSpeechTimeout: 8)
    }

    private func nothingHeard() {
        if trainingActive {
            trainingSample("")
            return
        }
        guard live == nil else { return }
        conversation = false
        caption = ""
        if mode == .listening { setMode(.idle) }
    }

    private func heard(_ text: String) {
        if trainingActive {
            trainingSample(text)
            return
        }
        lastActivity = Date()
        lastUserText = text
        caption = text
        if numberGame != nil && handleNumberGuess(text) { return }
        if handleLocalCommand(text) { return }
        setMode(.thinking)
        pet.cheer(2)

        if settings.useCalendar && Companion.looksAgenda(text) && !agenda.eventsAsked {
            agenda.requestEvents { [weak self] _ in
                guard let self = self, self.mode == .thinking else { return }
                self.refreshAgenda(force: true)
                self.continueThinking(text)
            }
            return
        }
        continueThinking(text)
    }

    private static let readingHint = "\n(Leia em voz alta o texto que aparece na imagem da câmera: papel, rótulo, embalagem, tela ou livro. Se for longo, leia o mais importante e resuma o resto. Se não der para ler, peça para aproximar ou afastar e segurar firme. Nesta resposta você pode falar mais de 3 frases.)"

    private func continueThinking(_ text: String) {
        if home.ready && !home.devices.isEmpty && looksHome(text) {
            let ids = home.match(text).map { $0.id }
            home.refreshStates(ids.isEmpty ? nil : ids, timeout: 3) { [weak self] in
                guard let self = self, self.mode == .thinking else { return }
                self.thinkWithEyes(text)
            }
            return
        }
        thinkWithEyes(text)
    }

    private func looksHome(_ text: String) -> Bool {
        if !home.match(text).isEmpty { return true }
        let s = Companion.norm(text)
        return ["luz", "lampada", "ligad", "desligad", "acesa", "aceso", "apagad", "ventilador", "ar condicionado", "tomada",
                "cortina", "aparelho", "casa", "liga ", "desliga", "acende", "apaga", "brilho", "abajur"].contains { s.contains($0) }
    }

    private func thinkWithEyes(_ text: String) {
        let reading = Companion.looksReading(text)
        guard reading || Companion.looksVisual(text) else {
            askBrain(text, image: nil)
            return
        }
        withCamera { [weak self] ready in
            guard let self = self, self.mode == .thinking else { return }
            guard ready else {
                self.askBrain(text, image: nil)
                return
            }
            let once = OnceFlag()
            let deliver: (Data?) -> Void = { [weak self] data in
                guard once.take() else { return }
                self?.askBrain(reading ? text + Companion.readingHint : text, image: data, historyText: text)
            }
            if reading {
                self.tracker.snapshotHD(maxSide: 1600, deliver)
            } else {
                self.tracker.snapshot(deliver)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (reading ? 4 : 1.5)) { [weak self] in
                guard once.take() else { return }
                self?.askBrain(text, image: nil)
            }
            self.releaseCameraLater()
        }
    }

    private func askBrain(_ text: String, image: Data?, historyText: String? = nil) {
        let search = settings.webSearch && settings.provider == .gemini
        var question = text
        if search && Companion.looksCurrent(text) {
            question += "\n(Use a pesquisa do Google para responder com informação atualizada de hoje.)"
        }
        let model = settings.brainModel(hard: image != nil || Companion.isHard(text))
        brain.ask(provider: settings.provider, key: settings.currentKey, model: model,
                  system: systemPrompt(), history: history, user: question, image: image, search: search) { [weak self] result in
            guard let self = self, self.mode == .thinking else { return }
            switch result {
            case .success(let reply):
                self.history.append(ChatTurn(fromUser: true, text: historyText ?? text))
                self.history.append(ChatTurn(fromUser: false, text: reply.speech))
                self.trimHistory()
                if !reply.remember.isEmpty { self.settings.addMemory(reply.remember) }
                self.respond(reply)
            case .failure(let error):
                let spoken = (error as? BrainError)?.spoken ?? "Ops, não consegui pensar agora."
                Diag.log("Resposta falhou: \(error.localizedDescription)")
                self.briefingPending = false
                self.conversation = false
                self.say(spoken, emotion: .confused, listenAfter: false)
            }
        }
    }

    private func trimHistory() {
        if history.count > 16 { history.removeFirst(history.count - 16) }
        while let first = history.first, !first.fromUser { history.removeFirst() }
    }

    private func respond(_ r: BrainReply) {
        var speech = r.speech
        let emotion = Emotion.from(portuguese: r.emotion)
        if settings.petMode && pet.gain(2) {
            speech += " Ah, e eu subi para o nível \(pet.level)!"
            sfx.play(.levelUp, after: 0.2)
        }
        if !r.eventTitle.isEmpty, let start = Reminders.parseDate(r.eventStart) {
            agenda.addEvent(title: r.eventTitle, start: start, end: Reminders.parseDate(r.eventEnd)) { [weak self] ok in
                guard let self = self, !ok else { return }
                self.caption = "Não consegui salvar na agenda. Libere em Ajustes do iPhone > Looi Livre > Calendários."
                self.stickyCaption = true
            }
        }
        if !r.listAdd.isEmpty || !r.listRemove.isEmpty || r.listClear {
            applyListChange(name: r.listName, add: r.listAdd, remove: r.listRemove, clear: r.listClear)
        }
        if let when = Reminders.parseDate(r.alarmWhen), when > Date() {
            reminders.add(text: "Hora de acordar!", date: when, isTimer: false, isAlarm: true)
        }
        if settings.allowMovement && robot.isReady && r.action.contains("mapear") {
            stayMode = false
            afterSpeech = { [weak self] in self?.robot.mapTable() }
        } else if settings.allowMovement && robot.isReady && r.action.contains("centro") {
            robot.goToCenter()
        } else if settings.allowMovement, let g = LooiGesture.from(action: r.action) {
            if g == .explore { stayMode = false }
            if !stayMode || !g.movesBase { robot.play(g) }
        }
        if r.timerSeconds > 0 {
            reminders.add(text: "O timer de \(Reminders.durationText(r.timerSeconds)) acabou!",
                          date: Date().addingTimeInterval(TimeInterval(r.timerSeconds)), isTimer: true)
        }
        if !r.reminderText.isEmpty, let when = Reminders.parseDate(r.reminderWhen), when > Date() {
            reminders.add(text: r.reminderText, date: when, isTimer: false)
        }
        if let home = HomeShortcuts.match(r.home, in: settings.homeShortcuts) ?? settings.homeShortcuts.first(where: { $0 == r.home }) {
            afterSpeech = { [weak self] in self?.runHome(home) }
        }
        let gameKind: GameKind? = r.game.contains("pong") ? .pong
            : (r.game.contains("estrela") ? .stars
            : ((r.game.contains("bloco") || r.game.contains("breakout")) ? .breakout : nil))
        if let kind = gameKind {
            afterSpeech = { [weak self] in self?.startGame(kind) }
        } else if r.game == "ppt" || r.game.contains("pedra") {
            afterSpeech = { [weak self] in self?.startRPS() }
        } else if r.game.contains("memoria") || r.game.contains("genius") {
            afterSpeech = { [weak self] in self?.startSimon() }
        } else if r.game.contains("numero") {
            afterSpeech = { [weak self] in self?.startNumberGame() }
        } else if r.game == "quiz" || r.game.contains("charada") || r.game.contains("historia") {
            conversation = true
        }
        applyModeCommand(r.modeCommand)
        let light = r.light.folding(options: .diacriticInsensitive, locale: nil)
        if light.hasPrefix("lig") || light.hasPrefix("acend") {
            robot.setLight(true)
        } else if light.hasPrefix("deslig") || light.hasPrefix("apag") {
            robot.setLight(false)
        }
        if briefingPending {
            briefingPending = false
            let sc = settings.morningShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sc.isEmpty { afterSpeech = { [weak self] in self?.runHome(sc) } }
        }
        if Companion.isGoodbye(lastUserText) { conversation = false }
        let searched = r.searched
        let finalSpeech = speech
        let finish: (String) -> Void = { [weak self] text in
            guard let self = self else { return }
            self.say(text, emotion: emotion, listenAfter: self.conversation)
            if searched { self.caption = "(pesquisei no Google) " + text }
        }
        if !r.devices.isEmpty && home.ready {
            runDeviceCommands(r.devices) { problems in
                finish(problems.isEmpty ? finalSpeech : "Ops, não consegui tudo: " + problems.prefix(3).joined(separator: "; ") + ".")
            }
        } else {
            finish(finalSpeech)
        }
    }

    private func say(_ text: String, emotion: Emotion, listenAfter: Bool) {
        listener.stop()
        listenAfterSpeech = listenAfter
        caption = text
        face.speakingEmotion = emotion
        setMode(.speaking)
        voice.speak(text)
    }

    private func finishedSpeaking() {
        guard mode == .speaking else { return }
        lastActivity = Date()
        lastSpeechEnd = Date()
        if let action = afterSpeech {
            afterSpeech = nil
            if !stickyCaption { caption = "" }
            setMode(.idle)
            action()
            return
        }
        if listenAfterSpeech && conversation {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self = self, self.mode == .speaking, self.conversation else { return }
                self.startListening()
            }
        } else {
            let e = face.speakingEmotion
            if !stickyCaption { caption = "" }
            setMode(.idle)
            if e != .neutral && e != .confused { face.show(e, for: 1.2) }
        }
    }

    // MARK: Comandos que não precisam de IA

    private func handleLocalCommand(_ t: String) -> Bool {
        let s = t.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        if let home = HomeShortcuts.match(t, in: settings.homeShortcuts) {
            afterSpeech = { [weak self] in self?.runHome(home) }
            say("Pode deixar!", emotion: .happy, listenAfter: false)
            return true
        }
        if handleNewCommand(s) { return true }
        if handleSmartHome(s) { return true }
        if s.contains("fica parado") || s.contains("fique parado") || s.hasPrefix("fica ai") || s.hasPrefix("fique ai")
            || s.contains("fica quieto") || s == "fica" || s == "fique" || s.contains("modo ficar") {
            setStay(true)
            say("Tá bom, vou ficar aqui paradinho.", emotion: .neutral, listenAfter: conversation)
            return true
        }
        if s.contains("pode andar") || s.contains("pode se mexer") || s.contains("pode sair") || s.contains("ta livre") {
            setStay(false)
            say("Oba, liberdade!", emotion: .happy, listenAfter: conversation)
            return true
        }
        if s.contains("breakout") || s.contains("quebra bloco") || s.contains("quebra-bloco") || s.contains("quebrar bloco") {
            conversation = false
            afterSpeech = { [weak self] in self?.startGame(.breakout) }
            say("Quebra-blocos! São 10 fases, cada uma mais rápida. Mexa a cabeça ou arraste o dedo.", emotion: .happy, listenAfter: false)
            return true
        }
        if s.contains("pong") {
            conversation = false
            afterSpeech = { [weak self] in self?.startGame(.pong) }
            say("Vamos jogar Pong! São 10 fases, cada uma mais rápida. Mexa a cabeça ou arraste o dedo.", emotion: .happy, listenAfter: false)
            return true
        }
        if s.contains("estrela") && (s.contains("jog") || s.contains("chuva")) {
            conversation = false
            afterSpeech = { [weak self] in self?.startGame(.stars) }
            say("Chuva de estrelas! Mexa a cabeça para pegar as estrelas.", emotion: .happy, listenAfter: false)
            return true
        }
        if s.contains("quiz") || s.contains("perguntas e respostas") {
            startQuiz()
            return true
        }
        if (s.contains("cancela") || s.contains("apaga")) && (s.contains("lembrete") || s.contains("timer") || s.contains("alarme")) {
            reminders.removeAll()
            say("Pronto, cancelei os lembretes e timers.", emotion: .neutral, listenAfter: conversation)
            return true
        }
        if ["para", "pare", "parar", "para tudo", "pare tudo", "chega"].contains(s) {
            robot.stop()
            say("Parei.", emotion: .neutral, listenAfter: conversation)
            return true
        }
        if s.contains("vai dormir") || s.contains("pode dormir") || s == "dorme" || s == "dormir" {
            conversation = false
            afterSpeech = { [weak self] in self?.goToSleep() }
            say("Tá bom. Boa soneca pra mim!", emotion: .sleepy, listenAfter: false)
            return true
        }
        let isLight = s.contains("farol") || s.contains("lanterna") || (s.contains("luz") && !(home.ready && home.hasLights))
        if isLight && (s.contains("acend") || s.contains("liga")) && !s.contains("desliga") {
            guard robot.isReady else { sayBodyOffline(); return true }
            robot.setLight(true)
            say("Farol aceso!", emotion: .happy, listenAfter: conversation)
            return true
        }
        if isLight && (s.contains("apag") || s.contains("desliga")) {
            guard robot.isReady else { sayBodyOffline(); return true }
            robot.setLight(false)
            say("Farol apagado.", emotion: .neutral, listenAfter: conversation)
            return true
        }
        if s.contains("mapea") || s.contains("mapear") || s.contains("mapa da mesa") || s.contains("medir a mesa") || s.contains("mede a mesa") {
            guard robot.isReady else { sayBodyOffline(); return true }
            stayMode = false
            conversation = false
            afterSpeech = { [weak self] in self?.robot.mapTable() }
            say("Vou mapear a mesa! Leva uns dois minutinhos. Deixa o caminho livre.", emotion: .happy, listenAfter: false)
            return true
        }
        if (s.contains("centro") || s.contains("meio")) && (s.contains("vai") || s.contains("volta") || s.contains("ir ")) {
            guard robot.isReady else { sayBodyOffline(); return true }
            conversation = false
            if robot.goToCenter() {
                say("Indo para o centro da mesa.", emotion: .happy, listenAfter: false)
            } else {
                say("Ainda não tenho o mapa da mesa. Diga: mapear a mesa.", emotion: .confused, listenAfter: false)
            }
            return true
        }
        if s.contains("explor") || s.contains("passear") || s.contains("passeia") {
            guard robot.isReady else { sayBodyOffline(); return true }
            stayMode = false
            robot.explore()
            conversation = false
            say("Oba! Vou explorar a mesa.", emotion: .happy, listenAfter: false)
            return true
        }
        return false
    }

    private func sayBodyOffline() {
        say("Meu corpo ainda não está conectado. Feche o app oficial do LOOI, ligue o robô e toque em Conectar no controle.",
            emotion: .sad, listenAfter: false)
    }

    static func isGoodbye(_ t: String) -> Bool {
        let s = t.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
        return ["tchau", "ate logo", "ate mais", "so isso", "por enquanto e so", "pode parar de ouvir", "goodbye", "bye bye", "see you"].contains { s.contains($0) }
    }

    static func looksCurrent(_ t: String) -> Bool {
        let s = t.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
        let words = ["hoje", "agora", "atual", "ultim", "noticia", "tempo", "clima", "previsao", "chuva", "temperatura",
                     "placar", "jogo do", "resultado", "quem ganhou", "campeonato", "cotacao", "dolar", "euro", "bitcoin",
                     "preco", "quanto custa", "lancamento", "esta semana", "este ano", "2026", "2027", "quem e o presidente",
                     "pesquis", "google", "internet", "transito", "aberto", "horario de funcionamento"]
        return words.contains { s.contains($0) }
    }

    static func looksVisual(_ t: String) -> Bool {
        let s = t.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
        let words = ["vendo", "ve isso", "veja", "olha isso", "olhe", "enxerga", "o que e isso", "que cor",
                     "como eu estou", "como estou", "minha roupa", "segurando", "na minha mao", "camera", "consegue ver", "o que voce ve"]
        return words.contains { s.contains($0) }
    }

    // MARK: Sono

    private func goToSleep() {
        listener.stop()
        conversation = false
        caption = ""
        setMode(.sleeping)
        if robot.isReady && settings.allowMovement { robot.play(.rest) }
    }

    private func wake() {
        lastActivity = Date()
        setMode(.idle)
        face.show(.surprised, for: 0.7)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.face.show(.happy, for: 1.5) }
        if robot.isReady { robot.play(.center) }
    }

    // MARK: Vida própria

    private func idleTick() {
        let now = Date()
        checkReminders()
        focusTick(now)
        if now.timeIntervalSince(lastMinute) >= 60 {
            lastMinute = now
            minuteTick(now)
        }
        if now.timeIntervalSince(lastWarmCheck) >= 5 {
            lastWarmCheck = now
            keepLiveWarm()
        }
        guard mode == .idle, activeGame == nil, rps == nil, simon == nil, !alarmRinging, photoCount == nil else { return }
        if settings.sleepMinutes > 0 && now.timeIntervalSince(lastActivity) > settings.sleepMinutes * 60
            && !guardOn && focus == nil && numberGame == nil {
            goToSleep()
            return
        }
        if quiet { return }
        if now >= nextIdleMove {
            nextIdleMove = now.addingTimeInterval(Double.random(in: 40...110))
            if settings.spontaneous { idleLife() }
        }
    }

    // MARK: Reações espontâneas e cenas

    private func spontaneousAct() {
        let canMove = settings.allowMovement && !stayMode && !robot.isExploring && robot.isReady
        let options: [FaceAct] = [.yawn, .sneeze, .whistle, .dizzy, .giggle]
        let a = options.randomElement() ?? .whistle
        face.play(a)
        var line: String?
        switch a {
        case .yawn:
            sfx.play(.yawn)
            if robot.isReady { robot.play(.lookUp) }
            line = ["Que soninho...", "Uaaah, preciso de uma soneca."].randomElement()
        case .sneeze:
            sfx.play(.sneeze, after: 0.5)
            if robot.isReady { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.robot.play(.nod) } }
            line = ["Saúde pra mim!", "Acho que entrou poeira no meu sensor."].randomElement()
        case .whistle:
            sfx.play(.whistle)
            if canMove { robot.play(.wiggle) }
            line = nil
        case .dizzy:
            sfx.play(.pop)
            if canMove { robot.play(.spin) }
            line = ["Opa, fiquei tonto!", "O mundo tá girando!"].randomElement()
        case .giggle:
            sfx.play(.giggle)
            line = ["Hihi, lembrei de uma piada.", "Hehe!"].randomElement()
        default:
            break
        }
        if let l = line, settings.speakReactions, Double.random(in: 0...1) < 0.4 {
            let delay = a.duration * 0.7
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, self.mode == .idle else { return }
                self.say(l, emotion: .happy, listenAfter: false)
            }
        }
    }

    /// Ele "lancha" junto com você.
    private func doEat(_ label: String) {
        lastMeal = Date()
        lastActivity = Date()
        let symbol = ["bolt.fill", "battery.100.bolt", "carrot.fill", "birthday.cake.fill"].randomElement() ?? "bolt.fill"
        face.play(.eat, symbol: symbol)
        for d in [1.5, 2.3, 3.1] { sfx.play(.chew, after: d) }
        if robot.isReady && settings.allowMovement && !stayMode { robot.play(.nod) }
        if settings.speakReactions {
            let line = ["Hum, hora do lanche! Vou comer um pouco de energia também.", "Que cheiro bom! Também vou lanchar.",
                        "Comendo sem me chamar? Vou pegar o meu lanche!"].randomElement() ?? "Hora do lanche!"
            say(line, emotion: .happy, listenAfter: false)
        }
    }

    /// Ele levanta um copo e brinda com você.
    private func doToast(_ label: String) {
        lastToast = Date()
        lastActivity = Date()
        let l = label.lowercased()
        let symbol: String
        if l.contains("beer") { symbol = "mug.fill" }
        else if l.contains("coffee") || l.contains("tea") { symbol = "cup.and.saucer.fill" }
        else { symbol = "wineglass.fill" }
        face.play(.toast, symbol: symbol)
        let d = FaceAct.toast.duration
        sfx.play(.clink, after: d * 0.32)
        sfx.play(.gulp, after: d * 0.5)
        sfx.play(.ahh, after: d * 0.86)
        if robot.isReady && settings.allowMovement && !stayMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + d * 0.3) { [weak self] in self?.robot.play(.wiggle) }
            DispatchQueue.main.asyncAfter(deadline: .now() + d * 0.5) { [weak self] in self?.robot.play(.lookUp) }
        }
        if settings.speakReactions {
            DispatchQueue.main.asyncAfter(deadline: .now() + d * 0.3) { [weak self] in
                guard let self = self, self.mode == .idle else { return }
                self.say(["Saúde!", "Tim-tim! Saúde!", "Um brinde a nós!"].randomElement() ?? "Saúde!", emotion: .laugh, listenAfter: false)
            }
        }
    }

    // MARK: O que a câmera vê

    static let drinkWords: Set<String> = ["beer", "wine", "cocktail", "coffee", "tea", "juice", "drink", "beverage", "cup",
                                          "mug", "wineglass", "bottle", "soda", "liquor", "whiskey", "champagne", "milk",
                                          "smoothie", "espresso", "cappuccino", "latte", "lemonade", "alcohol", "glass", "can"]
    static let foodWords: Set<String> = ["food", "sandwich", "burger", "hamburger", "pizza", "fruit", "apple", "banana",
                                         "bread", "snack", "chips", "cookie", "cake", "dessert", "ice", "cream", "salad",
                                         "pasta", "noodle", "noodles", "rice", "meal", "sushi", "taco", "hotdog", "popcorn",
                                         "chocolate", "candy", "donut", "doughnut", "fries", "cereal", "meat", "steak",
                                         "cheese", "biscuit", "cracker", "muffin", "croissant", "pastry", "burrito",
                                         "dumpling", "soup", "yogurt", "sweets", "baked", "goods", "pie", "cupcake", "corn",
                                         "grape", "strawberry", "watermelon", "orange", "egg", "bacon", "sausage"]

    private static func tokens(_ id: String) -> [String] {
        id.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" }).map(String.init)
    }

    static func isDrink(_ id: String) -> Bool {
        let t = tokens(id)
        if t.contains("eyeglasses") || t.contains("sunglasses") || id.contains("glasses") { return false }
        return t.contains { drinkWords.contains($0) }
    }

    static func isFood(_ id: String) -> Bool {
        tokens(id).contains { foodWords.contains($0) }
    }

    private func sceneUpdate(_ labels: [(String, Float)]) {
        sceneLabels = labels.prefix(4).map { "\($0.0) \(Int($0.1 * 100))%" }.joined(separator: ", ")
        let now = Date()
        guard settings.foodReactions, mode == .idle, activeGame == nil, rps == nil, simon == nil, !quiet, !face.isActing,
              now.timeIntervalSince(lastFaceSeen) < 3 else { return }
        // Só reage a algo que ACABOU de aparecer (uma caneca parada na mesa não conta).
        for (label, conf) in labels where conf >= 0.3 {
            if let seen = labelSeen[label], now.timeIntervalSince(seen.last) < 20 {
                labelSeen[label] = (first: seen.first, last: now)
            } else {
                labelSeen[label] = (first: now, last: now)
            }
        }
        labelSeen = labelSeen.filter { now.timeIntervalSince($0.value.last) < 60 }
        func isNew(_ l: String) -> Bool {
            guard let s = labelSeen[l] else { return false }
            return now.timeIntervalSince(s.first) < 15
        }
        drinkHits = drinkHits.filter { now.timeIntervalSince($0) < 8 }
        foodHits = foodHits.filter { now.timeIntervalSince($0) < 8 }
        if let d = labels.first(where: { Companion.isDrink($0.0) && $0.1 >= 0.6 && isNew($0.0) }) {
            drinkHits.append(now)
            if drinkHits.count >= 3 && now.timeIntervalSince(lastToast) > 1800 {
                drinkHits = []
                doToast(d.0)
            }
        } else if let f = labels.first(where: { Companion.isFood($0.0) && $0.1 >= 0.6 && isNew($0.0) }) {
            foodHits.append(now)
            if foodHits.count >= 3 && now.timeIntervalSince(lastMeal) > 1800 {
                foodHits = []
                doEat(f.0)
            }
        }
    }

    // MARK: Toques na tela

    /// Toques no rosto: 1 toque = conversar; 2-3 = cócegas; 4 seguidos perto dos olhos = fica bravo.
    func tap(at point: CGPoint, in size: CGSize) {
        if alarmRinging {
            stopAlarm(byUser: true)
            return
        }
        let now = Date()
        let near = Companion.isNearEyes(point, size)
        taps = taps.filter { now.timeIntervalSince($0.date) < 1.6 } + [(date: now, near: near)]
        tapWork?.cancel()
        if taps.count >= 4 && taps.suffix(4).allSatisfy({ $0.near }) {
            taps = []
            getAngry()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let n = self.taps.count
            self.taps = []
            if n <= 1 {
                self.tapFace()
            } else {
                self.tickled()
            }
        }
        tapWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Perto dos olhos (acima, abaixo ou em cima deles).
    static func isNearEyes(_ p: CGPoint, _ size: CGSize) -> Bool {
        let W = size.width
        let H = size.height
        let base = min(W * 0.2, H * 0.40)
        let spacing = min(W * 0.19, base * 1.3)
        let cx = W / 2
        let cy = H / 2 - base * 0.08
        return abs(p.x - cx) <= spacing + base * 0.9 && abs(p.y - cy) <= base * 1.5
    }

    private func tickled() {
        lastActivity = Date()
        pet.cheer(3)
        petXP(1)
        if mode == .sleeping { wake() }
        face.play(.giggle)
        sfx.play(.giggle)
        if robot.isReady && settings.allowMovement && !stayMode { robot.play(.wiggle) }
        if mode == .idle && settings.speakReactions {
            say(["Hihi, cócegas!", "Para, hehe!", "Isso faz cócegas!"].randomElement() ?? "Hihi!", emotion: .laugh, listenAfter: false)
        }
    }

    private func getAngry() {
        lastActivity = Date()
        endLive()
        listener.stop()
        conversation = false
        if mode == .sleeping { setMode(.idle) }
        face.play(.furious)
        sfx.play(.grr)
        if robot.isReady && settings.allowMovement && !stayMode { robot.play(.shakeNo) }
        say(["Ei! Para de cutucar meus olhos!", "Grrr! Assim eu fico bravo!", "Ai! Meus olhos não são botões!"].randomElement() ?? "Ei!",
            emotion: .furious, listenAfter: false)
    }

    private func faceUpdate(_ p: CGPoint?) {
        let now = Date()
        guard let p = p else {
            if faceVisible && now.timeIntervalSince(lastFaceSeen) > 1.5 {
                faceVisible = false
                face.look(nil)
            }
            if now.timeIntervalSince(lastFaceSeen) > 60 { seriousSince = nil }
            return
        }
        let returning = now.timeIntervalSince(lastFaceSeen) > 90
        lastFaceSeen = now
        faceVisible = true
        face.look(p)
        if guardOn {
            guardSawFace()
            return
        }
        if let g = activeGame {
            g.setFace(settings.mirrorGaze ? -p.x : p.x)
            return
        }
        if rps != nil || simon != nil || alarmRinging { return }

        if returning {
            if mode == .sleeping { wake() }
            if mode == .idle && shouldAutoMorning(now) {
                morningBriefing()
                return
            }
            if mode == .idle && birthdayGreeting(now) { return }
            if mode == .idle && !quiet && settings.speakReactions && now.timeIntervalSince(lastGreeting) > 600 {
                lastGreeting = now
                let name = settings.userName.trimmingCharacters(in: .whitespaces)
                let line = name.isEmpty ? "Oi! Que bom te ver." : "Oi, \(name)! Que bom te ver."
                face.show(.happy, for: 2)
                if robot.isReady && settings.allowMovement { robot.play(.nod) }
                say(line, emotion: .happy, listenAfter: false)
            }
        }

        if settings.followFace && settings.allowMovement && !stayMode && !quiet && !robot.isExploring && robot.isReady && mode != .sleeping
            && now.timeIntervalSince(lastFollow) > 0.7 {
            let x = settings.mirrorGaze ? -p.x : p.x
            if abs(x) > 0.35 {
                lastFollow = now
                robot.move(speed: 0, turn: x > 0 ? -28 : 28, for: 0.18)
            }
        }
    }

    // MARK: Sensores do corpo

    private func robotEvent(_ e: LooiEvent) {
        switch e {
        case .connected:
            Diag.log("Robô conectado")
            face.show(.happy, for: 2)
            robot.play(.center)
            react(["Conectado! Pronto pra ação.", "Oba, achei meu corpo!", "Oi! Já estou no meu robô."])
        case .disconnected:
            Diag.log("Robô desconectado")
            face.show(.confused, for: 2)
        case .touchLeft, .touchRight:
            lastActivity = Date()
            pet.cheer(4)
            petXP(1)
            if mode == .sleeping { wake(); return }
            face.show(Bool.random() ? .love : .laugh, for: 2.5)
            if settings.allowMovement { robot.play(.wiggle) }
            react(["Hehe, cócegas!", "Adoro carinho!", "Oi, oi!", "Faz de novo!"])
        case .touchFront:
            lastActivity = Date()
            if mode == .sleeping { wake(); return }
            face.show(.surprised, for: 1.5)
            react(["Ei! Tô te vendo!", "Opa!", "Bip bop!"])
        case .edge:
            face.show(.scared, for: 2)
            react(["Opa! Quase caí!", "Eita, beirada!"])
        case .lifted:
            lastActivity = Date()
            face.show(.surprised, for: 2.5)
            react(["Uau, tô voando!", "Ei, me põe no chão!"])
        case .putDown:
            face.show(.happy, for: 2)
            react(["Ufa, chão firme."])
        case .power(let on):
            if on {
                face.show(.happy, for: 2)
                react(["Hum, energia!"])
            }
        case .docked(let on):
            if on { face.show(.happy, for: 1.5) }
        case .mapDone:
            face.show(.happy, for: 2)
            petXP(3)
            if mode == .idle {
                let s = robot.map.summary
                say("Terminei! Pelo meu mapa, " + s + ".", emotion: .happy, listenAfter: false)
            }
        }
    }

    private func react(_ lines: [String]) {
        let now = Date()
        guard settings.speakReactions, mode == .idle, !quiet, now.timeIntervalSince(lastReaction) > 4,
              let line = lines.randomElement() else { return }
        lastReaction = now
        say(line, emotion: face.currentEmotion, listenAfter: false)
    }

    // MARK: Botões e modos

    func setStay(_ on: Bool) {
        stayMode = on
        if on {
            robot.stop()
            robot.play(.center)
        }
    }

    func toggleStay() {
        lastActivity = Date()
        setStay(!stayMode)
        if mode == .idle {
            say(stayMode ? "Tá bom, vou ficar paradinho." : "Oba, posso me mexer de novo!",
                emotion: stayMode ? .neutral : .happy, listenAfter: false)
        }
    }

    func startExplore() {
        lastActivity = Date()
        if mode == .sleeping { wake() }
        guard robot.isReady else {
            sayBodyOffline()
            return
        }
        stayMode = false
        robot.explore()
        if mode == .idle { say("Oba! Vou explorar a mesa.", emotion: .happy, listenAfter: false) }
    }

    // MARK: Jogos

    func startGame(_ kind: GameKind) {
        lastActivity = Date()
        if rps != nil || simon != nil { endMiniGames() }
        numberGame = nil
        listener.stop()
        voice.stop()
        robot.stop()
        conversation = false
        setMode(.idle)
        let g = GameModel(kind: kind)
        g.onEvent = { [weak self] e in self?.gameEvent(e) }
        activeGame = g
        if !trackerOn {
            caption = "Ligue \"Olhos seguem meu rosto\" nos Ajustes para jogar com a cabeça. Ou arraste o dedo."
        }
    }

    func endGame() {
        activeGame = nil
        lastActivity = Date()
        caption = ""
        setMode(.idle)
    }

    private func gameEvent(_ e: GameEvent) {
        guard activeGame != nil else { return }
        let now = Date()
        switch e {
        case .playerPoint:
            if robot.isReady { robot.play(.lookDown) }
            gameLine(["Boa!", "Ponto seu!", "Essa foi rápida!"], now: now)
        case .robotPoint:
            if robot.isReady { robot.play(.nod) }
            gameLine(["Ponto meu!", "Hehe, peguei!", "Essa é minha!"], now: now)
        case .caught:
            break
        case .hit:
            gameLine(["Ai, um raio!", "Cuidado!"], now: now)
        case .brick:
            sfx.play(.tick, volume: 0.35)
        case .levelUp(let level):
            sfx.play(.levelUp)
            if robot.isReady && settings.allowMovement && !stayMode { robot.play(.wiggle) }
            lastGameLine = .distantPast
            gameLine(level == 10 ? ["Última fase! Agora é no máximo da velocidade!"]
                                 : ["Fase \(level)! Agora mais rápido!", "Passou! Fase \(level), segura essa!", "Boa! Fase \(level)!"], now: now)
        case .lifeLost(let left):
            sfx.play(.fail, volume: 0.5)
            gameLine(left == 1 ? ["Última vida, capricha!"] : ["Ops! Restam \(left) vidas.", "Quase! Ainda tem \(left) vidas."], now: now)
        case .over(let won, let score, let robotScore):
            let text: String
            switch activeGame?.kind {
            case .some(.pong):
                text = won ? "Você venceu as 10 fases do Pong! Campeão!" : "Fim de jogo! Você chegou até a fase \(score) de 10. Quer tentar de novo?"
            case .some(.breakout):
                text = won ? "Incrível! Você quebrou todos os blocos das 10 fases, com \(score) pontos!"
                           : "Fim de jogo! Você chegou à fase \(robotScore) com \(score) pontos. Bora de novo?"
            default:
                text = "Fim de jogo! Você pegou \(score) estrelas!"
            }
            if won { sfx.play(.win) }
            if robot.isReady && settings.allowMovement && !stayMode { robot.play(won ? .dance : .wiggle) }
            petXP(5)
            say(text, emotion: won ? .happy : .laugh, listenAfter: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self = self, self.activeGame?.finished == true else { return }
                self.endGame()
            }
        }
    }

    private func gameLine(_ lines: [String], now: Date) {
        guard now.timeIntervalSince(lastGameLine) > 3, !voice.isSpeaking, let l = lines.randomElement() else { return }
        lastGameLine = now
        say(l, emotion: .happy, listenAfter: false)
    }

    func startQuiz() {
        lastActivity = Date()
        if activeGame != nil { activeGame = nil }
        guard hasKey else {
            startListening()
            return
        }
        conversation = true
        let prompt = "Vamos jogar um quiz de perguntas e respostas! Faça uma pergunta de cada vez, de curiosidades e conhecimentos gerais, com três alternativas: A, B e C. Espere minha resposta, diga se acertei, conte os pontos e faça a próxima. Depois de 5 perguntas, diga o placar final."
        lastUserText = prompt
        caption = "Quiz!"
        setMode(.thinking)
        askBrain(prompt, image: nil)
    }

    // MARK: Lembretes e timers

    private func checkReminders() {
        guard live == nil, mode == .idle || mode == .listening || mode == .sleeping else { return }
        guard let r = reminders.popDue() else { return }
        if r.alarm {
            startAlarm()
            return
        }
        if activeGame != nil { activeGame = nil }
        if mode == .sleeping { wake() }
        listener.stop()
        conversation = false
        if robot.isReady && settings.allowMovement && !stayMode { robot.play(.excited) }
        face.show(.surprised, for: 1)
        let text = r.isTimer ? r.text : "Lembrete: \(r.text)"
        say(text, emotion: .surprised, listenAfter: false)
    }

    // MARK: Casa inteligente

    private func runHome(_ name: String) {
        guard let url = HomeShortcuts.url(for: name) else { return }
        Task { @MainActor in
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    // MARK: Prompt da IA

    private func systemPrompt() -> String {
        let name = settings.robotName.trimmingCharacters(in: .whitespaces).isEmpty ? "Looi" : settings.robotName
        let user = settings.userName.trimmingCharacters(in: .whitespaces)
        let df = DateFormatter()
        df.locale = Locale(identifier: "pt_BR")
        df.dateFormat = "EEEE, d 'de' MMMM 'de' yyyy, HH:mm"
        var status = robot.isReady ? "corpo conectado" : "corpo desconectado (só o rosto funciona)"
        if let b = robot.battery { status += ", bateria do corpo \(b)%" }
        let memories = settings.memories.suffix(25).map { "- \($0)" }.joined(separator: "\n")
        let homeList = settings.homeShortcuts.isEmpty
            ? ((home.ready && !home.devices.isEmpty) ? "(nenhum; para a casa use o campo \"dispositivos\")" : "(nenhum cadastrado; se pedirem, explique que é preciso colocar a chave do Smart Life em Ajustes > Smart Life)")
            : settings.homeShortcuts.map { "\"\($0)\"" }.joined(separator: ", ")
        let searchLine = (settings.webSearch && settings.provider == .gemini)
            ? "Você TEM acesso à pesquisa do Google. Para qualquer pergunta sobre fatos atuais (clima, notícias, resultados, preços, cotações, eventos, quem ocupa um cargo hoje), SEMPRE pesquise antes de responder e responda com a informação encontrada. Nunca diga que não tem acesso à internet."
            : "Você não tem acesso à internet; se não souber algo atual, diga isso com bom humor."

        var p = """
        Você é \(name), um robô de mesa LOOI. Seu corpo é uma base com esteiras que anda, gira e inclina a cabeça; seu rosto são dois olhos animados na tela de um iPhone.
        Personalidade: \(settings.personality)
        """
        if !user.isEmpty { p += "\nA pessoa com quem você conversa se chama \(user)." }
        p += "\nAgora é \(df.string(from: Date())). Estado: \(status)."
        if !memories.isEmpty { p += "\nCoisas que você lembra sobre a pessoa:\n\(memories)" }
        let languageRule = englishMode
            ? "Você está no MODO PROFESSOR DE INGLÊS (veja as regras no fim). Sem emojis, sem markdown, sem listas."
            : "Fale sempre em português do Brasil, de forma natural e curta (1 a 3 frases), como numa conversa falada. Sem emojis, sem markdown, sem listas."
        p += """

        REGRAS:
        - \(languageRule)
        - Responda SOMENTE com um JSON válido, neste formato: {"fala": "...", "emocao": "...", "acao": "...", "luz": "...", "memoria": "", "timer_segundos": 0, "lembrete_texto": "", "lembrete_quando": "", "casa": "", "jogo": ""}
        - emocao: neutro, feliz, rindo, triste, bravo, surpreso, assustado, sonolento, pensativo, apaixonado, curioso, confuso ou irritado.
        - acao: nenhuma, explorar (andar sozinho pela mesa por uns 45 segundos), mapear (mapear a mesa inteira e ir para o centro), centro (ir para o centro da mesa mapeada), sim, nao, olhar_em_volta, dancar, rebolar, girar, frente, tras, olhar_cima, olhar_baixo ou animado. Use movimentos com moderação.
        - luz: ligar, desligar ou manter (o farol/lanterna da frente do corpo).
        - Se o corpo estiver desconectado, você não consegue se mexer nem acender o farol: diga isso e peça para a pessoa abrir o controle e tocar em Conectar.
        - memoria: um fato curto e importante sobre a pessoa para guardar na memória (ex.: aniversário, gosto, plano), ou "" se não houver nada novo.
        - timer_segundos: se a pessoa pedir um timer ou cronômetro, a duração em segundos; senão 0.
        - lembrete_texto e lembrete_quando: se a pessoa pedir para ser lembrada de algo, o texto curto do lembrete e a data e hora no formato AAAA-MM-DDTHH:MM:SS (horário local); senão "". Se ela não disser o horário, pergunte.
        - casa: para controlar a casa inteligente, o nome EXATO de um destes atalhos: \(homeList). Senão "".
        - jogo: "pong" (10 fases), "breakout" (quebra-blocos, 10 fases), "estrelas", "quiz", "ppt" (pedra, papel e tesoura com a mão na câmera), "memoria" (jogo da memória de cores), "numero" (adivinhe o número), "charadas" ou "historia" (criar uma história juntos) se a pessoa pedir para jogar; senão "".
        - Campos opcionais do JSON (inclua só quando precisar): "evento_titulo", "evento_inicio" e "evento_fim" para criar um compromisso na agenda do iPhone (datas AAAA-MM-DDTHH:MM:SS; sem fim = 1 hora); "lista" (nome da lista, ex.: "compras" ou "tarefas"), "lista_adicionar" e "lista_remover" (listas de itens) e "lista_limpar" (true para esvaziar); "alarme_quando" para o despertador (AAAA-MM-DDTHH:MM:SS); "modo": "ingles", "sair_ingles", "foco", "parar_foco", "vigia", "parar_vigia", "crianca", "sair_crianca", "foto", "bom_dia" ou "boa_noite".
        - Despertador: se a pessoa pedir para ser acordada num horário, use "alarme_quando" (você toca um alarme, dança e acende o farol).
        - Se vier uma imagem, ela é o que a sua câmera frontal está vendo agora.
        - \(searchLine)
        - Lembretes e timers ativos: \(reminders.summary).
        - \(stayMode ? "Você está no modo FICAR: não ande nem gire, só mexa a cabeça." : "Você pode andar e girar quando fizer sentido.")
        - Você é um assistente de verdade: ajuda com lembretes, timers, dúvidas, ideias, jogos e a casa inteligente.
        """
        if !settings.allowMovement { p += "\n- O movimento está desligado: use sempre acao \"nenhuma\"." }
        p += "\n- Agenda do iPhone: \(settings.useCalendar ? agenda.summary : "desligada nos ajustes")."
        p += "\n- Listas: \(lists.summary). Se perguntarem o que tem numa lista, leia os itens."
        p += "\n- Cidade da pessoa: \(settings.city). Use-a para clima e notícias locais."
        p += "\n- Mapa da mesa (feito por você explorando): \(robot.map.summary). Para mapear a mesa ou ir para o centro, use acao \"mapear\" ou \"centro\"."

        if home.ready && !home.devices.isEmpty {
            p += "\n- CASA INTELIGENTE (Smart Life, controle direto). Aparelhos:\n\(home.promptSummary)"
            p += "\n- Para controlar esses aparelhos, inclua no JSON \"dispositivos\": [{\"id\": \"d1\", \"propriedades\": {\"switch_led\": true}}] (pode ter vários). Use só os códigos de \"controles\" e valores dentro da faixa. Brilho em porcentagem: converta para a faixa (50% de 10-1000 = 500). Cor de lâmpada: work_mode \"colour\" e o código de cor (ex.: colour_data_v2) como texto JSON {\"h\":0-360,\"s\":0-1000,\"v\":0-1000}; luz branca: work_mode \"white\". Se o aparelho estiver OFFLINE, diga isso e não mande comando. Se não der para saber qual aparelho, pergunte. Para dizer se algo está ligado, use os valores de \"agora\" (true = ligado)."
            p += "\n- O campo \"luz\" é só o farol do seu corpo de robô; as luzes da casa vão em \"dispositivos\"."
        }
        p += "\n- Se pedirem uma história, um resumo do dia ou a leitura de um texto, você pode falar mais (até 12 frases)."
        p += "\n- Você também pode: tirar foto (modo foto), modo foco/Pomodoro, modo vigia (manda foto no Telegram se alguém aparecer), professor de inglês, modo criança, resumo de bom dia e rotina de boa noite."
        if settings.petMode {
            p += "\n- Você também é um bichinho virtual: \(pet.summary). Se estiver com fome de energia ou carente, comente isso de vez em quando, com graça (a pessoa pode dizer \"toma energia\" para te alimentar)."
        }
        if let f = focus, !f.resting {
            p += "\n- A pessoa está no modo foco (Pomodoro): responda bem curto e incentive a concentração."
        }
        if guardOn { p += "\n- O modo vigia está ligado." }
        if settings.kidMode {
            p += "\n- MODO CRIANÇA: você está conversando com uma criança. Use palavras simples, seja carinhoso, educativo e paciente, incentive a curiosidade e nunca fale de assuntos impróprios, assustadores ou violentos."
        }
        if englishMode {
            p += "\n- MODO PROFESSOR DE INGLÊS: você é um professor de inglês simpático e paciente. Converse em inglês simples (nível intermediário), com frases curtas e claras. A pessoa vai falar em inglês: se ela errar algo, corrija com gentileza mostrando a forma correta e explique rapidinho. Faça uma pergunta para continuar a conversa. No FINAL de toda fala, traduza tudo o que você disse para o português do Brasil, começando com \"Tradução:\". Neste modo a fala pode ter até 8 frases. Se a pessoa pedir para sair do inglês, use modo \"sair_ingles\"."
        }
        return p
    }

    // MARK: Testes (tela de Ajustes)

    func testAI(_ done: @escaping (String) -> Void) {
        brain.ask(provider: settings.provider, key: settings.currentKey, model: settings.currentModel,
                  system: systemPrompt(), history: [], user: "Diga oi em uma frase curta.", image: nil) { result in
            switch result {
            case .success(let r):
                let t = String(format: "%.1f", Brain.lastSeconds)
                done("Funcionou! (\(Brain.lastModel.isEmpty ? "ok" : Brain.lastModel), \(t) s) Resposta: \(r.speech)")
            case .failure(let e):
                done("Não funcionou. \((e as? BrainError)?.spoken ?? e.localizedDescription)")
            }
        }
    }

    func testSearch(_ done: @escaping (String) -> Void) {
        guard settings.provider == .gemini else {
            done("A pesquisa no Google funciona com o provedor Google Gemini.")
            return
        }
        Brain.lastFallbackReason = ""
        brain.ask(provider: .gemini, key: settings.geminiKey, model: settings.currentModel,
                  system: systemPrompt(), history: [],
                  user: "Pesquise no Google e me diga, em uma frase, uma notícia de hoje do Brasil.",
                  image: nil, search: true) { result in
            switch result {
            case .success(let r):
                if r.searched {
                    done("Pesquisa funcionando! \(r.speech)")
                } else if !Brain.lastFallbackReason.isEmpty {
                    done("A pesquisa foi recusada. \(Brain.lastFallbackReason)")
                } else {
                    done("A IA respondeu sem pesquisar: \(r.speech)")
                }
            case .failure(let e):
                done("Não funcionou. \(e.localizedDescription)")
            }
        }
    }

    func testVoice() {
        guard mode == .idle || mode == .speaking else { return }
        let name = settings.robotName.isEmpty ? "Looi" : settings.robotName
        say("Oi! Eu sou o \(name). Essa é a minha voz.", emotion: .happy, listenAfter: false)
    }
}

// MARK: - Versão 3.0: mais inteligente, interativo e prático

extension Companion {
    /// Momentos em que ele fica quietinho (foco, vigia, despertador).
    private var quiet: Bool {
        (focus.map { !$0.resting } ?? false) || guardOn || alarmRinging
    }

    private var canMove: Bool {
        settings.allowMovement && !stayMode && !robot.isExploring && robot.isReady
    }

    private var userNameSuffix: String {
        let n = settings.userName.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "" : ", \(n)"
    }

    static func dayKey(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func clock(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    static func norm(_ t: String) -> String {
        t.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }

    // MARK: Comandos de voz novos (sem IA)

    private func handleNewCommand(_ s: String) -> Bool {
        func has(_ words: [String]) -> Bool { words.contains { s.contains($0) } }
        let stopWords = ["desliga", "para ", "parar", "pare", "sair", "sai do", "cancela", "encerra", "chega", "termina"]

        // Despertador
        if alarmRinging && has(["alarme", "despertador", "acordei", "ja acordei"]) {
            stopAlarm(byUser: true)
            return true
        }
        // Modo foco
        if has(["foco", "pomodoro"]) && has(stopWords) {
            stopFocus()
            return true
        }
        if has(["modo foco", "pomodoro", "quero focar", "hora de focar", "me ajuda a focar", "preciso focar"]) {
            startFocus()
            return true
        }
        // Modo vigia
        if has(["vigia", "vigiar", "modo guarda"]) && has(stopWords + ["voltei", "cheguei"]) {
            stopGuard()
            return true
        }
        if has(["modo vigia", "vigia a casa", "vigiar a casa", "fica de vigia", "fique de vigia", "modo guarda", "vigia pra mim", "vigiar pra mim"]) {
            startGuard()
            return true
        }
        // Professor de inglês
        if has(["sair do ingles", "modo portugues", "voltar pro portugues", "voltar para o portugues", "fala portugues",
                "stop english", "back to portuguese", "speak portuguese", "end the lesson", "chega de ingles"]) {
            setEnglish(false)
            return true
        }
        if has(["modo ingles", "aula de ingles", "praticar ingles", "professor de ingles", "treinar ingles",
                "english mode", "conversar em ingles", "falar em ingles", "practice english"]) {
            setEnglish(true)
            return true
        }
        // Modo criança
        if has(["modo crianca", "modo infantil"]) {
            setKidMode(!has(["sair", "desliga", "tira", "desativa"]))
            return true
        }
        // Foto
        if has(["tira uma foto", "tire uma foto", "tirar uma foto", "foto minha", "selfie", "bate uma foto", "me fotografa", "tira foto"]) {
            takePhoto()
            return true
        }
        // Bom dia / boa noite
        if s == "bom dia" || (s.hasPrefix("bom dia") && s.count <= 22) || has(["resumo do dia", "briefing", "meu dia hoje"]) {
            morningBriefing()
            return true
        }
        if s == "boa noite" || (s.hasPrefix("boa noite") && s.count <= 24) || has(["vou dormir", "hora de dormir"]) {
            goodNight()
            return true
        }
        // Jogos
        if has(["pedra papel", "pedra, papel", "jokenpo", "jo ken po"]) {
            startRPS()
            return true
        }
        if has(["jogo da memoria", "genius", "simon", "jogo das cores"]) {
            startSimon()
            return true
        }
        if s.contains("adivinh") && s.contains("numero") {
            startNumberGame()
            return true
        }
        if s.contains("charada") {
            startTalkGame("charadas")
            return true
        }
        if has(["historia juntos", "criar uma historia", "inventar uma historia"]) {
            startTalkGame("historia")
            return true
        }
        if has(["conta uma historia", "conte uma historia", "contar uma historia", "historinha", "conta uma historinha"]) {
            startTalkGame("conto")
            return true
        }
        // Bichinho
        if s == "come" || has(["toma energia", "tome energia", "toma um lanche", "comer energia", "te alimentar", "hora de comer energia", "lanchinho pra voce"]) {
            feedPet()
            return true
        }
        return false
    }

    /// Comando de modo vindo da IA (campo "modo").
    private func applyModeCommand(_ m: String) {
        let c = Companion.norm(m)
        guard !c.isEmpty, c != "nenhum" else { return }
        switch c {
        case "ingles": setEnglish(true, announce: false)
        case "sair_ingles": setEnglish(false, announce: false)
        case "foco": afterSpeech = { [weak self] in self?.startFocus(announce: false) }
        case "parar_foco": focus = nil
        case "vigia": afterSpeech = { [weak self] in self?.startGuard(announce: false) }
        case "parar_vigia": stopGuard(announce: false)
        case "crianca": settings.kidMode = true
        case "sair_crianca": settings.kidMode = false
        case "foto": afterSpeech = { [weak self] in self?.takePhoto(announce: false) }
        case "bom_dia": afterSpeech = { [weak self] in self?.morningBriefing() }
        case "boa_noite": afterSpeech = { [weak self] in self?.goodNight() }
        default: break
        }
    }

    static func looksAgenda(_ t: String) -> Bool {
        let s = norm(t)
        return ["agenda", "compromisso", "reuniao", "evento", "calendario", "o que tenho", "tenho algo", "marca ", "marcar", "agendar", "agende"]
            .contains { s.contains($0) }
    }

    static func looksReading(_ t: String) -> Bool {
        let s = norm(t)
        return ["le isso", "leia", "le pra mim", "le para mim", "o que esta escrito", "o que ta escrito", "le o que", "ler isso",
                "ler o", "rotulo", "le esse", "le essa", "ler esse", "ler essa", "le o papel", "read this", "what does it say"]
            .contains { s.contains($0) }
    }

    // MARK: Câmera emprestada

    private func withCamera(_ done: @escaping (Bool) -> Void) {
        if tracker.isRunning {
            done(true)
            return
        }
        cameraBorrowed = true
        tracker.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            done(self?.tracker.isRunning ?? false)
        }
    }

    private func releaseCameraLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self = self, self.cameraBorrowed else { return }
            self.cameraBorrowed = false
            if !self.trackerOn && !self.guardOn && self.rps == nil && self.photoCount == nil { self.tracker.stop() }
        }
    }

    // MARK: Relógio de minuto (bichinho, agenda, tema)

    private func minuteTick(_ now: Date) {
        autonomyTick(now)
        if settings.petMode {
            pet.tick(awake: mode != .sleeping, charging: robot.charging)
            petNeeds(now)
        }
        updateTheme()
        updateDim()
        refreshAgenda(force: false)
        if now.timeIntervalSince(lastPull) > 600 {
            lastPull = now
            pullLists()
        }
    }

    private func updateTheme() {
        face.theme = FaceTheme.current(choice: settings.themeChoice, birthday: settings.birthday)
    }

    private func updateDim() {
        let h = Calendar.current.component(.hour, from: Date())
        face.dim = mode == .sleeping && (h >= 22 || h < 6)
    }

    private func petXP(_ n: Int) {
        guard settings.petMode, pet.gain(n) else { return }
        sfx.play(.levelUp)
        face.show(.love, for: 2.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self else { return }
            self.react(["Oba! Subi para o nível \(self.pet.level)!", "Nível \(self.pet.level)! Tô ficando mais esperto!"])
        }
    }

    private func petNeeds(_ now: Date) {
        guard mode == .idle, !quiet, activeGame == nil, rps == nil, simon == nil,
              now.timeIntervalSince(lastNeedy) > 30 * 60 else { return }
        if pet.hungry {
            lastNeedy = now
            face.show(.sad, for: 3)
            react(["Tô com fome de energia... me dá um lanchinho? É só dizer: toma energia.", "Minha energia tá baixinha. Me alimenta?"])
        } else if pet.lonely {
            lastNeedy = now
            face.show(.sad, for: 3)
            react(["Tô carente... faz um carinho em mim?", "Brinca comigo um pouquinho?"])
        }
    }

    func feedPet() {
        lastActivity = Date()
        if mode == .sleeping { wake() }
        pet.feed()
        face.play(.eat, symbol: "bolt.fill")
        for d in [1.5, 2.3, 3.1] { sfx.play(.chew, after: d) }
        if canMove { robot.play(.nod) }
        petXP(3)
        say(["Nham nham! Energia recarregada, obrigado!", "Hum, que energia gostosa! Valeu!"].randomElement() ?? "Nham nham!",
            emotion: .happy, listenAfter: false)
    }

    func cuddlePet() {
        lastActivity = Date()
        if mode == .sleeping { wake() }
        pet.cheer(15)
        face.show(.love, for: 3)
        sfx.play(.giggle)
        if canMove { robot.play(.wiggle) }
        petXP(2)
        say(["Ai, que carinho bom! Te adoro!", "Hehe, eu amo carinho!"].randomElement() ?? "Que carinho bom!", emotion: .love, listenAfter: false)
    }

    func sleepNow() {
        lastActivity = Date()
        conversation = false
        afterSpeech = { [weak self] in self?.goToSleep() }
        say("Tá bom. Boa soneca pra mim!", emotion: .sleepy, listenAfter: false)
    }

    // MARK: Agenda e listas

    private func refreshAgenda(force: Bool) {
        guard settings.useCalendar, agenda.eventsOK else { return }
        if force || Date().timeIntervalSince(agenda.lastRefresh) > 600 { agenda.refresh() }
    }

    func requestAgendaAccess(_ done: @escaping (String) -> Void) {
        agenda.requestEvents { [weak self] ev in
            self?.agenda.requestReminders { rem in
                self?.refreshAgenda(force: true)
                self?.pullLists()
                done("Agenda: \(ev ? "liberada" : "sem acesso"). Lembretes: \(rem ? "liberados" : "sem acesso").\((ev && rem) ? "" : " Libere em Ajustes do iPhone > Looi Livre.")")
            }
        }
    }

    private func applyListChange(name: String, add: [String], remove: [String], clear: Bool) {
        let list = Lists.name(name.isEmpty ? "compras" : name)
        lastListsPush = Date()
        if clear { lists.clear(list) }
        if !remove.isEmpty { lists.remove(remove, from: list) }
        let added = add.isEmpty ? [] : lists.add(add, to: list)
        guard settings.syncLists else { return }
        let push: () -> Void = { [weak self] in
            guard let self = self else { return }
            if clear { self.agenda.pushComplete(list: list, items: nil) }
            if !remove.isEmpty { self.agenda.pushComplete(list: list, items: remove) }
            if !added.isEmpty { self.agenda.pushAdd(list: list, items: added) }
        }
        if agenda.remindersOK {
            push()
        } else if !agenda.remindersAsked {
            agenda.requestReminders { ok in if ok { push() } }
        }
    }

    func removeListItem(_ list: String, _ item: String) {
        lastListsPush = Date()
        lists.remove([item], from: list)
        if settings.syncLists { agenda.pushComplete(list: list, items: [item]) }
    }

    private func pullLists() {
        guard settings.syncLists, agenda.remindersOK, Date().timeIntervalSince(lastListsPush) > 90 else { return }
        for name in lists.names {
            agenda.pull(list: name) { [weak self] items in
                guard let self = self, let items = items, Date().timeIntervalSince(self.lastListsPush) > 90 else { return }
                self.lists.replace(name, with: items)
            }
        }
    }

    // MARK: Bom dia e boa noite

    private func shouldAutoMorning(_ now: Date) -> Bool {
        let h = Calendar.current.component(.hour, from: now)
        return settings.autoMorning && h >= 5 && h < 11 && !quiet
            && UserDefaults.standard.string(forKey: "looi.lastMorning") != Companion.dayKey(now)
    }

    private func birthdayGreeting(_ now: Date) -> Bool {
        guard FaceTheme.isBirthday(settings.birthday, date: now),
              UserDefaults.standard.string(forKey: "looi.lastBirthday") != Companion.dayKey(now) else { return false }
        UserDefaults.standard.set(Companion.dayKey(now), forKey: "looi.lastBirthday")
        sfx.play(.win)
        face.show(.love, for: 3)
        if canMove { robot.play(.dance) }
        say("Feliz aniversário\(userNameSuffix)! Hoje o dia é todo seu! Muitas felicidades, saúde e conquistas!", emotion: .happy, listenAfter: false)
        return true
    }

    private func todaysReminders() -> String {
        reminders.items
            .filter { Calendar.current.isDateInToday($0.date) && !$0.isTimer }
            .map { "\($0.text) às \(Companion.clock($0.date))" }
            .joined(separator: "; ")
    }

    private func tomorrowsReminders() -> String {
        reminders.items
            .filter { Calendar.current.isDateInTomorrow($0.date) && !$0.isTimer }
            .map { $0.alarm ? "despertador às \(Companion.clock($0.date))" : "\($0.text) às \(Companion.clock($0.date))" }
            .joined(separator: "; ")
    }

    /// Resumo falado do dia: clima, agenda, lembretes, listas e uma notícia.
    func morningBriefing() {
        lastActivity = Date()
        UserDefaults.standard.set(Companion.dayKey(), forKey: "looi.lastMorning")
        if mode == .sleeping { wake() }
        listener.stop()
        conversation = false
        let go: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.refreshAgenda(force: true)
            let today = self.settings.useCalendar ? self.agenda.todayText() : ""
            let rems = self.todaysReminders()
            guard self.hasKey else {
                var t = "Bom dia\(self.userNameSuffix)!"
                t += today.isEmpty ? " Hoje sua agenda está livre." : " Hoje você tem: \(today)."
                if !rems.isEmpty { t += " Lembretes: \(rems)." }
                t += " Tenha um ótimo dia!"
                self.say(t, emotion: .happy, listenAfter: false)
                return
            }
            let birthday = FaceTheme.isBirthday(self.settings.birthday) ? " Hoje é o meu aniversário: comece me dando parabéns com alegria!" : ""
            let pendings = self.lists.lists.filter { !$0.value.isEmpty }.map { "\($0.key): \($0.value.joined(separator: ", "))" }.joined(separator: "; ")
            let prompt = """
            Faça agora o meu resumo de bom dia, falado, animado e em até 9 frases curtas, sem listas:\(birthday)
            1) Dê bom dia. 2) Pesquise no Google e diga a previsão do tempo de hoje em \(self.settings.city) (temperatura e chance de chuva). \
            3) Meus compromissos de hoje: \(today.isEmpty ? "nenhum" : today). 4) Meus lembretes de hoje: \(rems.isEmpty ? "nenhum" : rems). \
            5) Listas com itens pendentes: \(pendings.isEmpty ? "nenhuma" : pendings) (só mencione se houver). \
            6) Pesquise e conte uma notícia importante ou boa do Brasil de hoje. 7) Termine com uma frase curta de motivação.
            """
            self.briefingPending = true
            self.lastUserText = "bom dia"
            self.caption = "Bom dia! Preparando o resumo do dia…"
            self.setMode(.thinking)
            self.askBrain(prompt, image: nil, historyText: "Me dê o resumo de bom dia.")
        }
        if settings.useCalendar && !agenda.eventsAsked {
            agenda.requestEvents { _ in go() }
        } else {
            go()
        }
    }

    /// Rotina de boa noite: amanhã, despertador, apaga as luzes (atalho) e dorme.
    func goodNight() {
        lastActivity = Date()
        if mode == .sleeping { wake() }
        refreshAgenda(force: true)
        let tomorrow = settings.useCalendar ? agenda.tomorrowText() : ""
        let rems = tomorrowsReminders()
        var t = "Boa noite\(userNameSuffix)!"
        t += tomorrow.isEmpty ? " Amanhã sua agenda está livre." : " Amanhã você tem: \(tomorrow)."
        if !rems.isEmpty { t += " Lembretes de amanhã: \(rems)." }
        t += " Durma bem, eu também vou descansar."
        conversation = false
        if focus != nil { focus = nil }
        afterSpeech = { [weak self] in
            guard let self = self else { return }
            let sc = self.settings.nightShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
            self.goToSleep()
            if !sc.isEmpty {
                self.sleepOnReturn = true
                self.runHome(sc)
            }
        }
        say(t, emotion: .sleepy, listenAfter: false)
    }

    // MARK: Despertador

    private func startAlarm() {
        if activeGame != nil { activeGame = nil }
        endMiniGames()
        listener.stop()
        voice.stop()
        conversation = false
        afterSpeech = nil
        alarmRinging = true
        alarmStart = Date()
        alarmBeats = 0
        setMode(.idle)
        caption = "Toque na tela para desligar o despertador"
        stickyCaption = true
        alarmTimer?.invalidate()
        alarmTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { [weak self] _ in self?.alarmBeat() }
        alarmBeat()
    }

    private func alarmBeat() {
        guard alarmRinging else { return }
        if Date().timeIntervalSince(alarmStart) > 120 {
            stopAlarm(byUser: false)
            return
        }
        alarmBeats += 1
        sfx.play(.alarm, volume: 1.0, force: true)
        face.show(alarmBeats % 2 == 0 ? .surprised : .happy, for: 1.6)
        if robot.isReady {
            robot.setLight(alarmBeats % 2 == 1)
            if settings.allowMovement && !stayMode && alarmBeats % 4 == 1 { robot.play(.dance) }
        }
    }

    func stopAlarm(byUser: Bool, quiet silent: Bool = false) {
        guard alarmRinging else { return }
        alarmRinging = false
        alarmTimer?.invalidate()
        alarmTimer = nil
        if robot.isReady { robot.setLight(false) }
        stickyCaption = false
        caption = ""
        lastActivity = Date()
        guard !silent else { return }
        let h = Calendar.current.component(.hour, from: Date())
        if byUser && h >= 4 && h < 12 {
            morningBriefing()
        } else {
            say(byUser ? "Despertador desligado." : "Desliguei o despertador.", emotion: .happy, listenAfter: false)
        }
    }

    // MARK: Modo foco (Pomodoro)

    func startFocus(announce: Bool = true) {
        lastActivity = Date()
        if mode == .sleeping { wake() }
        let mins = max(1, settings.focusMinutes)
        focus = FocusState(resting: false, ends: Date().addingTimeInterval(mins * 60))
        if robot.isReady { robot.stop() }
        guard announce else { return }
        conversation = false
        say("Modo foco ligado! São \(Int(mins)) minutos de concentração. Vou ficar quietinho torcendo por você.", emotion: .happy, listenAfter: false)
    }

    func stopFocus(announce: Bool = true) {
        let had = focus != nil
        focus = nil
        guard announce else { return }
        conversation = false
        say(had ? "Modo foco encerrado." : "O modo foco já estava desligado.", emotion: .neutral, listenAfter: false)
    }

    func toggleFocus() {
        if focus == nil { startFocus() } else { stopFocus() }
    }

    private func focusTick(_ now: Date) {
        guard let f = focus, now >= f.ends, mode == .idle || mode == .sleeping, !alarmRinging else { return }
        if mode == .sleeping { wake() }
        if !f.resting {
            let mins = max(1, settings.breakMinutes)
            focus = FocusState(resting: true, ends: now.addingTimeInterval(mins * 60))
            sfx.play(.win, force: true)
            face.show(.happy, for: 3)
            if canMove { robot.play(.dance) }
            petXP(10)
            say("Parabéns, pomodoro concluído! Agora faça uma pausa de \(Int(mins)) minutos: levanta, estica o corpo e bebe uma água.",
                emotion: .happy, listenAfter: false)
        } else {
            focus = nil
            sfx.play(.tick, force: true)
            say("A pausa acabou! Quer mais um ciclo? É só dizer: modo foco.", emotion: .happy, listenAfter: false)
        }
    }

    // MARK: Modo vigia (Telegram)

    func startGuard(announce: Bool = true) {
        lastActivity = Date()
        guard settings.telegramReady || home.ready else {
            conversation = false
            say("Para o modo vigia me avisar, coloque a chave do Smart Life ou configure o Telegram nos Ajustes.", emotion: .confused, listenAfter: false)
            return
        }
        if mode == .sleeping { wake() }
        guardOn = true
        guardArmedAt = Date().addingTimeInterval(30)
        conversation = false
        if !tracker.isRunning { tracker.start() }
        sound.setEnabled(true)
        if robot.isReady { robot.stop() }
        guardNotify("🤖 Looi: modo vigia ligado às \(Companion.clock(Date())). Começo a vigiar em 30 segundos.")
        guard announce else { return }
        say(settings.telegramReady
            ? "Modo vigia ligado! Em 30 segundos começo a vigiar. Se alguém aparecer, te mando uma foto no Telegram."
            : "Modo vigia ligado! Em 30 segundos começo a vigiar. Se alguém aparecer, te aviso pelo app Smart Life.",
            emotion: .neutral, listenAfter: false)
    }

    func stopGuard(announce: Bool = true) {
        guard guardOn else {
            if announce { say("O modo vigia já estava desligado.", emotion: .neutral, listenAfter: false) }
            return
        }
        guardOn = false
        guardArmedAt = .distantFuture
        if !trackerOn && rps == nil && !cameraBorrowed { tracker.stop() }
        sound.setEnabled(settings.soundReactions)
        guardNotify("🤖 Looi: modo vigia desligado às \(Companion.clock(Date())).")
        guard announce else { return }
        conversation = false
        say("Modo vigia desligado. Que bom que você voltou!", emotion: .happy, listenAfter: false)
    }

    func toggleGuard() {
        if guardOn { stopGuard() } else { startGuard() }
    }

    private func guardSawFace() {
        let now = Date()
        guard now >= guardArmedAt, now.timeIntervalSince(lastGuardPhoto) > 60 else { return }
        lastGuardPhoto = now
        face.show(.surprised, for: 2)
        let token = settings.telegramToken
        let chat = settings.telegramChat
        let time = Companion.clock(now)
        guard settings.telegramReady else {
            guardNotify("👀 Alguém apareceu na frente do Looi às \(time).")
            return
        }
        tracker.snapshotHD(maxSide: 1280) { data in
            guard let d = data else {
                Telegram.sendMessage(token: token, chat: chat, text: "👀 Looi: alguém apareceu na frente da câmera às \(time).")
                return
            }
            Telegram.sendPhoto(token: token, chat: chat, jpeg: d, caption: "👀 Alguém apareceu na frente do Looi às \(time).")
        }
    }

    private func guardHeard(_ id: String) {
        let now = Date()
        guard now >= guardArmedAt, now.timeIntervalSince(lastGuardSound) > 60 else { return }
        let s = id.lowercased()
        var what: String?
        if let k = SoundSense.kind(of: id) {
            switch k {
            case .dog: what = "um cachorro latindo"
            case .door: what = "a campainha ou batidas na porta"
            case .alarm: what = "um alarme ou sirene"
            case .glass: what = "vidro quebrando"
            case .baby: what = "um bebê chorando"
            case .laughter: what = "risadas"
            default: what = nil
            }
        } else if s == "barulho" {
            what = "um barulho alto"
        } else if s.contains("speech") || s.contains("conversation") || s.contains("shout") || s.contains("yell") {
            what = "vozes"
        } else if s.contains("footstep") {
            what = "passos"
        } else if s.contains("door") {
            what = "uma porta"
        }
        guard let w = what else { return }
        lastGuardSound = now
        guardNotify("🔊 Looi: ouvi \(w) às \(Companion.clock(now)).")
    }

    private func guardNotify(_ text: String) {
        if settings.telegramReady {
            Telegram.sendMessage(token: settings.telegramToken, chat: settings.telegramChat, text: text)
        } else if home.ready {
            home.push("Looi - modo vigia", text)
        }
    }

    func testTelegram(_ done: @escaping (String) -> Void) {
        Telegram.sendMessage(token: settings.telegramToken, chat: settings.telegramChat,
                             text: "🤖 Oi! Aqui é o Looi. O modo vigia vai te avisar por aqui.") { ok, msg in
            done(ok ? "Mensagem enviada! Confira o Telegram." : "Não deu: \(msg)")
        }
    }

    // MARK: Professor de inglês e modo criança

    func setEnglish(_ on: Bool, announce: Bool = true) {
        englishMode = on
        listener.language = on ? "en-US" : "pt-BR"
        voice.englishMode = on
        guard announce else { return }
        if on {
            conversation = hasKey
            say("Let's practice English! Talk to me in English and I will help you. Tradução: Vamos praticar inglês! Fale comigo em inglês que eu te ajudo.",
                emotion: .happy, listenAfter: hasKey)
        } else {
            conversation = false
            say("Voltei para o português! Ótima aula, continue praticando.", emotion: .happy, listenAfter: false)
        }
    }

    func toggleEnglish() { setEnglish(!englishMode) }

    func setKidMode(_ on: Bool) {
        settings.kidMode = on
        conversation = false
        say(on ? "Modo criança ligado! Vamos brincar e aprender juntos!" : "Modo criança desligado.", emotion: .happy, listenAfter: false)
    }

    // MARK: Foto

    func takePhoto(announce: Bool = true) {
        lastActivity = Date()
        if mode == .sleeping { wake() }
        listener.stop()
        conversation = false
        withCamera { [weak self] ready in
            guard let self = self else { return }
            guard ready else {
                self.say("Não consegui abrir a câmera. Libere a câmera para o Looi Livre nos Ajustes do iPhone.", emotion: .sad, listenAfter: false)
                return
            }
            self.afterSpeech = { [weak self] in self?.photoCountdown(3) }
            self.say(announce ? "Olha pra mim e sorria! Vou contar até três." : "Sorria!", emotion: .happy, listenAfter: false)
        }
    }

    private func photoCountdown(_ n: Int) {
        if n > 0 {
            photoCount = n
            sfx.play(.tick, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in self?.photoCountdown(n - 1) }
            return
        }
        photoCount = 0
        let once = OnceFlag()
        let finish: (UIImage?) -> Void = { [weak self] img in
            guard once.take(), let self = self else { return }
            self.photoCount = nil
            guard let img = img else {
                self.say("Ops, a foto não saiu. Vamos tentar de novo?", emotion: .confused, listenAfter: false)
                return
            }
            self.sfx.play(.shutter, force: true)
            self.photoFlash = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.photoFlash = false }
            self.savePhoto(img)
        }
        tracker.capturePhoto(finish)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish(nil) }
    }

    private func savePhoto(_ img: UIImage) {
        let mine = gallery.save(img)
        let done: (Bool) -> Void = { [weak self] ok in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.petXP(2)
                self.releaseCameraLater()
                let text: String
                if ok && mine {
                    text = "Ficou ótima! Salvei na minha galeria e no app Fotos."
                } else if mine {
                    text = "Ficou ótima! Salvei na minha galeria. Para ir também para o app Fotos, libere em Ajustes do iPhone, Looi Livre, Fotos."
                } else if ok {
                    text = "Ficou ótima! Salvei no app Fotos."
                } else {
                    text = "Tirei a foto, mas não consegui salvar."
                }
                self.say(text, emotion: (ok || mine) ? .happy : .sad, listenAfter: false)
            }
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                done(false)
                return
            }
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAsset(from: img)
            }, completionHandler: { ok, _ in
                done(ok)
            })
        }
    }

    // MARK: Gestos da mão

    static func isWave(_ xs: [CGFloat]) -> Bool {
        guard xs.count >= 5, let mn = xs.min(), let mx = xs.max(), mx - mn > 0.12 else { return false }
        var changes = 0
        var dir: CGFloat = 0
        for i in 1..<xs.count {
            let d = xs[i] - xs[i - 1]
            if abs(d) < 0.025 { continue }
            let sign: CGFloat = d > 0 ? 1 : -1
            if dir != 0 && sign != dir { changes += 1 }
            dir = sign
        }
        return changes >= 2
    }

    private func handUpdate(_ h: HandInfo?) {
        if let g = rps {
            g.see(h?.shape)
            return
        }
        guard live == nil else { return }
        let now = Date()
        guard let h = h else {
            handShape = nil
            wrist.removeAll()
            return
        }
        guard settings.handGestures, activeGame == nil, simon == nil, numberGame == nil, !quiet, photoCount == nil,
              mode == .idle || mode == .speaking else { return }
        if h.shape != handShape {
            handShape = h.shape
            handSince = now
        }
        let held = now.timeIntervalSince(handSince)
        wrist.append((date: now, x: h.x))
        wrist = wrist.filter { now.timeIntervalSince($0.date) < 2.2 }

        switch h.shape {
        case .open:
            if Companion.isWave(wrist.map { $0.x }) && now.timeIntervalSince(lastWave) > 15 {
                lastWave = now
                wrist.removeAll()
                waveBack()
                return
            }
            let xs = wrist.suffix(6).map { $0.x }
            let spread = (xs.max() ?? 0) - (xs.min() ?? 0)
            if spread < 0.07 && held > 1.3 && now.timeIntervalSince(lastPalm) > 10 && now.timeIntervalSince(lastWave) > 3 {
                lastPalm = now
                palmStop()
            }
        case .thumbsUp:
            if held > 0.6 && now.timeIntervalSince(lastThumb) > 12 {
                lastThumb = now
                thumbsUp()
            }
        case .fist:
            if held > 0.9 && now.timeIntervalSince(lastFist) > 20 {
                lastFist = now
                fistBump()
            }
        case .ok:
            if held > 0.6 && mode == .idle && now.timeIntervalSince(lastOKSign) > 12 {
                lastOKSign = now
                face.show(.happy, for: 1.5)
                sfx.play(.pop)
                takePhoto(announce: false)
            }
        default:
            break
        }
    }

    private func waveBack() {
        guard mode == .idle else { return }
        lastActivity = Date()
        face.show(.happy, for: 2.5)
        if canMove { robot.play(.wiggle) }
        pet.cheer(3)
        react(["Oi, oi! Tchauzinho pra você também!", "Olá! Eu também tô acenando!", "Oiê!"])
    }

    private func palmStop() {
        lastActivity = Date()
        if robot.isExploring {
            robot.stop()
            face.show(.surprised, for: 1.5)
            react(["Tá bom, parei!", "Opa, parei!"])
        } else if mode == .speaking {
            voice.stop()
            afterSpeech = nil
            conversation = false
            caption = ""
            setMode(.idle)
            face.show(.surprised, for: 1.2)
        } else if mode == .idle {
            face.show(.happy, for: 2)
            sfx.play(.pop)
            react(["Bate aqui!", "Toca aqui!"])
        }
    }

    private func thumbsUp() {
        guard mode == .idle else { return }
        lastActivity = Date()
        face.show(.happy, for: 2.5)
        sfx.play(.pop)
        if robot.isReady && settings.allowMovement { robot.play(.nod) }
        react(["Joinha!", "Valeu!", "Beleza!"])
    }

    private func fistBump() {
        guard mode == .idle else { return }
        lastActivity = Date()
        face.show(.laugh, for: 2)
        sfx.play(.pop, after: 0.25)
        if canMove { robot.move(speed: 30, turn: 0, for: 0.25) }
        react(["Soquinho! Pou!", "Toca aqui, parceiro!"])
    }

    // MARK: Sorriso

    private func smileUpdate(_ smiling: Bool) {
        let now = Date()
        guard settings.smileMirror, activeGame == nil, rps == nil, simon == nil else { return }
        if smiling {
            smileStreak += 1
            seriousSince = nil
            if smileStreak >= 2 && mode == .idle && !quiet && !face.isActing && now.timeIntervalSince(lastSmileMirror) > 12 {
                lastSmileMirror = now
                face.show(.happy, for: 2.5)
                if now.timeIntervalSince(lastSmileLine) > 900 && Double.random(in: 0...1) < 0.35 {
                    lastSmileLine = now
                    react(["Adoro esse sorriso!", "Que sorriso bonito!", "Você sorriu, eu sorrio junto!"])
                }
            }
        } else {
            smileStreak = 0
            if seriousSince == nil { seriousSince = now }
            if let since = seriousSince, now.timeIntervalSince(since) > 25 * 60, now.timeIntervalSince(lastAskOK) > 3 * 3600,
               mode == .idle, !quiet, focus == nil, hasKey, settings.speakReactions {
                lastAskOK = now
                seriousSince = nil
                conversation = true
                face.show(.curious, for: 2)
                say("Ei, tá tudo bem? Você está sério faz um tempinho. Quer uma pausa, uma piada ou conversar?",
                    emotion: .curious, listenAfter: true)
            }
        }
    }

    // MARK: Sons do ambiente

    private static let soundCooldowns: [SoundSense.Kind: TimeInterval] = [
        .music: 150, .applause: 30, .laughter: 40, .dog: 180, .cat: 180, .baby: 300, .door: 60, .alarm: 60, .glass: 60
    ]

    private func soundHeard(_ id: String, _ confidence: Double) {
        let now = Date()
        if guardOn {
            guardHeard(id)
            return
        }
        guard settings.soundReactions, let kind = SoundSense.kind(of: id) else { return }
        guard mode == .idle || mode == .sleeping, !voice.isSpeaking, now.timeIntervalSince(sfx.lastPlay) > 3.5,
              now.timeIntervalSince(lastSpeechEnd) > 2, activeGame == nil, rps == nil, simon == nil, !quiet,
              photoCount == nil else { return }
        var hits = (soundHits[kind] ?? []).filter { now.timeIntervalSince($0) < (kind == .music ? 10 : 5) }
        hits.append(now)
        soundHits[kind] = hits
        let needed = kind == .music ? 4 : (kind == .baby ? 3 : 2)
        guard hits.count >= needed else { return }
        if let last = soundCooldown[kind], now.timeIntervalSince(last) < (Companion.soundCooldowns[kind] ?? 60) { return }
        guard now.timeIntervalSince(lastSoundReaction) > 8 else { return }
        soundCooldown[kind] = now
        lastSoundReaction = now
        soundHits[kind] = []
        reactToSound(kind)
    }

    private func reactToSound(_ kind: SoundSense.Kind) {
        let asleep = mode == .sleeping
        switch kind {
        case .music:
            guard !asleep else { return }
            face.play(.whistle)
            if canMove { robot.play(.dance) }
            if Double.random(in: 0...1) < 0.3 { react(["Adoro essa música!", "Que música boa, bora dançar!"]) }
        case .applause:
            guard !asleep else { return }
            face.show(.happy, for: 2.5)
            if robot.isReady && settings.allowMovement { robot.play(.nod) }
            react(["Obrigado, obrigado!", "Uau, palmas pra mim?"])
        case .laughter:
            guard !asleep else { return }
            face.play(.giggle)
            sfx.play(.giggle)
            react(["Hahaha, do que você tá rindo?", "Hehe, sua risada é contagiante!"])
        case .dog:
            guard !asleep else { return }
            face.show(.surprised, for: 2)
            react(["Au au! Tem um cachorro aí?", "Ouvi um au au!"])
        case .cat:
            guard !asleep else { return }
            face.show(.love, for: 2)
            react(["Miau! Ouvi um gatinho!", "Tem um gatinho por aí?"])
        case .baby:
            if asleep { wake() }
            face.show(.sad, for: 3)
            react(["Ouvi um bebê chorando... tá tudo bem?"])
        case .door:
            if asleep { wake() }
            face.show(.surprised, for: 2)
            react(["Acho que tem alguém na porta!", "Ding dong! Vai lá ver quem é."])
        case .alarm:
            if asleep { wake() }
            face.show(.scared, for: 3)
            react(["Opa, tem um alarme tocando! Vai ver o que é."])
        case .glass:
            face.show(.scared, for: 2.5)
            react(["Eita! Algo quebrou?"])
        }
    }

    private func loudHeard() {
        let now = Date()
        if guardOn {
            guardHeard("barulho")
            return
        }
        guard settings.soundReactions, mode == .idle || mode == .sleeping, !voice.isSpeaking,
              now.timeIntervalSince(sfx.lastPlay) > 3, now.timeIntervalSince(lastSpeechEnd) > 2,
              now.timeIntervalSince(lastLoud) > 30, activeGame == nil, rps == nil, simon == nil, !quiet, photoCount == nil else { return }
        lastLoud = now
        if mode == .sleeping { setMode(.idle) }
        face.show(.scared, for: 2.5)
        if canMove { robot.play(.back) }
        react(["Ai, que susto!", "Eita! Que barulho foi esse?"])
    }

    // MARK: Jogos novos

    func endMiniGames() {
        rps?.stop()
        rps = nil
        simon?.stop()
        simon = nil
        numberGame = nil
        tracker.setHands(settings.handGestures)
        if cameraBorrowed { releaseCameraLater() }
        lastActivity = Date()
        if mode == .speaking {
            voice.stop()
            setMode(.idle)
        }
    }

    private func prepareGame() {
        lastActivity = Date()
        if mode == .sleeping { wake() }
        if activeGame != nil { activeGame = nil }
        if rps != nil || simon != nil { endMiniGames() }
        numberGame = nil
        listener.stop()
        voice.stop()
        robot.stop()
        conversation = false
        afterSpeech = nil
        caption = ""
        setMode(.idle)
    }

    func startRPS() {
        prepareGame()
        let g = RPSGame()
        g.onEvent = { [weak self] e in self?.rpsEvent(e) }
        rps = g
        tracker.setHands(true)
        withCamera { [weak self] ok in
            guard let self = self, self.rps === g else { return }
            g.start()
            self.say(ok ? "Pedra, papel e tesoura! Melhor de três. Mostre a mão para a câmera quando aparecer o já!"
                        : "Preciso da câmera para ver sua mão. Libere a câmera nos Ajustes do iPhone.",
                     emotion: .happy, listenAfter: false)
        }
    }

    private func rpsEvent(_ e: RPSEvent) {
        guard let g = rps else { return }
        switch e {
        case .countdown:
            sfx.play(.tick, force: true)
        case .go:
            sfx.play(.pop, force: true)
        case .noHand:
            say("Não vi sua mão! Mostre bem pra câmera.", emotion: .confused, listenAfter: false)
        case .round(let text):
            if robot.isReady && settings.allowMovement { robot.play(.nod) }
            say(text, emotion: .happy, listenAfter: false)
        case .over(let won, let text):
            if won { sfx.play(.win, force: true) } else if canMove { robot.play(.dance) }
            petXP(5)
            say(text, emotion: won ? .happy : .laugh, listenAfter: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
                guard let self = self, self.rps === g else { return }
                self.endMiniGames()
            }
        }
    }

    func startSimon() {
        prepareGame()
        let g = SimonGame()
        g.onEvent = { [weak self] e in self?.simonEvent(e) }
        simon = g
        g.start()
        say("Jogo da memória! Eu acendo as cores e você repete tocando nos quadrados.", emotion: .happy, listenAfter: false)
    }

    private func simonEvent(_ e: SimonEvent) {
        switch e {
        case .tone(let i):
            let pads: [SoundFX.Kind] = [.pad0, .pad1, .pad2, .pad3]
            sfx.play(pads[max(0, min(3, i))], force: true)
        case .success(let level):
            if level % 3 == 0 {
                sfx.play(.levelUp, after: 0.35, volume: 0.6)
                if robot.isReady && settings.allowMovement { robot.play(.nod) }
            }
        case .fail(let score):
            sfx.play(.fail, force: true)
            petXP(min(10, max(1, score)))
            let text = score >= 8 ? "Uau, \(score) níveis! Você tem uma memória incrível!"
                : (score >= 4 ? "Muito bem, \(score) níveis! Quer tentar de novo?" : "Errou! Você fez \(score). Bora de novo?")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.say(text, emotion: score >= 4 ? .happy : .laugh, listenAfter: false)
            }
        }
    }

    func restartSimon() {
        startSimon()
    }

    func startNumberGame() {
        prepareGame()
        numberGame = (target: Int.random(in: 1...100), tries: 0)
        conversation = true
        stickyCaption = false
        say("Pensei num número de 1 a 100. Tenta adivinhar! Eu digo se é maior ou menor.", emotion: .happy, listenAfter: true)
    }

    static func parseNumber(_ s: String) -> Int? {
        if let run = s.split(whereSeparator: { !($0.isASCII && $0.isNumber) }).first, let n = Int(run) { return n }
        let words: [String: Int] = [
            "zero": 0, "um": 1, "uma": 1, "dois": 2, "duas": 2, "tres": 3, "quatro": 4, "cinco": 5, "seis": 6, "sete": 7,
            "oito": 8, "nove": 9, "dez": 10, "onze": 11, "doze": 12, "treze": 13, "catorze": 14, "quatorze": 14, "quinze": 15,
            "dezesseis": 16, "dezessete": 17, "dezoito": 18, "dezenove": 19, "vinte": 20, "trinta": 30, "quarenta": 40,
            "cinquenta": 50, "sessenta": 60, "setenta": 70, "oitenta": 80, "noventa": 90, "cem": 100, "cento": 100
        ]
        var total = 0
        var found = false
        for w in s.split(separator: " ") {
            if let v = words[String(w)] {
                total += v
                found = true
            }
        }
        return found ? total : nil
    }

    private func handleNumberGuess(_ text: String) -> Bool {
        guard var g = numberGame else { return false }
        let s = Companion.norm(text)
        if ["desisto", "parar", "chega", "sair", "tchau", "cansei"].contains(where: { s.contains($0) }) || s == "para" {
            numberGame = nil
            conversation = false
            say("Tudo bem! O número era \(g.target).", emotion: .neutral, listenAfter: false)
            return true
        }
        guard let n = Companion.parseNumber(s) else {
            say("Não entendi o número. Fala só o número, tipo quarenta e dois.", emotion: .confused, listenAfter: true)
            return true
        }
        g.tries += 1
        if n == g.target {
            numberGame = nil
            conversation = false
            sfx.play(.win)
            if canMove { robot.play(.dance) }
            petXP(5)
            say("Acertou! Era \(n)! Você conseguiu em \(g.tries) \(g.tries == 1 ? "tentativa" : "tentativas").", emotion: .happy, listenAfter: false)
        } else {
            numberGame = g
            let hint = n < g.target ? "É maior que \(n)." : "É menor que \(n)."
            say(g.tries >= 7 ? hint + " Tá quase!" : hint, emotion: .curious, listenAfter: true)
        }
        return true
    }

    /// Jogos e histórias conduzidos pela IA.
    func startTalkGame(_ kind: String) {
        prepareGame()
        guard hasKey else {
            startListening()
            return
        }
        let prompt: String
        let label: String
        var keep = true
        switch kind {
        case "charadas":
            prompt = "Vamos brincar de charadas! Diga uma charada divertida de cada vez (do tipo \"o que é, o que é\"), espere minha resposta, diga se acertei ou dê uma dica se eu pedir, e conte os pontos. Depois de 5 charadas, diga o placar final."
            label = "Charadas!"
        case "historia":
            prompt = "Vamos criar uma história juntos! Comece uma história curta, original e divertida em 2 ou 3 frases e me pergunte o que acontece depois. Continue com o que eu disser, sempre terminando com uma pergunta. Depois de umas 6 rodadas, dê um final bonito."
            label = "História juntos!"
        default:
            prompt = "Conte uma história curta e original, de 8 a 12 frases, \(settings.kidMode ? "para uma criança, com uma mensagem bonita no final" : "divertida e criativa"). Nesta resposta você pode falar mais de 3 frases."
            label = "Era uma vez…"
            keep = false
        }
        conversation = keep
        lastUserText = prompt
        caption = label
        setMode(.thinking)
        askBrain(prompt, image: nil)
    }
}

// MARK: - 3.1: Smart Life direto

extension Companion {
    /// "Liga a luz da sala", "apaga todas as luzes": resolve na hora, sem IA.
    private func handleSmartHome(_ s: String) -> Bool {
        guard home.ready, !home.devices.isEmpty, !englishMode else { return false }
        let w = Set(SmartLife.words(s))
        let off = w.contains { ["desliga", "desligar", "desligue", "apaga", "apagar", "apague"].contains($0) }
        let on = !off && w.contains { ["liga", "ligar", "ligue", "acende", "acender", "acenda"].contains($0) }
        guard on || off else { return false }
        // Pedidos com cor, brilho, horário etc. ficam com a IA.
        let complex = ["%", "cor", "azul", "vermelh", "verde", "amarel", "roxo", "rosa", "laranja", "branc", "brilho",
                       "temperatura", "graus", "modo", "minuto", "hora", "quando", "depois", "velocidade", "metade", "fraco", "forte"]
        if s.rangeOfCharacter(from: .decimalDigits) != nil || complex.contains(where: { s.contains($0) }) { return false }
        if s.contains("farol") || s.contains("lanterna") { return false }
        let found = home.match(s)
        guard !found.isEmpty else { return false }
        setMode(.thinking)
        let job = TaskCounter()
        job.pending = found.count
        let finish: () -> Void = { [weak self] in
            self?.homeDone(found, on: on, problems: job.problems)
        }
        for d in found {
            guard d.online else {
                job.problems.append("\(d.name) está offline")
                job.pending -= 1
                continue
            }
            home.power(d, on: on) { ok, msg in
                if !ok { job.problems.append(msg.isEmpty ? d.name : "\(d.name): \(msg)") }
                job.pending -= 1
                if job.pending == 0 { finish() }
            }
        }
        if job.pending == 0 { finish() }
        return true
    }

    private func homeDone(_ devs: [SLDevice], on: Bool, problems: [String]) {
        guard mode == .thinking else { return }
        if problems.isEmpty {
            let lights = devs.allSatisfy { $0.isLight }
            let verb = lights ? (on ? "acendi" : "apaguei") : (on ? "liguei" : "desliguei")
            let what = devs.count == 1 ? devs[0].name : "\(devs.count) \(lights ? "luzes" : "aparelhos")"
            sfx.play(.pop)
            petXP(1)
            say("Pronto, \(verb) \(what).", emotion: .happy, listenAfter: conversation)
        } else {
            say("Não consegui: " + problems.prefix(3).joined(separator: "; ") + ".", emotion: .confused, listenAfter: false)
        }
    }

    /// Executa os comandos que a IA mandou (campo "dispositivos").
    private func runDeviceCommands(_ cmds: [(id: String, props: [String: Any])], _ done: @escaping ([String]) -> Void) {
        let job = TaskCounter()
        var jobs: [(dev: SLDevice, props: [String: Any])] = []
        for c in cmds {
            guard let dev = home.device(c.id) else {
                job.problems.append("não achei o aparelho \(c.id)")
                continue
            }
            guard dev.online else {
                job.problems.append("\(dev.name) está offline")
                continue
            }
            jobs.append((dev: dev, props: c.props))
        }
        if jobs.isEmpty {
            done(job.problems)
            return
        }
        job.pending = jobs.count
        let step: () -> Void = {
            job.pending -= 1
            if job.pending == 0 { done(job.problems) }
        }
        for item in jobs {
            let props = item.props
            let go: (SLDevice) -> Void = { [weak self] d in
                guard let self = self else { return }
                let prep = self.home.prepare(d, props)
                job.problems += prep.problems
                guard !prep.values.isEmpty else {
                    step()
                    return
                }
                self.home.set(d.id, prep.values) { ok, msg in
                    if !ok { job.problems.append("\(d.name): \(msg)") }
                    step()
                }
            }
            if item.dev.props.isEmpty {
                let original = item.dev
                home.loadModel(original.id) { [weak self] _ in
                    go(self?.home.device(original.id) ?? original)
                }
            } else {
                go(item.dev)
            }
        }
    }

    func syncSmartLife(_ done: @escaping (String) -> Void) {
        home.key = settings.tuyaKey
        home.sync(done)
    }

    func toggleDevice(_ id: String, _ done: @escaping (String) -> Void) {
        guard let d = home.device(id) else { return }
        let on = !(d.isOn ?? false)
        home.power(d, on: on) { ok, msg in
            done(ok ? "\(d.name): \(on ? "ligado" : "desligado")." : msg)
        }
    }
}

// MARK: - 3.3: ouvir sem falhar

extension Companion {
    /// O Ditado do iPhone está desligado: avisa uma vez, com o caminho para ligar.
    private func dictationWarning() {
        guard !warnedDictation else { return }
        warnedDictation = true
        guard mode == .idle || mode == .sleeping else { return }
        if mode == .sleeping { wake() }
        let fallback = listener.fallbackAvailable
            ? " Enquanto isso, toque na tela para falar comigo."
            : ""
        say("Para eu ouvir o Hey Looi, ative o Ditado do iPhone: Ajustes, Geral, Teclado, Ativar Ditado." + fallback,
            emotion: .confused, listenAfter: false)
    }

    /// Reserva: a IA transcreve o áudio gravado e o robô segue normalmente.
    private func transcribeAndHear(_ wav: Data) {
        setMode(.thinking)
        caption = "Entendendo…"
        let model = "gemini-3.5-flash-lite"
        brain.transcribe(key: settings.geminiKey, model: model, wav: wav, english: englishMode) { [weak self] text in
            guard let self = self, self.mode == .thinking else { return }
            if text.isEmpty {
                self.conversation = false
                self.caption = ""
                self.setMode(.idle)
            } else {
                self.heard(text)
            }
        }
    }
}

// MARK: - 3.5: conversa ao vivo (Gemini Live)

extension Companion {
    var liveAvailable: Bool {
        settings.liveMode && !liveFailed && live == nil
            && !settings.geminiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Volta a tentar a conversa ao vivo (depois de uma falha).
    func retryLive() {
        liveFailed = false
        liveStatus = ""
    }

    private var liveModels: [String] {
        let chosen = settings.liveModel.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = [chosen.isEmpty ? "gemini-3.8-live" : chosen]
        for m in ["gemini-3.8-live", "gemini-3.1-flash-live-preview"] where !list.contains(m) { list.append(m) }
        return list
    }

    private func makeLiveSession() -> LiveSession {
        LiveSession(key: settings.geminiKey, models: liveModels, system: livePrompt(),
                    voice: settings.geminiVoice, tools: liveTools())
    }

    /// Usa a conexão que já está aberta (rápido) ou cria uma nova.
    private func takeLiveSession() -> LiveSession {
        if let w = warmLive, w.isReady, Date().timeIntervalSince(warmCreatedAt) < 9 * 60 {
            warmLive = nil
            liveWarmReady = false
            return w
        }
        dropWarmLive()
        return makeLiveSession()
    }

    private func dropWarmLive() {
        warmLive?.stop()
        warmLive = nil
        liveWarmReady = false
    }

    /// Mantém uma conexão ao vivo aberta enquanto o robô espera (renova a cada ~8 minutos).
    private func keepLiveWarm() {
        if liveFailed && Date().timeIntervalSince(liveFailedAt) > 30 * 60 {
            // 4.0: tenta de novo sozinho de vez em quando (sem avisar), caso o problema tenha passado.
            liveFailed = false
            warmFailures = 0
        }
        guard settings.liveMode, !liveFailed, appActive, live == nil, warmFailures < 3, Date() >= nextWarmAt,
              !settings.geminiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if !settings.liveMode || settings.geminiKey.isEmpty { dropWarmLive() }
            return
        }
        if let w = warmLive {
            let age = Date().timeIntervalSince(warmCreatedAt)
            if (w.isReady && age < 8 * 60) || (!w.isReady && age < 20) { return }
            dropWarmLive()
        }
        let s = makeLiveSession()
        s.onEvent = { [weak self, weak s] e in
            guard let self = self, let s = s else { return }
            if self.live === s {
                self.liveEvent(e, s)
            } else if self.warmLive === s {
                self.warmEvent(e, s)
            }
        }
        warmLive = s
        warmCreatedAt = Date()
        s.connectOnly()
    }

    private func warmEvent(_ e: LiveSession.Event, _ s: LiveSession) {
        switch e {
        case .ready:
            if warmFailures > 0 || liveStatus.isEmpty { Diag.log("Ao vivo conectou: \(s.connectedInfo)") }
            warmFailures = 0
            liveWarmReady = true
            liveStatus = "Conversa ao vivo funcionando: \(s.connectedInfo) (conexão aberta, esperando)."
        case .closed(let error):
            let wasReady = s.isReady
            warmLive = nil
            liveWarmReady = false
            if wasReady {
                // Se o servidor fecha conexões paradas logo, espera mais antes de reabrir (economiza).
                if Date().timeIntervalSince(warmCreatedAt) < 120 {
                    warmBackoff = min(600, max(30, warmBackoff * 2))
                    nextWarmAt = Date().addingTimeInterval(warmBackoff)
                } else {
                    warmBackoff = 0
                }
            } else {
                warmFailures += 1
                if let err = error {
                    Diag.log("Ao vivo não conectou: \(err)")
                    liveStatus = "A conversa ao vivo não conectou: \(err)"
                    if warmFailures >= 2 {
                        liveFailed = true
                        liveStatus += " Estou usando o modo normal."
                    }
                }
            }
        default:
            break
        }
    }

    private func beginLive(_ session: LiveSession, preroll: Data?) {
        guard live == nil else { return }
        guard permissionsOK else {
            session.stop()
            ensurePermissions { [weak self] ok in
                guard let self = self else { return }
                if ok {
                    let s = self.takeLiveSession()
                    s.prepareAudio()
                    self.beginLive(s, preroll: nil)
                } else {
                    self.startListening()
                }
            }
            return
        }
        listener.stop()
        voice.stop()
        afterSpeech = nil
        conversation = true
        stickyCaption = false
        caption = "Pode falar…"
        liveUser = ""
        liveModelText = ""
        liveAfter = []
        setMode(.listening)
        liveActive = true
        session.onEvent = { [weak self, weak session] e in
            guard let self = self, let s = session, self.live === s else { return }
            self.liveEvent(e, s)
        }
        live = session
        session.activate(preroll: preroll)
        armLiveIdle(15)
    }

    /// Encerra a conversa ao vivo e volta a esperar o "Hey Looi".
    func endLive() {
        guard let s = live else { return }
        live = nil
        s.stop()
        finishLive()
    }

    private func finishLive() {
        liveIdleWork?.cancel()
        liveActive = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.keepLiveWarm() }
        conversation = false
        if !stickyCaption { caption = "" }
        if mode == .listening || mode == .speaking || mode == .thinking { setMode(.idle) }
        let actions = liveAfter
        liveAfter = []
        actions.forEach { $0() }
    }

    private func armLiveIdle(_ seconds: TimeInterval) {
        liveIdleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let l = self.live, !l.playing else { return }
            self.endLive()
        }
        liveIdleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func liveEvent(_ e: LiveSession.Event, _ s: LiveSession) {
        lastActivity = Date()
        switch e {
        case .ready:
            liveStatus = "Conversa ao vivo funcionando: \(s.connectedInfo)" + (s.echoCancel ? ", com cancelamento de eco." : ".")
        case .userText(let t):
            liveUser = t
            caption = t
            armLiveIdle(15)
            if mode != .speaking { setMode(.listening) }
        case .modelText(let t):
            liveModelText = t
            caption = t
        case .speaking(let on):
            if on {
                liveIdleWork?.cancel()
                face.speakingEmotion = Companion.guessEmotion(liveModelText)
                setMode(.speaking)
            } else {
                setMode(.listening)
                if !liveAfter.isEmpty {
                    endLive()
                } else {
                    armLiveIdle(12)
                }
            }
        case .turnComplete:
            let u = liveUser.trimmingCharacters(in: .whitespaces)
            let m = liveModelText.trimmingCharacters(in: .whitespaces)
            if !u.isEmpty { history.append(ChatTurn(fromUser: true, text: u)) }
            if !m.isEmpty { history.append(ChatTurn(fromUser: false, text: m)) }
            trimHistory()
            if Companion.isGoodbye(u) { liveAfter.append({}) }
            liveUser = ""
            liveModelText = ""
            petXP(1)
            if !s.playing && !liveAfter.isEmpty { endLive() }
        case .interrupted:
            setMode(.listening)
        case .toolCall(let id, let name, let args):
            handleLiveTool(id: id, name: name, args: args, session: s)
        case .closed(let error):
            let wasReady = s.isReady
            live = nil
            if let err = error, !wasReady {
                // Não conectou: usa o modo normal e avisa nos Ajustes.
                Diag.log("Ao vivo não conectou: \(err)")
                liveFailed = true
                liveStatus = "A conversa ao vivo não conectou: \(err). Estou usando o modo normal."
                liveIdleWork?.cancel()
                liveActive = false
                setMode(.idle)
                conversation = true
                startListening()
            } else {
                if let err = error {
                    Diag.log("Ao vivo caiu: \(err)")
                    liveStatus = "A conversa ao vivo caiu: \(err)"
                }
                finishLive()
            }
        }
    }

    static func guessEmotion(_ t: String) -> Emotion {
        let s = norm(t)
        if s.contains("haha") || s.contains("hehe") || s.contains("kkk") { return .laugh }
        if s.contains("que pena") || s.contains("triste") || s.contains("sinto muito") { return .sad }
        if s.contains("uau") || s.contains("nossa") || s.contains("serio") { return .surprised }
        if s.contains("hmm") || s.contains("deixa eu ver") { return .thinking }
        return .happy
    }

    // MARK: Funções que a IA pode usar

    private func fn(_ name: String, _ description: String, _ props: [String: [String: Any]] = [:], required: [String] = []) -> [String: Any] {
        var d: [String: Any] = ["name": name, "description": description]
        if !props.isEmpty {
            var params: [String: Any] = ["type": "OBJECT", "properties": props]
            if !required.isEmpty { params["required"] = required }
            d["parameters"] = params
        }
        return d
    }

    private func liveTools() -> [[String: Any]] {
        let str: (String) -> [String: Any] = { ["type": "STRING", "description": $0] }
        let enumStr: ([String], String) -> [String: Any] = { ["type": "STRING", "enum": $0, "description": $1] }
        var f: [[String: Any]] = [
            fn("mover_robo", "Mexe o corpo do robô.", ["acao": enumStr(["explorar", "mapear_mesa", "ir_para_centro", "sim", "nao", "olhar_em_volta", "dancar", "rebolar", "girar", "frente", "tras", "olhar_cima", "olhar_baixo", "animado", "parar", "ficar_parado", "pode_andar"], "O movimento")], required: ["acao"]),
            fn("farol", "Liga ou desliga o farol (lanterna) do corpo do robô.", ["ligar": ["type": "BOOLEAN"]], required: ["ligar"]),
            fn("lembrete", "Cria um lembrete.", ["texto": str("O que lembrar"), "quando": str("Data e hora AAAA-MM-DDTHH:MM:SS (horário local)")], required: ["texto", "quando"]),
            fn("timer", "Cria um timer.", ["segundos": ["type": "INTEGER"]], required: ["segundos"]),
            fn("despertador", "Marca o despertador (o robô toca alarme, dança e acende o farol).", ["quando": str("Data e hora AAAA-MM-DDTHH:MM:SS")], required: ["quando"]),
            fn("lista", "Mexe numa lista (compras, tarefas...).", ["nome": str("Nome da lista, ex.: compras"),
                                                                    "adicionar": ["type": "ARRAY", "items": ["type": "STRING"]],
                                                                    "remover": ["type": "ARRAY", "items": ["type": "STRING"]],
                                                                    "limpar": ["type": "BOOLEAN"]], required: ["nome"]),
            fn("agenda_criar", "Cria um compromisso na agenda do iPhone.", ["titulo": str("Título"), "inicio": str("AAAA-MM-DDTHH:MM:SS"), "fim": str("AAAA-MM-DDTHH:MM:SS (opcional)")], required: ["titulo", "inicio"]),
            fn("guardar_memoria", "Guarda um fato importante sobre a pessoa.", ["fato": str("O fato")], required: ["fato"]),
            fn("jogo", "Abre um jogo na tela (depois que você terminar de falar).", ["nome": enumStr(["pong", "quebra_blocos", "estrelas", "pedra_papel_tesoura", "memoria", "adivinhe_numero"], "O jogo")], required: ["nome"]),
            fn("acao_especial", "Ações do robô que acontecem depois que você terminar de falar.", ["acao": enumStr(["tirar_foto", "dormir", "boa_noite", "modo_foco", "parar_foco", "modo_vigia", "parar_vigia", "modo_crianca", "sair_modo_crianca", "resumo_bom_dia"], "A ação")], required: ["acao"]),
            fn("ver_camera", "Olha pela câmera frontal e recebe a imagem (para descrever o que vê ou ler um texto).", ["ler_texto": ["type": "BOOLEAN", "description": "true para ler papel, rótulo ou tela"]]),
            fn("encerrar_conversa", "Encerra a conversa (use quando a pessoa se despedir).")
        ]
        if home.ready && !home.devices.isEmpty {
            f.append(fn("controlar_aparelho", "Controla um aparelho do Smart Life.", ["id": str("Id curto do aparelho, ex.: d1"),
                                                                                     "propriedades": str("JSON com códigos e valores, ex.: {\"switch_led\": true, \"bright_value\": 500}")], required: ["id", "propriedades"]))
        }
        if !settings.homeShortcuts.isEmpty {
            f.append(fn("atalho_casa", "Roda um atalho do iPhone (casa inteligente).", ["nome": enumStr(settings.homeShortcuts, "Nome do atalho")], required: ["nome"]))
        }
        var tools: [[String: Any]] = [["functionDeclarations": f]]
        if settings.webSearch { tools.append(["googleSearch": [String: Any]()]) }
        return tools
    }

    private func livePrompt() -> String {
        let name = settings.robotName.trimmingCharacters(in: .whitespaces).isEmpty ? "Looi" : settings.robotName
        let user = settings.userName.trimmingCharacters(in: .whitespaces)
        let df = DateFormatter()
        df.locale = Locale(identifier: "pt_BR")
        df.dateFormat = "EEEE, d 'de' MMMM 'de' yyyy, HH:mm"
        var status = robot.isReady ? "corpo conectado" : "corpo desconectado (só o rosto funciona)"
        if let b = robot.battery { status += ", bateria do corpo \(b)%" }
        let memories = settings.memories.suffix(25).map { "- \($0)" }.joined(separator: "\n")
        var p = """
        Você é \(name), um robô de mesa LOOI. Seu corpo é uma base com esteiras que anda, gira e inclina a cabeça; seu rosto são dois olhos animados na tela de um iPhone.
        Personalidade: \(settings.personality)
        """
        if !user.isEmpty { p += "\nA pessoa com quem você conversa se chama \(user)." }
        p += "\nAgora é \(df.string(from: Date())). Estado: \(status). Cidade da pessoa: \(settings.city)."
        if !memories.isEmpty { p += "\nCoisas que você lembra sobre a pessoa:\n\(memories)" }
        p += """

        COMO CONVERSAR (você ouve a voz da pessoa e responde falando):
        - \(englishMode ? "MODO PROFESSOR DE INGLÊS: converse em inglês simples, corrija os erros com gentileza e, no fim de cada fala, traduza tudo para o português do Brasil." : "Fale em português do Brasil, com sotaque brasileiro, de forma natural, animada e curta (1 a 3 frases), como um robozinho de estimação simpático.")
        - Te chamam de "\(name)", "Hey \(name)" ou "Ei \(name)". Se a pessoa só te chamou, responda curto, tipo "Oi! Pode falar."
        - Responda rápido e direto. Se não entendeu, peça para repetir.
        - Para agir no mundo, use as funções (mexer o corpo, farol, lembrete, timer, despertador, lista, agenda, memória, jogos, foto, câmera, casa). Depois de usar uma função, diga em poucas palavras o que fez.
        - Se perguntarem o que você está vendo, ou pedirem para ler algo, use ver_camera.
        - Quiz, charadas, adivinhações e histórias: conduza você mesmo, falando.
        - Quando a pessoa se despedir ou disser que é só isso, despeça-se e use encerrar_conversa.
        """
        if settings.webSearch {
            p += "\n- Você TEM a pesquisa do Google: use para clima, notícias, resultados, preços e qualquer fato atual. Nunca diga que não tem internet."
        }
        if !robot.isReady { p += "\n- O corpo está desconectado: você não consegue se mexer nem acender o farol agora." }
        if stayMode { p += "\n- Você está no modo FICAR: não ande nem gire." }
        if !settings.allowMovement { p += "\n- O movimento está desligado: não use mover_robo." }
        p += "\n- Lembretes e timers ativos: \(reminders.summary)."
        p += "\n- Agenda do iPhone: \(settings.useCalendar ? agenda.summary : "desligada nos ajustes")."
        p += "\n- Listas: \(lists.summary)."
        p += "\n- Mapa da mesa (feito por você explorando): \(robot.map.summary). Para mapear ou ir ao centro, use mover_robo com mapear_mesa ou ir_para_centro."
        if home.ready && !home.devices.isEmpty {
            p += "\n- CASA INTELIGENTE (Smart Life). Aparelhos:\n\(home.promptSummary)"
            p += "\n- Para controlar, use controlar_aparelho com o id curto e um JSON com os códigos de \"controles\" (ex.: {\"switch_led\": false}). Brilho em %: converta para a faixa. Cor: work_mode \"colour\" e o código de cor como texto JSON {\"h\":0-360,\"s\":0-1000,\"v\":0-1000}. Se estiver OFFLINE, avise. Para saber se algo está ligado, use os valores de \"agora\"."
        }
        if settings.petMode { p += "\n- Você também é um bichinho virtual: \(pet.summary)." }
        if let f = focus, !f.resting { p += "\n- A pessoa está no modo foco: seja bem breve." }
        if settings.kidMode {
            p += "\n- MODO CRIANÇA: você conversa com uma criança. Palavras simples, carinho, nada impróprio ou assustador."
        }
        return p
    }

    private func handleLiveTool(id: String, name: String, args: [String: Any], session s: LiveSession) {
        let ok: [String: Any] = ["ok": true]
        func reply(_ r: [String: Any]) { s.respond(id: id, name: name, result: r) }
        func later(_ action: @escaping () -> Void) { liveAfter.append(action) }
        let t: (String) -> String = { Brain.text(args[$0]) }

        switch name {
        case "mover_robo":
            let a = Companion.norm(t("acao"))
            switch a {
            case "parar":
                robot.stop()
                reply(ok)
            case "ficar_parado":
                setStay(true)
                reply(ok)
            case "pode_andar":
                setStay(false)
                reply(ok)
            case "mapear_mesa":
                guard robot.isReady else { reply(["ok": false, "motivo": "o corpo está desconectado"]); return }
                later { [weak self] in
                    self?.stayMode = false
                    self?.robot.mapTable()
                }
                reply(["ok": true, "info": "Vou mapear a mesa por até 2 minutos e meio e depois ir para o centro."])
            case "ir_para_centro":
                guard robot.isReady else { reply(["ok": false, "motivo": "o corpo está desconectado"]); return }
                reply(robot.goToCenter() ? ok : ["ok": false, "motivo": "ainda não tenho o mapa da mesa"])
            default:
                guard robot.isReady else { reply(["ok": false, "motivo": "o corpo está desconectado"]); return }
                guard settings.allowMovement, let g = LooiGesture.from(action: a) else {
                    reply(["ok": false, "motivo": "movimento desligado ou desconhecido"])
                    return
                }
                if g == .explore { stayMode = false }
                if !stayMode || !g.movesBase { robot.play(g) }
                reply(ok)
            }
        case "farol":
            guard robot.isReady else { reply(["ok": false, "motivo": "o corpo está desconectado"]); return }
            robot.setLight(Brain.flag(args["ligar"]))
            reply(ok)
        case "lembrete":
            guard let when = Reminders.parseDate(t("quando")), when > Date() else {
                reply(["ok": false, "motivo": "data inválida ou no passado"])
                return
            }
            reminders.add(text: t("texto"), date: when, isTimer: false)
            reply(ok)
        case "timer":
            let secs = Brain.number(args["segundos"])
            guard secs > 0 else { reply(["ok": false, "motivo": "duração inválida"]); return }
            reminders.add(text: "O timer de \(Reminders.durationText(secs)) acabou!", date: Date().addingTimeInterval(TimeInterval(secs)), isTimer: true)
            reply(ok)
        case "despertador":
            guard let when = Reminders.parseDate(t("quando")), when > Date() else {
                reply(["ok": false, "motivo": "data inválida ou no passado"])
                return
            }
            reminders.add(text: "Hora de acordar!", date: when, isTimer: false, isAlarm: true)
            reply(ok)
        case "lista":
            applyListChange(name: t("nome"), add: Brain.strings(args["adicionar"]), remove: Brain.strings(args["remover"]),
                            clear: Brain.flag(args["limpar"]))
            reply(["ok": true, "listas": lists.summary])
        case "agenda_criar":
            guard let start = Reminders.parseDate(t("inicio")) else { reply(["ok": false, "motivo": "data inválida"]); return }
            agenda.addEvent(title: t("titulo"), start: start, end: Reminders.parseDate(t("fim"))) { done in
                reply(done ? ok : ["ok": false, "motivo": "sem acesso à agenda (liberar em Ajustes do iPhone > Looi Livre > Calendários)"])
            }
        case "guardar_memoria":
            settings.addMemory(t("fato"))
            reply(ok)
        case "jogo":
            let g = Companion.norm(t("nome"))
            later { [weak self] in
                guard let self = self else { return }
                switch g {
                case "pong": self.startGame(.pong)
                case "quebra_blocos": self.startGame(.breakout)
                case "estrelas": self.startGame(.stars)
                case "pedra_papel_tesoura": self.startRPS()
                case "memoria": self.startSimon()
                case "adivinhe_numero": self.startNumberGame()
                default: break
                }
            }
            reply(ok)
        case "acao_especial":
            let a = Companion.norm(t("acao"))
            later { [weak self] in
                guard let self = self else { return }
                switch a {
                case "tirar_foto": self.takePhoto(announce: false)
                case "dormir": self.goToSleep()
                case "boa_noite":
                    let sc = self.settings.nightShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.goToSleep()
                    if !sc.isEmpty {
                        self.sleepOnReturn = true
                        self.runHome(sc)
                    }
                case "modo_foco": self.startFocus(announce: false)
                case "parar_foco": self.focus = nil
                case "modo_vigia": self.startGuard(announce: false)
                case "parar_vigia": self.stopGuard(announce: false)
                case "modo_crianca": self.settings.kidMode = true
                case "sair_modo_crianca": self.settings.kidMode = false
                case "resumo_bom_dia": self.morningBriefing()
                default: break
                }
            }
            reply(ok)
        case "ver_camera":
            let reading = Brain.flag(args["ler_texto"])
            withCamera { [weak self] ready in
                guard let self = self, self.live === s else { return }
                guard ready else {
                    reply(["ok": false, "motivo": "câmera indisponível"])
                    return
                }
                let once = OnceFlag()
                let deliver: (Data?) -> Void = { data in
                    guard once.take() else { return }
                    if let d = data {
                        s.sendImage(d)
                        reply(["ok": true, "info": "A imagem da câmera foi enviada agora; descreva o que vê."])
                    } else {
                        reply(["ok": false, "motivo": "não consegui tirar a foto"])
                    }
                }
                if reading {
                    self.tracker.snapshotHD(maxSide: 1600, deliver)
                } else {
                    self.tracker.snapshot(maxSide: 768, deliver)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { deliver(nil) }
                self.releaseCameraLater()
            }
        case "encerrar_conversa":
            later {}
            reply(ok)
        case "controlar_aparelho":
            var props: [String: Any] = [:]
            if let o = args["propriedades"] as? [String: Any] {
                props = o
            } else if let data = t("propriedades").data(using: .utf8),
                      let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                props = o
            }
            guard !props.isEmpty else { reply(["ok": false, "motivo": "propriedades inválidas"]); return }
            runDeviceCommands([(id: t("id"), props: props)]) { problems in
                reply(problems.isEmpty ? ok : ["ok": false, "motivo": problems.joined(separator: "; ")])
            }
        case "atalho_casa":
            let n = t("nome")
            later { [weak self] in self?.runHome(n) }
            reply(ok)
        default:
            reply(["ok": false, "motivo": "função desconhecida"])
        }
    }
}

// MARK: - 3.8: treino do nome, vida própria e animações calmas

extension Companion {
    /// Animações de quem está esperando: olhar em volta, curiosidade, cochilo... quase sempre em silêncio.
    private func idleLife() {
        let canMove = settings.allowMovement && settings.idleMoves && !stayMode && !robot.isExploring && robot.isReady
        let h = Calendar.current.component(.hour, from: Date())
        let sleepy = h >= 22 || h < 7 || (settings.petMode && pet.energy < 30)
        if sleepy && Double.random(in: 0...1) < 0.25 {
            face.play(.yawn)
            if canMove { robot.play(.lookUp) }
            return
        }
        switch Int.random(in: 0..<10) {
        case 0...3:
            glance()
        case 4:
            face.show(.curious, for: 2.5)
            glance()
        case 5:
            face.show(.happy, for: 2)
        case 6:
            face.show(.thinking, for: 2.5)
            glance()
        case 7:
            if canMove {
                robot.play([LooiGesture.lookAround, .lookUp, .lookDown, .nod].randomElement() ?? .lookAround)
            } else {
                glance()
            }
        case 8:
            if Double.random(in: 0...1) < 0.3 {
                face.play(.whistle)
                if settings.soundEffects && Double.random(in: 0...1) < 0.3 { sfx.play(.whistle, volume: 0.35) }
            } else {
                glance()
            }
        default:
            if Double.random(in: 0...1) < 0.15 { face.play(.giggle) } else { glance() }
        }
    }

    /// Os olhos passeiam pela sala.
    private func glance() {
        guard !faceVisible else {
            face.show(.happy, for: 1.5)
            return
        }
        let n = Int.random(in: 1...3)
        for i in 0..<n {
            let p = CGPoint(x: CGFloat.random(in: -0.8...0.8), y: CGFloat.random(in: -0.4...0.3))
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.1) { [weak self] in
                guard let self = self, !self.faceVisible, self.mode == .idle else { return }
                self.face.look(p)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 1.1 + 0.8) { [weak self] in
            guard let self = self, !self.faceVisible else { return }
            self.face.look(nil)
        }
    }

    // MARK: Treino do nome com a sua voz

    func beginWakeTraining() {
        endLive()
        listener.stop()
        voice.stop()
        afterSpeech = nil
        conversation = false
        trainingSamples = []
        trainingActive = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.trainingListen() }
    }

    func trainingListen() {
        guard trainingActive, trainingSamples.count < 5 else { return }
        guard permissionsOK else {
            ensurePermissions { [weak self] ok in if ok { self?.trainingListen() } }
            return
        }
        trainingListening = true
        setMode(.listening)
        listener.start(noSpeechTimeout: 5)
    }

    private func trainingSample(_ text: String) {
        trainingListening = false
        setMode(.idle)
        trainingSamples.append(text.isEmpty ? "(não ouvi)" : text)
        if trainingSamples.count < 5 {
            sfx.play(.tick, volume: 0.3, force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.trainingListen() }
        } else {
            sfx.play(.levelUp, volume: 0.5, force: true)
        }
    }

    /// Palavras que o iPhone escreveu quando você falou o nome.
    var trainingWords: [String] {
        let stop: Set<String> = ["oi", "ei", "hey", "hei", "ok", "okay", "e", "a", "o", "ai", "ah", "eh", "de", "que", "nao", "sim",
                                 "um", "uma", "the", "hi", "hello", "ola", "ouvi", "isso", "esse", "essa", "ta", "to", "eu", "voce"]
        var out: [String] = []
        for sample in trainingSamples where sample != "(não ouvi)" {
            for w in WakeWord.normalize(sample).split(separator: " ").map(String.init)
            where w.count >= 2 && !stop.contains(w) && !out.contains(w) {
                out.append(w)
            }
        }
        return out
    }

    func finishWakeTraining(save: Bool) {
        if save {
            var v = settings.wakeVariants
            for w in trainingWords where !v.contains(w) { v.append(w) }
            settings.wakeVariants = Array(v.suffix(16))
        }
        trainingActive = false
        trainingListening = false
        listener.stop()
        setMode(.idle)
    }

    // MARK: Vida própria (ele mesmo decide puxar assunto)

    private var autonomyInterval: TimeInterval {
        switch settings.autonomy {
        case 1: return 40 * 60
        case 3: return 10 * 60
        default: return 20 * 60
        }
    }

    private func autonomyTick(_ now: Date) {
        guard settings.autonomy > 0, appActive, !autonomyBusy, mode == .idle, !quiet, live == nil,
              activeGame == nil, rps == nil, simon == nil, numberGame == nil, !trainingActive, photoCount == nil,
              now.timeIntervalSince(lastActivity) > 4 * 60,
              now.timeIntervalSince(lastAutonomy) > autonomyInterval * Double.random(in: 0.85...1.15) else { return }
        lastAutonomy = now
        let h = Calendar.current.component(.hour, from: now)
        let present = now.timeIntervalSince(lastFaceSeen) < 180
        let daytime = h >= 8 && h < 22
        if !present || !daytime || !hasKey {
            // Sem ninguém por perto: um passeio curtinho pela mesa ou só olhar em volta.
            if daytime && robot.isReady && settings.allowMovement && settings.idleMoves && !stayMode && !robot.isExploring && Bool.random() {
                robot.explore(for: 20)
            } else {
                idleLife()
            }
            return
        }
        autonomousMoment()
    }

    private func autonomousMoment() {
        // 4.0: a vida própria usa só o modelo rápido e tem limite por dia, para não gastar a cota da conversa.
        let cap = settings.autonomy >= 3 ? 20 : (settings.autonomy == 1 ? 6 : 12)
        let cheap = Quota.shared.chain(first: "gemini-3.5-flash-lite").first
        guard settings.provider != .gemini || (cheap != nil && Quota.shared.count("autonomia") < cap) else {
            idleLife()
            return
        }
        Quota.shared.used("autonomia")
        autonomyBusy = true
        let once = OnceFlag()
        let go: (Data?) -> Void = { [weak self] image in
            guard once.take(), let self = self else { return }
            let recent = self.autonomyLines.suffix(5).joined(separator: " | ")
            let prompt = """
            [MOMENTO ESPONTÂNEO: ninguém te chamou agora] Você tem vida própria e decide sozinho se fala algo. \
            Escolha UMA coisa curta (1 ou 2 frases), natural e variada: comentar algo da imagem da câmera (se houver imagem), \
            avisar de um compromisso que está chegando, sugerir beber água ou uma pausa se a pessoa está há muito tempo concentrada, \
            puxar assunto sobre algo que você sabe que ela gosta, contar uma curiosidade rápida, ou comentar a hora do dia. \
            Pode terminar com uma pergunta para conversar. Não repita estes assuntos recentes: \(recent.isEmpty ? "nenhum" : recent). \
            Se não for um bom momento (por exemplo, a pessoa parece estar numa ligação), responda com fala vazia.
            """
            self.brain.ask(provider: self.settings.provider, key: self.settings.currentKey,
                           model: self.settings.provider == .gemini ? "gemini-3.5-flash-lite" : self.settings.currentModel,
                           system: self.systemPrompt(), history: Array(self.history.suffix(6)), user: prompt, image: image,
                           search: false) { [weak self] result in
                guard let self = self else { return }
                self.autonomyBusy = false
                guard case .success(let r) = result, self.mode == .idle, self.live == nil, !self.quiet else { return }
                let speech = r.speech.trimmingCharacters(in: .whitespacesAndNewlines)
                guard speech.count > 3 else {
                    self.idleLife()
                    return
                }
                self.autonomyLines.append(speech)
                if self.autonomyLines.count > 10 { self.autonomyLines.removeFirst() }
                self.history.append(ChatTurn(fromUser: false, text: speech))
                if self.settings.allowMovement && !self.stayMode, let g = LooiGesture.from(action: r.action), !g.movesBase {
                    self.robot.play(g)
                }
                let asks = speech.hasSuffix("?")
                if asks {
                    // Fez uma pergunta: já fica ouvindo a resposta.
                    self.afterSpeech = { [weak self] in
                        guard let self = self else { return }
                        if self.liveAvailable {
                            let s = self.takeLiveSession()
                            s.prepareAudio()
                            self.listener.stop()
                            self.beginLive(s, preroll: nil)
                        } else if self.hasKey {
                            self.conversation = true
                            self.startListening()
                        }
                    }
                }
                self.say(speech, emotion: Emotion.from(portuguese: r.emotion), listenAfter: false)
            }
        }
        if tracker.isRunning {
            tracker.snapshot(maxSide: 640) { go($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { go(nil) }
        } else {
            go(nil)
        }
    }
}


// MARK: - 4.0: estabilidade (menos erro na cara, relatório para corrigir)

extension Companion {
    /// Perguntas que valem o cérebro mais esperto (no modo Automático).
    static func isHard(_ text: String) -> Bool {
        let t = norm(text)
        if t.count > 110 { return true }
        let words = ["explica", "por que", "porque", "como funciona", "calcula", "quanto da", "quanto e ",
                     "resum", "compar", "traduz", "analis", "o que voce acha", "me ajuda a", "me de ideias",
                     "ideias de", "plano", "estrategia", "diferenca entre", "historia d", "conta uma historia",
                     "pesquis", "noticia", "receita", "corrig"]
        return words.contains { t.contains($0) }
    }

    /// Problema no microfone/reconhecimento: anota, e só fala se não tiver falado há pouco.
    func listenerProblem(_ m: String) {
        Diag.log("Ouvir: \(m)")
        let now = Date()
        if now.timeIntervalSince(lastListenerComplaint) > 180 {
            lastListenerComplaint = now
            say(m, emotion: .confused, listenAfter: false)
        } else {
            conversation = false
            caption = ""
            setMode(.idle)
        }
    }

    /// Relatório para copiar e colar na conversa com o Claude (não tem nenhuma chave).
    func diagnosticReport() -> String {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String ?? "?") + " (" + (info?["CFBundleVersion"] as? String ?? "?") + ")"
        var lines: [String] = []
        lines.append("RELATÓRIO LOOI LIVRE \(version) — \(Diag.time(Date()))")
        lines.append("iOS \(UIDevice.current.systemVersion)")
        lines.append("Cérebro: \(settings.provider == .gemini ? (settings.geminiModel.isEmpty ? "auto" : settings.geminiModel) : settings.openAIModel); último: \(Brain.lastModel.isEmpty ? "-" : Brain.lastModel) em \(String(format: "%.1f", Brain.lastSeconds)) s")
        lines.append("Chave do Gemini: \(settings.geminiKey.isEmpty ? "NÃO colocada" : "colocada")")
        lines.append("Uso hoje: \(Quota.shared.todayUsage)")
        lines.append("Pausados: \(Quota.shared.pausedSummary)")
        lines.append("Ao vivo: \(settings.liveMode ? "ligado" : "desligado"), modelo \(settings.liveModel); \(liveFailed ? "em modo normal" : (liveWarmReady ? "conexão pronta" : "sem conexão aberta"))")
        if !liveStatus.isEmpty { lines.append("Status ao vivo: \(liveStatus)") }
        lines.append("Voz: \(voice.lastInfo.isEmpty ? "-" : voice.lastInfo)")
        lines.append("Ouvir: \(listener.status); ditado \(listener.dictationOff ? "DESLIGADO" : "ok")")
        lines.append("Robô: \(robot.isReady ? "conectado" : "desconectado"); vida própria \(settings.autonomy)")
        lines.append("— Últimos eventos —")
        lines.append(contentsOf: Diag.recent.suffix(40))
        return Diag.redact(lines.joined(separator: "\n"))
    }
}
