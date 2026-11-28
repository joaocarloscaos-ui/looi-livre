import SwiftUI
import UIKit
import AVFoundation

struct SettingsView: View {
    @ObservedObject var bot: Companion
    @EnvironmentObject var s: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var testResult = ""
    @State private var testing = false
    @State private var newShortcut = ""
    @State private var searchResult = ""
    @State private var searchTesting = false
    @State private var agendaStatus = ""
    @State private var telegramStatus = ""
    @State private var telegramBusy = false
    @State private var smartStatus = ""
    @State private var showTraining = false
    @State private var copied = false
    @State private var diagTick = 0

    private let voices = Voice.portugueseVoices()

    var body: some View {
        NavigationStack {
            Form {
                aiSection
                liveSection
                diagSection
                wakeSection
                robotSection
                Section("Personalidade") {
                    TextEditor(text: $s.personality)
                        .frame(minHeight: 110)
                    Button("Voltar ao padrão") { s.personality = AppSettings.defaultPersonality }
                        .font(.caption)
                }
                voiceSection
                assistantSection
                ListsSection(lists: bot.lists, bot: bot)
                smartLifeSection
                homeSection
                RemindersSection(reminders: bot.reminders)
                funSection
                guardSection
                cameraSection
                movementSection
                memorySection
                helpSection
            }
            .navigationTitle("Ajustes")
            .sheet(isPresented: $showTraining) {
                WakeTrainingView(bot: bot, listener: bot.listener)
                    .environmentObject(s)
            }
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
                Picker("Cérebro", selection: $s.geminiModel) {
                    Text("Automático (recomendado)").tag("auto")
                    Text("Sempre rápido (3.5 Flash-Lite)").tag("gemini-3.5-flash-lite")
                    Text("Sempre esperto (3.8 Flash, 20 por dia grátis)").tag("gemini-3.8-flash")
                    Text("Máximo (Gemini 4 Argon, precisa de faturamento)").tag("gemini-4-argon")
                    if !["auto", "gemini-3.5-flash-lite", "gemini-3.8-flash", "gemini-4-argon"].contains(s.geminiModel) {
                        Text(s.geminiModel).tag(s.geminiModel)
                    }
                }
                Text("Na chave grátis do Google, o 3.8 Flash só aceita 20 pedidos por dia; o Flash-Lite aceita 500 e é mais rápido. No Automático, as perguntas difíceis e as com câmera vão para o 3.8 Flash enquanto der, e o resto vai no Flash-Lite. Se um modelo acabar a cota, ele passa sozinho para outro.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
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
            Toggle("Pesquisar no Google (clima, notícias, resultados)", isOn: $s.webSearch)
            if s.webSearch && s.provider == .gemini {
                Button(searchTesting ? "Testando a pesquisa…" : "Testar a pesquisa no Google") {
                    searchTesting = true
                    searchResult = ""
                    bot.testSearch { result in
                        searchResult = result
                        searchTesting = false
                    }
                }
                .disabled(searchTesting || s.geminiKey.isEmpty)
                if !searchResult.isEmpty {
                    Text(searchResult).font(.footnote)
                }
            }
        } header: {
            Text("Inteligência artificial")
        } footer: {
            Text("A chave fica guardada só neste iPhone. O Gemini tem uma faixa gratuita com limites; a OpenAI cobra por uso (defina um limite de gasto no site dela).")
        }
    }

    private var diagSection: some View {
        Section {
            Text("Hoje: " + Quota.shared.todayUsage)
                .font(.footnote)
            if Quota.shared.pausedSummary != "nenhum" {
                Text("Pausados: " + Quota.shared.pausedSummary)
                    .font(.footnote)
                    .foregroundColor(.orange)
            }
            if !Diag.recent.isEmpty {
                Text(Diag.recent.suffix(6).joined(separator: "\n"))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .id(diagTick)
            }
            Button(copied ? "✅ Copiado! Cole na conversa com o Claude" : "📋 Copiar relatório de problemas") {
                UIPasteboard.general.string = bot.diagnosticReport()
                copied = true
            }
            Button("Liberar os modelos pausados e tentar de novo") {
                Quota.shared.unblockAll()
                bot.retryLive()
                diagTick += 1
            }
            .font(.footnote)
            Button("Limpar o relatório") {
                Diag.clear()
                copied = false
                diagTick += 1
            }
            .font(.footnote)
        } header: {
            Text("Relatório de problemas")
        } footer: {
            Text("Quando algo der errado, toque em \"Copiar relatório\" e cole na conversa com o Claude. O relatório não leva nenhuma chave nem senha.")
        }
    }

    private var liveSection: some View {
        Section {
            Toggle("Conversa ao vivo (ouve direto e responde na hora)", isOn: $s.liveMode)
            if s.liveMode {
                Picker("Cérebro ao vivo", selection: $s.liveModel) {
                    Text("Rápido (3.8 Live)").tag("gemini-3.8-live")
                    Text("Pensa mais (3.8 Live Extended Thinking)").tag("gemini-3.8-live-extended-thinking")
                    if !["gemini-3.8-live", "gemini-3.8-live-extended-thinking"].contains(s.liveModel) {
                        Text(s.liveModel).tag(s.liveModel)
                    }
                }
                if !bot.liveStatus.isEmpty {
                    Text(bot.liveStatus).font(.footnote)
                        .foregroundColor(bot.liveStatus.hasPrefix("Conversa ao vivo funcionando") ? .green : .orange)
                }
                Button("Tentar a conversa ao vivo de novo") { bot.retryLive() }
            }
        } header: {
            Text("Conversa ao vivo (Gemini Live)")
        } footer: {
            Text("Com isso ligado, depois do \"Hey Looi\" (ou de um toque na tela) a IA ouve a sua voz direto e responde falando em tempo real, como o app oficial. Você pode interromper falando por cima. Toque na tela para cortar a fala; toque de novo para encerrar. Usa a chave do Gemini. Se não conectar, ele volta sozinho para o modo normal.")
        }
    }

    private var wakeName: String {
        let n = s.robotName.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "Looi" : n
    }

    private var wakeSection: some View {
        Section {
            Toggle("Ativar quando eu disser \"\(wakeName)\"", isOn: $s.wakeWord)
            if s.wakeWord {
                Button("🎙️ Treinar o nome com a minha voz") { showTraining = true }
                if !s.wakeVariants.isEmpty {
                    HStack {
                        Text("Aprendido: " + s.wakeVariants.joined(separator: ", "))
                            .font(.footnote)
                        Spacer()
                        Button("Apagar") { s.wakeVariants = [] }
                            .font(.footnote)
                    }
                }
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
            Text("Chame só \"\(wakeName)\", sem \"Ok\" nem \"Ei\" na frente, para não acordar o Google Home. Treine o nome com a sua voz: o app aprende como o iPhone escreve o seu jeito de falar. Dica: se quiser, troque o nome do robô (em Robô) por uma palavra comum em português, como \"Robô\" ou \"Jarvis\", que o iPhone entende de primeira. Se aparecer \"Siri and Dictation are disabled\", ative o Ditado: Ajustes do iPhone > Geral > Teclado > Ativar Ditado (a Siri pode continuar desligada). Você pode falar tudo junto: \"Hey \(wakeName), que horas são?\". Para testar, fale a frase com esta tela aberta e veja em \"Ouvindo agora\" como o iPhone escreveu. Enquanto ele espera, a bolinha laranja do microfone fica acesa no topo do iPhone; isso é normal.")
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
            Toggle("Animações de espera (olhar em volta, bocejar…)", isOn: $s.spontaneous)
            Picker("Vida própria (puxar assunto sozinho)", selection: $s.autonomy) {
                Text("Desligada").tag(0)
                Text("Pouca (~40 min)").tag(1)
                Text("Normal (~20 min)").tag(2)
                Text("Bastante (~10 min)").tag(3)
            }
            Toggle("Efeitos sonoros", isOn: $s.soundEffects)
            Toggle("Reagir aos sons (música, palmas, risadas, cachorro, campainha…)", isOn: $s.soundReactions)
            Toggle("Bichinho virtual (energia, felicidade e nível)", isOn: $s.petMode)
            Stepper(s.sleepMinutes == 0 ? "Nunca dormir" : "Dormir após \(Int(s.sleepMinutes)) min parado",
                    value: $s.sleepMinutes, in: 0...60, step: 1)
        }
    }

    private var voiceSection: some View {
        Section {
            Toggle("Voz natural do Gemini", isOn: $s.geminiVoiceOn)
            if s.geminiVoiceOn {
                Picker("Voz do Gemini", selection: $s.geminiVoice) {
                    ForEach(Voice.geminiVoices) { v in
                        Text(v.label).tag(v.name)
                    }
                }
                Picker("Qualidade da voz", selection: $s.ttsModel) {
                    Text("Rápida e natural").tag("gemini-3.8-flash-lite-tts")
                    Text("Mais caprichada (demora um pouco mais)").tag("gemini-3.8-flash-tts")
                }
                if s.geminiKey.isEmpty {
                    Text("A voz do Gemini usa a chave do Gemini (seção Inteligência artificial).")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            Picker("Voz do iPhone (reserva)", selection: $s.voiceId) {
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
            VoiceStatus(voice: bot.voice)
        } header: {
            Text("Voz")
        } footer: {
            Text("A voz do Gemini é mais natural e amigável, mas precisa de internet e leva um segundinho a mais. Se ela falhar, o robô usa a voz do iPhone. Dica: em Ajustes do iPhone > Acessibilidade > Conteúdo Falado > Vozes > Português (Brasil), baixe uma voz \"Aprimorada\" para a reserva ficar melhor.")
        }
    }

    private func qualityLabel(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return "(premium)"
        case .enhanced: return "(aprimorada)"
        default: return v.language == "pt-BR" ? "" : "(\(v.language))"
        }
    }

    private var homeSection: some View {
        Section {
            ForEach(Array(s.homeShortcuts.enumerated()), id: \.offset) { item in
                Label(item.element, systemImage: "house")
            }
            .onDelete { offsets in
                var list = s.homeShortcuts
                list.remove(atOffsets: offsets)
                s.homeShortcuts = list
            }
            HStack {
                TextField("Nome exato do atalho", text: $newShortcut)
                Button("Adicionar") {
                    let n = newShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !n.isEmpty, !s.homeShortcuts.contains(n) else { return }
                    s.homeShortcuts = s.homeShortcuts + [n]
                    newShortcut = ""
                }
            }
            Link("Abrir o app Atalhos", destination: URL(string: "shortcuts://")!)
        } header: {
            Text("Atalhos do iPhone (opcional)")
        } footer: {
            Text("1) No app Atalhos do iPhone, crie um atalho para cada comando, por exemplo \"Ligar luz da sala\", usando a cena do Smart Life ou o app Casa. 2) Escreva aqui o nome exato do atalho. 3) Diga \"Hey Looi, ligar luz da sala\". O iPhone abre o Atalhos por um instante e volta sozinho.")
        }
    }

    private var cameraSection: some View {
        Section {
            Toggle("Olhos seguem meu rosto", isOn: $s.faceTracking)
            Toggle("Inverter direção do olhar", isOn: $s.mirrorGaze)
            Toggle("Virar o corpo para me seguir", isOn: $s.followFace)
            Toggle("Reagir quando eu comer ou beber", isOn: $s.foodReactions)
            Toggle("Entender gestos da mão (acenar, joinha, palma, 👌 = foto)", isOn: $s.handGestures)
            Toggle("Sorrir quando eu sorrir", isOn: $s.smileMirror)
            if s.foodReactions {
                Text("A câmera vê agora: \(bot.sceneLabels.isEmpty ? "…" : bot.sceneLabels)")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        } header: {
            Text("Câmera")
        } footer: {
            Text("Se os olhos olharem para o lado errado, ligue \"Inverter\". Pergunte \"o que você está vendo?\" ou mostre um papel e diga \"lê isso pra mim\". Gestos: acene (ele acena de volta), joinha, palma parada (ele para de andar) e soquinho. Os sons do ambiente só são percebidos com a ativação por voz ligada.")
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

    private var smartLifeSection: some View {
        Section {
            SecureField("Cole a chave do Smart Life (sk-...)", text: $s.tuyaKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(bot.home.syncing ? "Conectando…" : "Conectar e buscar meus aparelhos") {
                smartStatus = ""
                bot.syncSmartLife { smartStatus = $0 }
            }
            .disabled(bot.home.syncing || s.tuyaKey.trimmingCharacters(in: .whitespaces).isEmpty)
            if !smartStatus.isEmpty || !bot.home.status.isEmpty {
                Text(smartStatus.isEmpty ? bot.home.status : smartStatus).font(.footnote)
            }
            SmartLifeDevices(home: bot.home, bot: bot)
            Link("Pegar a chave grátis (tuya.ai)", destination: URL(string: "https://tuya.ai/developer")!)
        } header: {
            Text("Smart Life (casa inteligente)")
        } footer: {
            Text("1) Abra o link acima no Safari e toque em \"Get API Key\". 2) Entre com a sua conta do Smart Life. 3) Copie a chave (começa com sk-) e cole aqui. 4) Toque em Conectar. Depois é só falar: \"Hey Looi, apaga a luz da sala\", \"liga o ventilador\", \"deixa a luz do quarto azul em 30%\", \"a luz da cozinha está acesa?\". A chave fica guardada só neste iPhone; se você trocar o nome de um aparelho no Smart Life, toque em Conectar de novo.")
        }
    }

    private var assistantSection: some View {
        Section {
            HStack {
                Text("Sua cidade")
                TextField("Betim, MG", text: $s.city).multilineTextAlignment(.trailing)
            }
            Toggle("Resumo de bom dia automático", isOn: $s.autoMorning)
            HStack {
                Text("Atalho da manhã")
                TextField("Opcional", text: $s.morningShortcut).multilineTextAlignment(.trailing)
            }
            HStack {
                Text("Atalho da noite")
                TextField("Ex.: Apagar luzes", text: $s.nightShortcut).multilineTextAlignment(.trailing)
            }
            Toggle("Usar a Agenda do iPhone", isOn: $s.useCalendar)
            Toggle("Listas também no app Lembretes", isOn: $s.syncLists)
            Button("Permitir acesso à Agenda e aos Lembretes") {
                agendaStatus = "Pedindo…"
                bot.requestAgendaAccess { agendaStatus = $0 }
            }
            if !agendaStatus.isEmpty {
                Text(agendaStatus).font(.footnote)
            }
            Stepper("Foco: \(Int(s.focusMinutes)) min", value: $s.focusMinutes, in: 5...90, step: 5)
            Stepper("Pausa: \(Int(s.breakMinutes)) min", value: $s.breakMinutes, in: 1...30, step: 1)
        } header: {
            Text("Assistente")
        } footer: {
            Text("Diga \"bom dia\" para ouvir o clima, a agenda, os lembretes e uma notícia. De manhã, na primeira vez que ele te vê, faz isso sozinho. \"Boa noite\" fala da agenda de amanhã, roda o atalho da noite (ex.: apagar as luzes) e ele dorme. Peça: \"o que tenho hoje?\", \"marca dentista amanhã às 15h\", \"me acorda às 7\", \"coloca leite na lista de compras\", \"modo foco\".")
        }
    }

    private var funSection: some View {
        Section {
            Picker("Enfeite do rosto", selection: $s.themeChoice) {
                Text("Automático (pela data)").tag("auto")
                ForEach(FaceTheme.allCases) { t in
                    Text(t.label).tag(t.rawValue)
                }
            }
            HStack {
                Text("Seu aniversário")
                TextField("dd/mm", text: $s.birthday)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
            }
            Toggle("Modo criança", isOn: $s.kidMode)
        } header: {
            Text("Diversão")
        } footer: {
            Text("No automático ele usa gorro de Natal em dezembro, chapéu de festa no Ano Novo e no seu aniversário, confete no Carnaval, chapéu de palha em junho e chapéu de bruxa no Halloween. O modo criança deixa a conversa mais simples e carinhosa.")
        }
    }

    private var guardSection: some View {
        Section {
            SecureField("Token do seu bot do Telegram", text: $s.telegramToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Text("Chat")
                TextField("número do chat", text: $s.telegramChat)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
            }
            Button(telegramBusy ? "Procurando…" : "Descobrir meu chat") {
                telegramBusy = true
                Telegram.findChat(token: s.telegramToken) { chat, msg in
                    telegramBusy = false
                    if let c = chat { s.telegramChat = c }
                    telegramStatus = msg
                }
            }
            .disabled(telegramBusy || s.telegramToken.isEmpty)
            Button("Enviar mensagem de teste") {
                telegramStatus = "Enviando…"
                bot.testTelegram { telegramStatus = $0 }
            }
            .disabled(!s.telegramReady)
            if !telegramStatus.isEmpty {
                Text(telegramStatus).font(.footnote)
            }
        } header: {
            Text("Modo vigia (Telegram)")
        } footer: {
            Text("1) No Telegram, abra o @BotFather, mande /newbot e siga os passos; ele te dá um token. 2) Cole o token aqui. 3) Abra o seu bot novo, toque em Iniciar e mande \"oi\". 4) Toque em \"Descobrir meu chat\". Depois diga \"Hey Looi, modo vigia\": se alguém aparecer na câmera, ele te manda uma foto; se ouvir um barulho, manda um aviso. O token fica guardado só neste iPhone.")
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
        Section("Como usar (versão \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"))") {
            Text("Diga \"Hey \(wakeName)\" ou toque no rosto para conversar. Ele continua ouvindo depois de responder; fique em silêncio ou diga \"tchau\" para encerrar.")
            Text("Diga \"explorar a mesa\", \"para\", \"acende o farol\", \"apaga o farol\" ou \"vai dormir\".")
            Text("Toque nos lados do corpo para fazer carinho. Toque na tela para acordá-lo. Dois ou três toques rápidos fazem cócegas; quatro toques rápidos perto dos olhos deixam ele bravo, de olhos vermelhos.")
            Text("Com a câmera ligada, se você comer ou beber na frente dele, ele lancha ou brinda junto com você.")
            Text("Novidades da 3.0: \"tira uma foto minha\", \"lê isso pra mim\", \"modo foco\", \"modo vigia\", \"modo inglês\", \"bom dia\", \"boa noite\", \"me acorda às 7\", \"coloca pão na lista de compras\", \"pedra, papel e tesoura\", \"jogo da memória\", \"adivinhe o número\", \"charadas\", \"conta uma história\" e \"toma energia\".")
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

/// Lista de lembretes e timers ativos.
struct RemindersSection: View {
    @ObservedObject var reminders: Reminders

    private var formatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "dd/MM 'às' HH:mm"
        return f
    }

    var body: some View {
        Section {
            if reminders.items.isEmpty {
                Text("Nenhum. Diga, por exemplo: \"Hey Looi, me lembra de ligar para o cliente às 15h\" ou \"Hey Looi, timer de 10 minutos\".")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            } else {
                ForEach(reminders.items) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(r.text, systemImage: r.isTimer ? "timer" : "bell")
                        Text(formatter.string(from: r.date)).font(.caption).foregroundColor(.secondary)
                    }
                }
                .onDelete { offsets in
                    let ids = offsets.map { reminders.items[$0].id }
                    ids.forEach { reminders.remove($0) }
                }
            }
        } header: {
            Text("Lembretes e timers")
        } footer: {
            Text("Com o app aberto, o robô fala o lembrete. Com o app fechado, chega um aviso no iPhone.")
        }
    }
}

/// Listas faladas (compras, tarefas...).
struct ListsSection: View {
    @ObservedObject var lists: Lists
    let bot: Companion

    var body: some View {
        Section {
            if lists.names.isEmpty {
                Text("Nenhuma lista ainda. Diga: \"Hey Looi, coloca leite e pão na lista de compras\".")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            } else {
                ForEach(lists.names, id: \.self) { name in
                    let items = lists.lists[name] ?? []
                    DisclosureGroup("\(name.capitalized) (\(items.count))") {
                        if items.isEmpty {
                            Text("Vazia").foregroundColor(.secondary)
                        }
                        ForEach(items, id: \.self) { item in
                            HStack {
                                Text(item)
                                Spacer()
                                Button {
                                    bot.removeListItem(name, item)
                                } label: {
                                    Image(systemName: "checkmark.circle")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        Button("Apagar a lista", role: .destructive) { lists.delete(name) }
                    }
                }
            }
        } header: {
            Text("Listas")
        } footer: {
            Text("Toque no ✓ para riscar um item. Com a opção ligada em Assistente, as listas aparecem também no app Lembretes do iPhone (\"Looi - Compras\", \"Looi - Tarefas\").")
        }
    }
}

/// Aparelhos do Smart Life, com botão para testar.
struct SmartLifeDevices: View {
    @ObservedObject var home: SmartLife
    let bot: Companion
    @State private var result = ""

    var body: some View {
        if !home.devices.isEmpty {
            ForEach(home.devices) { d in
                HStack {
                    Circle().fill(d.online ? Color.green : Color.red).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.name)
                        Text("\(d.room.isEmpty ? "" : d.room + " · ")\(d.kindLabel)\(d.online ? "" : " · offline")")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if d.switchCode != nil {
                        Button(d.isOn == true ? "Desligar" : "Ligar") {
                            result = "Enviando…"
                            bot.toggleDevice(d.id) { result = $0 }
                        }
                        .buttonStyle(.bordered)
                        .disabled(!d.online)
                    }
                }
            }
            if !result.isEmpty {
                Text(result).font(.footnote)
            }
        }
    }
}

/// Mostra qual voz falou por último (Gemini ou iPhone) e o motivo de falhas.
struct VoiceStatus: View {
    @ObservedObject var voice: Voice

    var body: some View {
        if !voice.lastInfo.isEmpty {
            Text("Última fala: \(voice.lastInfo)")
                .font(.footnote)
                .foregroundColor(voice.lastInfo.hasPrefix("Voz do Gemini") ? .green : .orange)
        }
    }
}

/// Treino: você fala o nome algumas vezes e o app aprende como o iPhone escreve a sua voz.
struct WakeTrainingView: View {
    @ObservedObject var bot: Companion
    @ObservedObject var listener: Listener
    @EnvironmentObject var s: AppSettings
    @Environment(\.dismiss) private var dismiss

    private var name: String { s.robotName.trimmingCharacters(in: .whitespaces).isEmpty ? "Looi" : s.robotName }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Fale só \"\(name)\", do jeito que você vai chamar, cada vez que o microfone abrir. São 5 vezes.")
                    if bot.trainingActive {
                        HStack {
                            Image(systemName: bot.trainingListening ? "mic.fill" : "mic")
                                .foregroundColor(bot.trainingListening ? .red : .secondary)
                            Text(bot.trainingListening ? "Ouvindo… fale \"\(name)\"" : "Aguarde…")
                            Spacer()
                            Text("\(bot.trainingSamples.count)/5").bold()
                        }
                        if bot.trainingListening && !listener.partial.isEmpty {
                            Text("Ouvindo: \(listener.partial)").font(.footnote).foregroundColor(.secondary)
                        }
                    } else {
                        Button("Começar") { bot.beginWakeTraining() }
                    }
                }
                if !bot.trainingSamples.isEmpty {
                    Section("O iPhone escreveu") {
                        ForEach(Array(bot.trainingSamples.enumerated()), id: \.offset) { _, t in
                            Text(t)
                        }
                    }
                    Section {
                        Text(bot.trainingWords.isEmpty ? "Nada útil ainda." : "Vou aprender: " + bot.trainingWords.joined(separator: ", "))
                        Button("Salvar o que aprendi") {
                            bot.finishWakeTraining(save: true)
                            dismiss()
                        }
                        .disabled(bot.trainingWords.isEmpty)
                    } footer: {
                        Text("Depois de salvar, quando o iPhone escrever qualquer uma dessas palavras, o robô entende que você chamou.")
                    }
                }
            }
            .navigationTitle("Treinar o nome")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") {
                        bot.finishWakeTraining(save: false)
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(bot.trainingActive)
    }
}
