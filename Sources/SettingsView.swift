import SwiftUI
import AVFoundation

struct SettingsView: View {
    @ObservedObject var bot: Companion
    @EnvironmentObject var s: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var testResult = ""
    @State private var testing = false

    private let voices = Voice.portugueseVoices()

    var body: some View {
        NavigationStack {
            Form {
                aiSection
                wakeSection
                robotSection
                Section("Personalidade") {
                    TextEditor(text: $s.personality)
                        .frame(minHeight: 110)
                    Button("Voltar ao padrão") { s.personality = AppSettings.defaultPersonality }
                        .font(.caption)
                }
                voiceSection
                cameraSection
                movementSection
                memorySection
                helpSection
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }

    private var aiSection: some View {
        Section {
            Picker("Provedor", selection: $s.provider) {
                ForEach(AIProvider.allCases) { p in
                    Text(p.label).tag(p)
                }
            }
            if s.provider == .gemini {
                SecureField("Cole aqui a chave do Gemini", text: $s.geminiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Text("Modelo")
                    TextField("gemini-3.5-flash-lite", text: $s.geminiModel)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Link("Pegar chave grátis no Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
            } else {
                SecureField("Cole aqui a chave da OpenAI (sk-...)", text: $s.openAIKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    Text("Modelo")
                    TextField("gpt-6-luna", text: $s.openAIModel)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Link("Criar chave na OpenAI", destination: URL(string: "https://platform.openai.com/api-keys")!)
            }
            Button(testing ? "Testando…" : "Testar a IA") {
                testing = true
                testResult = ""
                bot.testAI { result in
                    testResult = result
                    testing = false
                }
            }
            .disabled(testing || s.currentKey.isEmpty)
            if !testResult.isEmpty {
                Text(testResult).font(.footnote)
            }
        } header: {
            Text("Inteligência artificial")
        } footer: {
            Text("A chave fica guardada só neste iPhone. O Gemini tem uma faixa gratuita com limites; a OpenAI cobra por uso (defina um limite de gasto no site dela).")
        }
    }

    private var wakeName: String {
        let n = s.robotName.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "Looi" : n
    }

    private var wakeSection: some View {
        Section {
            Toggle("Ativar quando eu disser \"Hey \(wakeName)\"", isOn: $s.wakeWord)
            if s.wakeWord {
                WakeDiagnostics(listener: bot.listener)
                Text(bot.listener.worksOffline
                     ? "Seu iPhone reconhece português sem internet: o que ele ouve fica no aparelho até você dizer \"Hey \(wakeName)\"."
                     : "Seu iPhone usa o reconhecimento de voz da Apple pela internet enquanto espera a frase.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        } header: {
            Text("Ativação por voz")
        } footer: {
            Text("Também aceita \"Ok \(wakeName)\" e \"Ei \(wakeName)\". Você pode falar tudo junto: \"Hey \(wakeName), que horas são?\". Para testar, fale a frase com esta tela aberta e veja em \"Ouvindo agora\" como o iPhone escreveu. Enquanto ele espera, a bolinha laranja do microfone fica acesa no topo do iPhone; isso é normal.")
        }
    }

    private var robotSection: some View {
        Section("Robô") {
            HStack {
                Text("Nome do robô")
                TextField("Looi", text: $s.robotName).multilineTextAlignment(.trailing)
            }
            HStack {
                Text("Seu nome")
                TextField("Opcional", text: $s.userName).multilineTextAlignment(.trailing)
            }
            Picker("Cor dos olhos", selection: $s.eyeColor) {
                ForEach(EyeColor.allCases) { c in
                    Text(c.label).tag(c)
                }
            }
            Toggle("Falar quando eu tocar nele", isOn: $s.speakReactions)
            Stepper(s.sleepMinutes == 0 ? "Nunca dormir" : "Dormir após \(Int(s.sleepMinutes)) min parado",
                    value: $s.sleepMinutes, in: 0...60, step: 1)
        }
    }

    private var voiceSection: some View {
        Section {
            Picker("Voz", selection: $s.voiceId) {
                Text("Automática").tag("")
                ForEach(voices, id: \.identifier) { v in
                    Text("\(v.name) \(qualityLabel(v))").tag(v.identifier)
                }
            }
            VStack(alignment: .leading) {
                Text("Velocidade")
                Slider(value: $s.voiceRate, in: 0.35...0.62)
            }
            VStack(alignment: .leading) {
                Text("Tom (mais agudo = mais robozinho)")
                Slider(value: $s.voicePitch, in: 0.8...1.7)
            }
            Button("Testar voz") { bot.testVoice() }
        } header: {
            Text("Voz")
        } footer: {
            Text("Para uma voz mais natural: Ajustes do iPhone > Acessibilidade > Conteúdo Falado > Vozes > Português (Brasil) e baixe uma voz \"Aprimorada\" ou \"Premium\". Depois escolha aqui.")
        }
    }

    private func qualityLabel(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return "(premium)"
        case .enhanced: return "(aprimorada)"
        default: return v.language == "pt-BR" ? "" : "(\(v.language))"
        }
    }

    private var cameraSection: some View {
        Section {
            Toggle("Olhos seguem meu rosto", isOn: $s.faceTracking)
            Toggle("Inverter direção do olhar", isOn: $s.mirrorGaze)
            Toggle("Virar o corpo para me seguir", isOn: $s.followFace)
        } header: {
            Text("Câmera")
        } footer: {
            Text("Se os olhos olharem para o lado errado, ligue \"Inverter\". Com a câmera ligada, você pode perguntar \"o que você está vendo?\".")
        }
    }

    private var movementSection: some View {
        Section {
            Toggle("A IA pode mexer o robô", isOn: $s.allowMovement)
            Toggle("Movimentos sozinho quando parado", isOn: $s.idleMoves)
            VStack(alignment: .leading) {
                Text("Velocidade máxima: \(Int(s.maxSpeed))")
                Slider(value: $s.maxSpeed, in: 20...100, step: 5)
            }
            Picker("Tipo de conexão", selection: $s.handshakeMode) {
                Text("Automático").tag(0)
                Text("Clássico").tag(1)
                Text("Com horário").tag(2)
            }
        } header: {
            Text("Movimento")
        } footer: {
            Text("Se o robô desconectar sozinho logo depois de conectar, troque o \"Tipo de conexão\" e toque em Conectar de novo na tela de controle.")
        }
    }

    private var memorySection: some View {
        Section {
            if s.memories.isEmpty {
                Text("Nada ainda. Ele guarda coisas importantes que você contar.")
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(s.memories.enumerated()), id: \.offset) { item in
                    Text(item.element)
                }
                .onDelete { offsets in
                    var list = s.memories
                    list.remove(atOffsets: offsets)
                    s.memories = list
                }
            }
        } header: {
            Text("Memórias")
        } footer: {
            Text("Arraste para a esquerda para apagar.")
        }
    }

    private var helpSection: some View {
        Section("Como usar") {
            Text("Diga \"Hey \(wakeName)\" ou toque no rosto para conversar. Ele continua ouvindo depois de responder; fique em silêncio ou diga \"tchau\" para encerrar.")
            Text("Diga \"explorar a mesa\", \"para\", \"acende o farol\", \"apaga o farol\" ou \"vai dormir\".")
            Text("Toque nos lados do corpo para fazer carinho. Toque na tela para acordá-lo.")
        }
        .font(.footnote)
    }
}

/// Mostra ao vivo o que o iPhone está entendendo enquanto espera o "Ok Looi".
struct WakeDiagnostics: View {
    @ObservedObject var listener: Listener

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(listener.isWaiting ? Color.green : (listener.isListening ? Color.blue : Color.orange))
                    .frame(width: 8, height: 8)
                Text(listener.status).font(.footnote)
            }
            Text("Ouvindo agora: \(listener.heard.isEmpty ? "…" : listener.heard)")
                .font(.footnote)
                .foregroundColor(.secondary)
                .lineLimit(3)
        }
        .padding(.vertical, 2)
    }
}
