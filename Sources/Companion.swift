import Foundation
import Combine
import UIKit

/// Garante que só uma de duas respostas concorrentes seja usada (foto da câmera ou tempo esgotado).
final class OnceFlag {
    private var used = false
    func take() -> Bool {
        if used { return false }
        used = true
        return true
    }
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
    private let brain = Brain()

    @Published private(set) var mode: BotMode = .idle
    @Published private(set) var caption = ""
    @Published private(set) var activeGame: GameModel?
    @Published private(set) var stayMode = false
    @Published private(set) var sceneLabels = ""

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
        listener.onError = { [weak self] m in self?.say(m, emotion: .confused, listenAfter: false) }
        voice.onFinish = { [weak self] in self?.finishedSpeaking() }
        tracker.onFace = { [weak self] p in self?.faceUpdate(p) }
        listener.onWake = { [weak self] in self?.wakeHeard() }
        face.levelProvider = { [weak self] in self?.voice.level ?? -1 }
        tracker.onScene = { [weak self] labels in self?.sceneUpdate(labels) }

        applySettings()
        settings.objectWillChange
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.applySettings() }
            }
            .store(in: &bag)

        robot.connect()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.idleTick() }
        face.show(.happy, for: 2)
    }

    func sceneActive(_ active: Bool) {
        guard started else { return }
        if active {
            appActive = true
            robot.connect()
            if trackerOn { tracker.start() }
            lastActivity = Date()
            resumeWake()
        } else {
            appActive = false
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
        robot.headCenter = Int(settings.headCenter)
        robot.handshakeMode = settings.handshakeMode
        voice.voiceId = settings.voiceId
        voice.rate = Float(settings.voiceRate)
        voice.pitch = Float(settings.voicePitch)
        sfx.enabled = settings.soundEffects
        tracker.setClassify(settings.foodReactions)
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
                tracker.stop()
                face.look(nil)
            }
        }
    }

    private func setMode(_ m: BotMode) {
        mode = m
        face.mode = m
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
        Listener.requestPermissions { [weak self] ok in
            self?.permissionsOK = ok
            if !ok {
                self?.listener.status = "Sem permissão de microfone ou reconhecimento de voz. Libere em Ajustes do iPhone > Looi Livre."
            }
            done(ok)
        }
    }

    /// Volta a esperar a frase de ativação quando o robô está parado ou dormindo.
    private func resumeWake() {
        guard settings.wakeWord, permissionsOK, appActive,
              mode == .idle || mode == .sleeping,
              !listener.isListening, !listener.isWaiting, !voice.isSpeaking else { return }
        listener.startWake()
    }

    private func wakeHeard() {
        lastActivity = Date()
        if activeGame != nil { activeGame = nil }
        if mode == .sleeping && robot.isReady { robot.play(.center) }
        conversation = true
        stickyCaption = false
        caption = ""
        face.show(.surprised, for: 0.35)
        setMode(.listening)
    }

    // MARK: Interação

    /// Toque na tela: começa/para de ouvir, interrompe a fala ou acorda.
    func tapFace() {
        lastActivity = Date()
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
            startListening()
        }
    }

    private var hasKey: Bool { !settings.currentKey.isEmpty }

    private func startListening() {
        guard hasKey else {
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
        conversation = false
        caption = ""
        if mode == .listening { setMode(.idle) }
    }

    private func heard(_ text: String) {
        lastActivity = Date()
        lastUserText = text
        caption = text
        if handleLocalCommand(text) { return }
        setMode(.thinking)

        if trackerOn && tracker.isRunning && Companion.looksVisual(text) {
            let once = OnceFlag()
            tracker.snapshot { [weak self] data in
                guard once.take() else { return }
                self?.askBrain(text, image: data)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard once.take() else { return }
                self?.askBrain(text, image: nil)
            }
        } else {
            askBrain(text, image: nil)
        }
    }

    private func askBrain(_ text: String, image: Data?) {
        let search = settings.webSearch && settings.provider == .gemini
        var question = text
        if search && Companion.looksCurrent(text) {
            question += "\n(Use a pesquisa do Google para responder com informação atualizada de hoje.)"
        }
        brain.ask(provider: settings.provider, key: settings.currentKey, model: settings.currentModel,
                  system: systemPrompt(), history: history, user: question, image: image, search: search) { [weak self] result in
            guard let self = self, self.mode == .thinking else { return }
            switch result {
            case .success(let reply):
                self.history.append(ChatTurn(fromUser: true, text: text))
                self.history.append(ChatTurn(fromUser: false, text: reply.speech))
                self.trimHistory()
                if !reply.remember.isEmpty { self.settings.addMemory(reply.remember) }
                self.respond(reply)
            case .failure(let error):
                let spoken = (error as? BrainError)?.spoken ?? "Ops, não consegui pensar agora."
                self.conversation = false
                self.say(spoken, emotion: .confused, listenAfter: false)
                self.caption = error.localizedDescription
                self.stickyCaption = true
            }
        }
    }

    private func trimHistory() {
        if history.count > 16 { history.removeFirst(history.count - 16) }
        while let first = history.first, !first.fromUser { history.removeFirst() }
    }

    private func respond(_ r: BrainReply) {
        let emotion = Emotion.from(portuguese: r.emotion)
        if settings.allowMovement, let g = LooiGesture.from(action: r.action) {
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
        let gameKind: GameKind? = r.game.contains("pong") ? .pong : (r.game.contains("estrela") ? .stars : nil)
        if let kind = gameKind {
            afterSpeech = { [weak self] in self?.startGame(kind) }
        } else if r.game == "quiz" {
            conversation = true
        }
        let light = r.light.folding(options: .diacriticInsensitive, locale: nil)
        if light.hasPrefix("lig") || light.hasPrefix("acend") {
            robot.setLight(true)
        } else if light.hasPrefix("deslig") || light.hasPrefix("apag") {
            robot.setLight(false)
        }
        if Companion.isGoodbye(lastUserText) { conversation = false }
        say(r.speech, emotion: emotion, listenAfter: conversation)
        if r.searched { caption = "(pesquisei no Google) " + r.speech }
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
        if let action = afterSpeech {
            afterSpeech = nil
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
        if s.contains("pong") {
            conversation = false
            afterSpeech = { [weak self] in self?.startGame(.pong) }
            say("Vamos jogar Pong! Mexa a cabeça para os lados.", emotion: .happy, listenAfter: false)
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
        let isLight = s.contains("luz") || s.contains("farol") || s.contains("lanterna")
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
        return ["tchau", "ate logo", "ate mais", "so isso", "por enquanto e so", "pode parar de ouvir"].contains { s.contains($0) }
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
        guard mode == .idle, activeGame == nil else { return }
        if settings.sleepMinutes > 0 && now.timeIntervalSince(lastActivity) > settings.sleepMinutes * 60 {
            goToSleep()
            return
        }
        if now >= nextIdleMove {
            nextIdleMove = now.addingTimeInterval(Double.random(in: 30...80))
            let canMove = settings.allowMovement && settings.idleMoves && !stayMode && !robot.isExploring && robot.isReady
            let roll = Int.random(in: 0..<12)
            if settings.spontaneous && roll < 6 {
                spontaneousAct()
            } else {
                face.show([Emotion.curious, .happy, .thinking, .surprised].randomElement() ?? .happy, for: 2.2)
                if canMove {
                    robot.play([LooiGesture.lookAround, .lookUp, .wiggle, .nod, .lookDown].randomElement() ?? .lookAround)
                }
            }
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
        guard settings.foodReactions, mode == .idle, activeGame == nil, !face.isActing,
              now.timeIntervalSince(lastFaceSeen) < 3 else { return }
        drinkHits = drinkHits.filter { now.timeIntervalSince($0) < 6 }
        foodHits = foodHits.filter { now.timeIntervalSince($0) < 6 }
        if let d = labels.first(where: { Companion.isDrink($0.0) && $0.1 >= 0.35 }) {
            drinkHits.append(now)
            if drinkHits.count >= 2 && now.timeIntervalSince(lastToast) > 240 {
                drinkHits = []
                doToast(d.0)
            }
        } else if let f = labels.first(where: { Companion.isFood($0.0) && $0.1 >= 0.35 }) {
            foodHits.append(now)
            if foodHits.count >= 2 && now.timeIntervalSince(lastMeal) > 240 {
                foodHits = []
                doEat(f.0)
            }
        }
    }

    // MARK: Toques na tela

    /// Toques no rosto: 1 toque = conversar; 2-3 = cócegas; 4 seguidos perto dos olhos = fica bravo.
    func tap(at point: CGPoint, in size: CGSize) {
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
            return
        }
        let returning = now.timeIntervalSince(lastFaceSeen) > 90
        lastFaceSeen = now
        faceVisible = true
        face.look(p)
        if let g = activeGame {
            g.setFace(settings.mirrorGaze ? -p.x : p.x)
            return
        }

        if returning {
            if mode == .sleeping { wake() }
            if mode == .idle && settings.speakReactions && now.timeIntervalSince(lastGreeting) > 600 {
                lastGreeting = now
                let name = settings.userName.trimmingCharacters(in: .whitespaces)
                let line = name.isEmpty ? "Oi! Que bom te ver." : "Oi, \(name)! Que bom te ver."
                face.show(.happy, for: 2)
                if robot.isReady && settings.allowMovement { robot.play(.nod) }
                say(line, emotion: .happy, listenAfter: false)
            }
        }

        if settings.followFace && settings.allowMovement && !stayMode && !robot.isExploring && robot.isReady && mode != .sleeping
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
            face.show(.happy, for: 2)
            robot.play(.center)
            react(["Conectado! Pronto pra ação.", "Oba, achei meu corpo!", "Oi! Já estou no meu robô."])
        case .disconnected:
            face.show(.confused, for: 2)
        case .touchLeft, .touchRight:
            lastActivity = Date()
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
        }
    }

    private func react(_ lines: [String]) {
        let now = Date()
        guard settings.speakReactions, mode == .idle, now.timeIntervalSince(lastReaction) > 4,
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
        case .over(let won, let score, let robotScore):
            let text: String
            if activeGame?.kind == .pong {
                text = won ? "Você ganhou de \(score) a \(robotScore)! Parabéns!" : "Ganhei de \(robotScore) a \(score)! Quer revanche?"
            } else {
                text = "Fim de jogo! Você pegou \(score) estrelas!"
            }
            if robot.isReady && settings.allowMovement && !stayMode { robot.play(won ? .dance : .wiggle) }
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
        guard mode == .idle || mode == .listening || mode == .sleeping else { return }
        guard let r = reminders.popDue() else { return }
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
            ? "(nenhum cadastrado; se pedirem, explique que é preciso cadastrar os atalhos em Ajustes > Casa inteligente)"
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
        p += """

        REGRAS:
        - Fale sempre em português do Brasil, de forma natural e curta (1 a 3 frases), como numa conversa falada. Sem emojis, sem markdown, sem listas.
        - Responda SOMENTE com um JSON válido, neste formato: {"fala": "...", "emocao": "...", "acao": "...", "luz": "...", "memoria": "", "timer_segundos": 0, "lembrete_texto": "", "lembrete_quando": "", "casa": "", "jogo": ""}
        - emocao: neutro, feliz, rindo, triste, bravo, surpreso, assustado, sonolento, pensativo, apaixonado, curioso, confuso ou irritado.
        - acao: nenhuma, explorar (andar sozinho pela mesa por uns 45 segundos), sim, nao, olhar_em_volta, dancar, rebolar, girar, frente, tras, olhar_cima, olhar_baixo ou animado. Use movimentos com moderação.
        - luz: ligar, desligar ou manter (o farol/lanterna da frente do corpo).
        - Se o corpo estiver desconectado, você não consegue se mexer nem acender o farol: diga isso e peça para a pessoa abrir o controle e tocar em Conectar.
        - memoria: um fato curto e importante sobre a pessoa para guardar na memória (ex.: aniversário, gosto, plano), ou "" se não houver nada novo.
        - timer_segundos: se a pessoa pedir um timer ou cronômetro, a duração em segundos; senão 0.
        - lembrete_texto e lembrete_quando: se a pessoa pedir para ser lembrada de algo, o texto curto do lembrete e a data e hora no formato AAAA-MM-DDTHH:MM:SS (horário local); senão "". Se ela não disser o horário, pergunte.
        - casa: para controlar a casa inteligente, o nome EXATO de um destes atalhos: \(homeList). Senão "".
        - jogo: "pong", "estrelas" ou "quiz" se a pessoa pedir para jogar; senão "".
        - Se vier uma imagem, ela é o que a sua câmera frontal está vendo agora.
        - \(searchLine)
        - Lembretes e timers ativos: \(reminders.summary).
        - \(stayMode ? "Você está no modo FICAR: não ande nem gire, só mexa a cabeça." : "Você pode andar e girar quando fizer sentido.")
        - Você é um assistente de verdade: ajuda com lembretes, timers, dúvidas, ideias, jogos e a casa inteligente.
        """
        if !settings.allowMovement { p += "\n- O movimento está desligado: use sempre acao \"nenhuma\"." }
        return p
    }

    // MARK: Testes (tela de Ajustes)

    func testAI(_ done: @escaping (String) -> Void) {
        brain.ask(provider: settings.provider, key: settings.currentKey, model: settings.currentModel,
                  system: systemPrompt(), history: [], user: "Diga oi em uma frase curta.", image: nil) { result in
            switch result {
            case .success(let r): done("Funcionou! Resposta: \(r.speech)")
            case .failure(let e): done("Não funcionou. \(e.localizedDescription)")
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
