import Foundation
import Combine
import Security

// MARK: - Cores

struct RGB: Equatable {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    func mix(_ o: RGB, _ t: Double) -> RGB {
        let k = max(0, min(1, t))
        return RGB(r + (o.r - r) * k, g + (o.g - g) * k, b + (o.b - b) * k)
    }
}

enum EyeColor: String, CaseIterable, Identifiable {
    case ciano, azul, verde, rosa, laranja, roxo, branco

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ciano: return "Ciano"
        case .azul: return "Azul"
        case .verde: return "Verde"
        case .rosa: return "Rosa"
        case .laranja: return "Laranja"
        case .roxo: return "Roxo"
        case .branco: return "Branco"
        }
    }

    var rgb: RGB {
        switch self {
        case .ciano: return RGB(0.20, 0.90, 1.00)
        case .azul: return RGB(0.25, 0.55, 1.00)
        case .verde: return RGB(0.30, 1.00, 0.55)
        case .rosa: return RGB(1.00, 0.40, 0.75)
        case .laranja: return RGB(1.00, 0.62, 0.20)
        case .roxo: return RGB(0.70, 0.45, 1.00)
        case .branco: return RGB(0.95, 0.97, 1.00)
        }
    }
}

enum AIProvider: String, CaseIterable, Identifiable {
    case gemini, openai

    var id: String { rawValue }

    var label: String {
        switch self {
        case .gemini: return "Google Gemini (tem opção grátis)"
        case .openai: return "OpenAI (API do ChatGPT)"
        }
    }
}

// MARK: - Chaveiro (guarda as chaves de IA com segurança)

enum Keychain {
    private static let service = "LooiLivre"

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(trimmed.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
            return String(decoding: data, as: UTF8.self)
        }
        return ""
    }
}

// MARK: - Ajustes

final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    static let defaultPersonality = "Você é um robozinho de mesa curioso, carinhoso e bem-humorado. Fala como um pet inteligente e divertido, mas também ajuda de verdade com dúvidas, ideias, lembretes e conversas."

    @Published var robotName: String { didSet { d.set(robotName, forKey: "robotName") } }
    @Published var userName: String { didSet { d.set(userName, forKey: "userName") } }
    @Published var personality: String { didSet { d.set(personality, forKey: "personality") } }

    @Published var provider: AIProvider { didSet { d.set(provider.rawValue, forKey: "provider") } }
    @Published var geminiModel: String { didSet { d.set(geminiModel, forKey: "geminiModel") } }
    @Published var openAIModel: String { didSet { d.set(openAIModel, forKey: "openAIModel") } }
    @Published var geminiKey: String { didSet { Keychain.set(geminiKey, for: "gemini") } }
    @Published var openAIKey: String { didSet { Keychain.set(openAIKey, for: "openai") } }

    @Published var voiceId: String { didSet { d.set(voiceId, forKey: "voiceId") } }
    @Published var voiceRate: Double { didSet { d.set(voiceRate, forKey: "voiceRate") } }
    @Published var voicePitch: Double { didSet { d.set(voicePitch, forKey: "voicePitch") } }

    @Published var eyeColor: EyeColor { didSet { d.set(eyeColor.rawValue, forKey: "eyeColor") } }
    @Published var speakReactions: Bool { didSet { d.set(speakReactions, forKey: "speakReactions") } }
    @Published var wakeWord: Bool { didSet { d.set(wakeWord, forKey: "wakeWord") } }
    @Published var sleepMinutes: Double { didSet { d.set(sleepMinutes, forKey: "sleepMinutes") } }

    @Published var faceTracking: Bool { didSet { d.set(faceTracking, forKey: "faceTracking") } }
    @Published var mirrorGaze: Bool { didSet { d.set(mirrorGaze, forKey: "mirrorGaze") } }
    @Published var followFace: Bool { didSet { d.set(followFace, forKey: "followFace") } }

    @Published var allowMovement: Bool { didSet { d.set(allowMovement, forKey: "allowMovement") } }
    @Published var idleMoves: Bool { didSet { d.set(idleMoves, forKey: "idleMoves") } }
    @Published var maxSpeed: Double { didSet { d.set(maxSpeed, forKey: "maxSpeed") } }
    @Published var headCenter: Double { didSet { d.set(headCenter, forKey: "headCenter") } }
    @Published var handshakeMode: Int { didSet { d.set(handshakeMode, forKey: "handshakeMode") } }

    @Published var memories: [String] { didSet { d.set(memories, forKey: "memories") } }

    @Published var geminiVoiceOn: Bool { didSet { d.set(geminiVoiceOn, forKey: "geminiVoiceOn") } }
    @Published var geminiVoice: String { didSet { d.set(geminiVoice, forKey: "geminiVoice") } }
    @Published var ttsModel: String { didSet { d.set(ttsModel, forKey: "ttsModel") } }
    @Published var webSearch: Bool { didSet { d.set(webSearch, forKey: "webSearch") } }
    @Published var homeShortcuts: [String] { didSet { d.set(homeShortcuts, forKey: "homeShortcuts") } }
    @Published var foodReactions: Bool { didSet { d.set(foodReactions, forKey: "foodReactions") } }
    @Published var soundEffects: Bool { didSet { d.set(soundEffects, forKey: "soundEffects") } }
    @Published var spontaneous: Bool { didSet { d.set(spontaneous, forKey: "spontaneous") } }

    // 3.0
    @Published var city: String { didSet { d.set(city, forKey: "city") } }
    @Published var handGestures: Bool { didSet { d.set(handGestures, forKey: "handGestures") } }
    @Published var smileMirror: Bool { didSet { d.set(smileMirror, forKey: "smileMirror") } }
    @Published var soundReactions: Bool { didSet { d.set(soundReactions, forKey: "soundReactions") } }
    @Published var autoMorning: Bool { didSet { d.set(autoMorning, forKey: "autoMorning") } }
    @Published var morningShortcut: String { didSet { d.set(morningShortcut, forKey: "morningShortcut") } }
    @Published var nightShortcut: String { didSet { d.set(nightShortcut, forKey: "nightShortcut") } }
    @Published var kidMode: Bool { didSet { d.set(kidMode, forKey: "kidMode") } }
    @Published var themeChoice: String { didSet { d.set(themeChoice, forKey: "themeChoice") } }
    @Published var birthday: String { didSet { d.set(birthday, forKey: "birthday") } }
    @Published var useCalendar: Bool { didSet { d.set(useCalendar, forKey: "useCalendar") } }
    @Published var syncLists: Bool { didSet { d.set(syncLists, forKey: "syncLists") } }
    @Published var telegramToken: String { didSet { Keychain.set(telegramToken, for: "telegram") } }
    @Published var telegramChat: String { didSet { d.set(telegramChat, forKey: "telegramChat") } }
    @Published var focusMinutes: Double { didSet { d.set(focusMinutes, forKey: "focusMinutes") } }
    @Published var breakMinutes: Double { didSet { d.set(breakMinutes, forKey: "breakMinutes") } }
    @Published var petMode: Bool { didSet { d.set(petMode, forKey: "petMode") } }
    /// Chave pessoal do Smart Life / Tuya (começa com sk-).
    @Published var tuyaKey: String { didSet { Keychain.set(tuyaKey, for: "tuya") } }
    /// Conversa ao vivo (Gemini Live): ouve direto e responde falando, bem mais rápido.
    @Published var liveMode: Bool { didSet { d.set(liveMode, forKey: "liveMode") } }
    @Published var liveModel: String { didSet { d.set(liveModel, forKey: "liveModel") } }
    /// Calibração do mapa: cm por segundo andando com velocidade 30.
    @Published var cmPerSec: Double { didSet { d.set(cmPerSec, forKey: "cmPerSec") } }
    /// Jeitos que o reconhecimento escreve o nome na voz da pessoa (treino).
    @Published var wakeVariants: [String] { didSet { d.set(wakeVariants, forKey: "wakeVariants") } }
    /// Vida própria: 0 desligada, 1 pouca, 2 normal, 3 bastante.
    @Published var autonomy: Int { didSet { d.set(autonomy, forKey: "autonomy") } }

    init() {
        let d = UserDefaults.standard
        robotName = d.string(forKey: "robotName") ?? "Looi"
        userName = d.string(forKey: "userName") ?? ""
        personality = d.string(forKey: "personality") ?? AppSettings.defaultPersonality

        provider = AIProvider(rawValue: d.string(forKey: "provider") ?? "") ?? .gemini
        // 3.8: modelo padrão mais esperto (troca o padrão antigo uma vez).
        let savedModel = d.string(forKey: "geminiModel") ?? ""
        var model = savedModel
        if savedModel.isEmpty || (savedModel == "gemini-3.5-flash-lite" && !d.bool(forKey: "v38.model")) {
            model = "auto"
        }
        d.set(true, forKey: "v38.model")
        // 4.0: o 3.8 Flash grátis só aguenta 20 pedidos por dia; o "Automático" usa ele nas perguntas
        // difíceis e o Flash-Lite (500 por dia, mais rápido) no resto.
        if !d.bool(forKey: "v40.model") {
            if model == "gemini-3.8-flash" || model == "gemini-3.5-flash-lite" {
                model = "auto"
            }
            d.set(true, forKey: "v40.model")
        }
        d.set(model, forKey: "geminiModel")
        geminiModel = model
        openAIModel = d.string(forKey: "openAIModel") ?? "gpt-6-luna"
        geminiKey = Keychain.get("gemini")
        openAIKey = Keychain.get("openai")

        voiceId = d.string(forKey: "voiceId") ?? ""
        voiceRate = d.object(forKey: "voiceRate") as? Double ?? 0.5
        voicePitch = d.object(forKey: "voicePitch") as? Double ?? 1.1

        eyeColor = EyeColor(rawValue: d.string(forKey: "eyeColor") ?? "") ?? .ciano
        speakReactions = d.object(forKey: "speakReactions") as? Bool ?? true
        wakeWord = d.object(forKey: "wakeWord") as? Bool ?? true
        sleepMinutes = d.object(forKey: "sleepMinutes") as? Double ?? 5

        faceTracking = d.object(forKey: "faceTracking") as? Bool ?? true
        mirrorGaze = d.object(forKey: "mirrorGaze") as? Bool ?? false
        followFace = d.object(forKey: "followFace") as? Bool ?? false

        allowMovement = d.object(forKey: "allowMovement") as? Bool ?? true
        idleMoves = d.object(forKey: "idleMoves") as? Bool ?? true
        maxSpeed = d.object(forKey: "maxSpeed") as? Double ?? 50
        headCenter = d.object(forKey: "headCenter") as? Double ?? 135
        handshakeMode = d.object(forKey: "handshakeMode") as? Int ?? 0

        memories = d.stringArray(forKey: "memories") ?? []

        geminiVoiceOn = d.object(forKey: "geminiVoiceOn") as? Bool ?? true
        geminiVoice = d.string(forKey: "geminiVoice") ?? "Puck"
        // Modelos antigos de voz foram desligados pelo Google: troca pelo novo.
        let savedTTS = d.string(forKey: "ttsModel") ?? ""
        ttsModel = (savedTTS.isEmpty || !Voice.isModern(savedTTS)) ? Voice.defaultTTSModel : savedTTS
        webSearch = d.object(forKey: "webSearch") as? Bool ?? true
        homeShortcuts = d.stringArray(forKey: "homeShortcuts") ?? []
        // 3.8: reações de comer/beber desligadas por padrão (davam brinde toda hora).
        if !d.bool(forKey: "v38.food") {
            d.set(false, forKey: "foodReactions")
            d.set(true, forKey: "v38.food")
        }
        foodReactions = d.object(forKey: "foodReactions") as? Bool ?? false
        soundEffects = d.object(forKey: "soundEffects") as? Bool ?? true
        spontaneous = d.object(forKey: "spontaneous") as? Bool ?? true

        city = d.string(forKey: "city") ?? "Betim, MG"
        handGestures = d.object(forKey: "handGestures") as? Bool ?? true
        smileMirror = d.object(forKey: "smileMirror") as? Bool ?? true
        soundReactions = d.object(forKey: "soundReactions") as? Bool ?? true
        autoMorning = d.object(forKey: "autoMorning") as? Bool ?? true
        morningShortcut = d.string(forKey: "morningShortcut") ?? ""
        nightShortcut = d.string(forKey: "nightShortcut") ?? ""
        kidMode = d.object(forKey: "kidMode") as? Bool ?? false
        themeChoice = d.string(forKey: "themeChoice") ?? "auto"
        birthday = d.string(forKey: "birthday") ?? ""
        useCalendar = d.object(forKey: "useCalendar") as? Bool ?? true
        syncLists = d.object(forKey: "syncLists") as? Bool ?? true
        telegramToken = Keychain.get("telegram")
        telegramChat = d.string(forKey: "telegramChat") ?? ""
        focusMinutes = d.object(forKey: "focusMinutes") as? Double ?? 25
        breakMinutes = d.object(forKey: "breakMinutes") as? Double ?? 5
        petMode = d.object(forKey: "petMode") as? Bool ?? true
        tuyaKey = Keychain.get("tuya")
        liveMode = d.object(forKey: "liveMode") as? Bool ?? true
        liveModel = d.string(forKey: "liveModel") ?? "gemini-3.8-live"
        cmPerSec = d.object(forKey: "cmPerSec") as? Double ?? 8
        wakeVariants = d.stringArray(forKey: "wakeVariants") ?? []
        autonomy = d.object(forKey: "autonomy") as? Int ?? 2
    }

    var telegramReady: Bool {
        !telegramToken.trimmingCharacters(in: .whitespaces).isEmpty && !telegramChat.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var currentKey: String {
        (provider == .gemini ? geminiKey : openAIKey).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var currentModel: String {
        let m = (provider == .gemini ? geminiModel : openAIModel).trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == .gemini && (m.isEmpty || m == "auto") { return "gemini-3.5-flash-lite" }
        if !m.isEmpty { return m }
        return provider == .gemini ? "gemini-3.5-flash-lite" : "gpt-6-luna"
    }

    /// 4.0: no "Automático", pergunta difícil (ou com câmera) vai para o 3.8 Flash enquanto a cota do dia deixa.
    func brainModel(hard: Bool) -> String {
        guard provider == .gemini else { return currentModel }
        let m = geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard m.isEmpty || m == "auto" else { return m }
        if hard && Quota.shared.count(Quota.smart) < Quota.smartBudget && !Quota.shared.isBlocked(Quota.smart) {
            return Quota.smart
        }
        return "gemini-3.5-flash-lite"
    }

    func addMemory(_ fact: String) {
        let f = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard f.count > 3 else { return }
        if memories.contains(where: { $0.caseInsensitiveCompare(f) == .orderedSame }) { return }
        var list = memories
        list.append(f)
        if list.count > 40 { list.removeFirst(list.count - 40) }
        memories = list
    }
}
