import SwiftUI
import UIKit

@main
struct LooiLivreApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var bot: Companion

    init() {
        let s = AppSettings()
        _settings = StateObject(wrappedValue: s)
        _bot = StateObject(wrappedValue: Companion(settings: s))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(bot)
                .preferredColorScheme(.dark)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var bot: Companion
    @Environment(\.scenePhase) private var scenePhase
    @State private var showControl = false
    @State private var showSettings = false
    @State private var showPet = false
    @State private var showGallery = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                FaceView(face: bot.face)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { v in
                                if abs(v.translation.width) < 15 && abs(v.translation.height) < 15 {
                                    bot.tap(at: v.location, in: geo.size)
                                }
                            }
                    )
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    LinkBadge(robot: bot.robot)
                    Spacer()
                    StatusChips()
                    TimerBadge(reminders: bot.reminders)
                    Spacer()
                    Button { showControl = true } label: {
                        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").padding(10)
                    }
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill").padding(10)
                    }
                }
                .font(.system(size: 20))
                .foregroundColor(.white.opacity(0.35))
                .padding(.horizontal, 12)
                .padding(.top, 4)

                Spacer()

                HStack(alignment: .bottom, spacing: 8) {
                    QuickBar(showPet: $showPet, showGallery: $showGallery)
                    CaptionBar(listener: bot.listener)
                        .frame(maxWidth: .infinity)
                    Color.clear.frame(width: 200, height: 1)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            if let game = bot.activeGame {
                GameView(model: game,
                         color: Color(red: settings.eyeColor.rgb.r, green: settings.eyeColor.rgb.g, blue: settings.eyeColor.rgb.b),
                         onClose: { bot.endGame() })
                    .transition(.opacity)
            }
            if let g = bot.rps {
                RPSView(game: g, onClose: { bot.endMiniGames() })
                    .transition(.opacity)
            }
            if let g = bot.simon {
                SimonView(game: g, onClose: { bot.endMiniGames() })
                    .transition(.opacity)
            }
            PhotoCountdownView(count: bot.photoCount, flash: bot.photoFlash)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            updateOrientation()
            bot.start()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            updateOrientation()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                UIApplication.shared.isIdleTimerDisabled = true
                bot.sceneActive(true)
            } else if phase == .background {
                bot.sceneActive(false)
            }
        }
        .sheet(isPresented: $showControl) {
            ControlView(robot: bot.robot)
                .environmentObject(settings)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(bot: bot)
                .environmentObject(settings)
        }
        .sheet(isPresented: $showGallery) {
            GalleryView(gallery: bot.gallery)
        }
        .sheet(isPresented: $showPet) {
            PetView(pet: bot.pet, bot: bot)
                .environmentObject(settings)
        }
    }

    private func updateOrientation() {
        switch UIDevice.current.orientation {
        case .portrait: bot.tracker.setOrientation(.portrait)
        case .portraitUpsideDown: bot.tracker.setOrientation(.upsideDown)
        case .landscapeLeft: bot.tracker.setOrientation(.landscapeLeft)
        case .landscapeRight: bot.tracker.setOrientation(.landscapeRight)
        default: break
        }
    }
}

/// Bolinha de status da conexão com o corpo do robô.
struct LinkBadge: View {
    @ObservedObject var robot: LooiRobot

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            if robot.link != .ready {
                Text(robot.status).font(.caption2).lineLimit(1)
            } else if let b = robot.battery {
                Text("\(b)%").font(.caption2)
            }
        }
        .padding(.leading, 6)
    }

    private var color: Color {
        switch robot.link {
        case .ready: return .green
        case .searching, .connecting: return .orange
        default: return .red
        }
    }
}

/// Legenda discreta: o que você falou / o que ele respondeu.
struct CaptionBar: View {
    @EnvironmentObject var bot: Companion
    @EnvironmentObject var settings: AppSettings
    @ObservedObject var listener: Listener

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .medium, design: .rounded))
            .foregroundColor(.white.opacity(0.6))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: 700)
            .allowsHitTesting(false)
    }

    private var text: String {
        switch bot.mode {
        case .listening:
            if bot.liveActive { return bot.caption.isEmpty ? "Pode falar…" : bot.caption }
            return listener.partial.isEmpty ? "Estou ouvindo…" : listener.partial
        case .thinking:
            return bot.caption
        case .speaking:
            return bot.caption
        case .sleeping:
            return ""
        case .idle:
            if settings.currentKey.isEmpty { return "Toque na engrenagem para colocar a chave da IA" }
            if !bot.caption.isEmpty { return bot.caption }
            if listener.dictationOff {
                return "Ative o Ditado do iPhone (Ajustes > Geral > Teclado) para o \"Hey Looi\". Toque na tela para falar."
            }
            if listener.isWaiting {
                let n = settings.robotName.trimmingCharacters(in: .whitespaces)
                return "Diga \"Hey \(n.isEmpty ? "Looi" : n)\" ou toque na tela"
            }
            return "Toque na tela para conversar"
        }
    }
}

/// Botões rápidos: Explorar, Ficar, Jogos, Bichinho e Mais.
struct QuickBar: View {
    @EnvironmentObject var bot: Companion
    @EnvironmentObject var settings: AppSettings
    @Binding var showPet: Bool
    @Binding var showGallery: Bool

    var body: some View {
        HStack(spacing: 14) {
            Button { bot.startExplore() } label: {
                item("figure.walk", "Explorar", on: false)
            }
            Button { bot.toggleStay() } label: {
                item(bot.stayMode ? "hand.raised.fill" : "hand.raised", "Ficar", on: bot.stayMode)
            }
            Menu {
                Button("Pedra, papel e tesoura ✋") { bot.startRPS() }
                Button("Jogo da memória") { bot.startSimon() }
                Button("Adivinhe o número") { bot.startNumberGame() }
                Button("Charadas") { bot.startTalkGame("charadas") }
                Button("Quiz de perguntas") { bot.startQuiz() }
                Button("Criar uma história juntos") { bot.startTalkGame("historia") }
                Button("Quebra-blocos (10 fases)") { bot.startGame(.breakout) }
                Button("Pong (10 fases)") { bot.startGame(.pong) }
                Button("Chuva de estrelas") { bot.startGame(.stars) }
            } label: {
                item("gamecontroller", "Jogos", on: false)
            }
            if settings.petMode {
                Button { showPet = true } label: {
                    item(bot.pet.hungry ? "battery.25" : "pawprint", "Bichinho", on: bot.pet.hungry || bot.pet.lonely)
                }
            }
            Menu {
                Button { bot.takePhoto() } label: { Label("Tirar uma foto minha", systemImage: "camera") }
                Button { showGallery = true } label: { Label("Galeria do Looi", systemImage: "photo.on.rectangle") }
                Button { bot.toggleFocus() } label: { Label(bot.focus == nil ? "Modo foco (Pomodoro)" : "Parar o modo foco", systemImage: "timer") }
                Button { bot.toggleGuard() } label: { Label(bot.guardOn ? "Desligar o modo vigia" : "Modo vigia (Telegram)", systemImage: "eye") }
                Button { bot.toggleEnglish() } label: { Label(bot.englishMode ? "Voltar para o português" : "Professor de inglês", systemImage: "character.bubble") }
                Button { bot.morningBriefing() } label: { Label("Resumo de bom dia", systemImage: "sun.max") }
                Button { bot.goodNight() } label: { Label("Rotina de boa noite", systemImage: "moon.stars") }
                Button { bot.startTalkGame("conto") } label: { Label("Contar uma história", systemImage: "book") }
                Button { bot.setKidMode(!settings.kidMode) } label: { Label(settings.kidMode ? "Sair do modo criança" : "Modo criança", systemImage: "figure.and.child.holdinghands") }
            } label: {
                item("ellipsis.circle", "Mais", on: false)
            }
        }
        .frame(width: 270, alignment: .leading)
    }

    private func item(_ icon: String, _ label: String, on: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 19))
            Text(label).font(.system(size: 10, weight: .medium, design: .rounded))
        }
        .foregroundColor(on ? Color.orange.opacity(0.9) : Color.white.opacity(0.35))
    }
}

/// Contagem regressiva do próximo timer.
struct TimerBadge: View {
    @ObservedObject var reminders: Reminders

    var body: some View {
        if let t = reminders.nextTimer {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Label(Reminders.countdown(t.date.timeIntervalSince(context.date)), systemImage: "timer")
                    .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundColor(.white.opacity(0.6))
            }
        }
    }
}

/// Avisos no topo: foco, vigia, inglês, criança, despertador.
struct StatusChips: View {
    @EnvironmentObject var bot: Companion
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        HStack(spacing: 8) {
            if let f = bot.focus {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    chip(f.resting ? "cup.and.saucer.fill" : "brain.head.profile",
                         (f.resting ? "Pausa " : "Foco ") + Reminders.countdown(f.ends.timeIntervalSince(context.date)),
                         .orange)
                }
                .onTapGesture { bot.stopFocus() }
            }
            if bot.guardOn {
                chip("eye.fill", "VIGIA", .red).onTapGesture { bot.stopGuard() }
            }
            if bot.englishMode {
                chip("character.bubble.fill", "English", .blue).onTapGesture { bot.setEnglish(false) }
            }
            if settings.liveMode && !settings.geminiKey.isEmpty {
                if bot.liveActive || bot.liveWarmReady {
                    chip("bolt.fill", "ao vivo", .green)
                } else if bot.liveStatus.contains("modo normal") {
                    chip("tortoise.fill", "modo normal", .orange)
                }
            }
            if settings.kidMode {
                chip("figure.and.child.holdinghands", "Criança", .pink)
            }
            if bot.alarmRinging {
                chip("alarm.fill", "Toque para desligar", .yellow).onTapGesture { bot.stopAlarm(byUser: true) }
            }
        }
    }

    private func chip(_ icon: String, _ text: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundColor(color.opacity(0.9))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.15)))
    }
}

/// Painel do bichinho virtual.
struct PetView: View {
    @ObservedObject var pet: Pet
    let bot: Companion
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Nível")
                        Spacer()
                        Text("\(pet.level)").font(.title2.bold())
                    }
                    ProgressView(value: Double(pet.xpInLevel), total: 100) {
                        Text("Experiência para o próximo nível: \(pet.xpInLevel)/100").font(.footnote)
                    }
                }
                Section("Como ele está") {
                    bar("Energia (fome de energia)", pet.energy, .green)
                    bar("Felicidade", pet.happiness, .pink)
                    Text("Humor: \(pet.moodText)").font(.footnote).foregroundColor(.secondary)
                }
                Section {
                    Button("🔋 Dar energia (alimentar)") { dismiss(); bot.feedPet() }
                    Button("💗 Fazer carinho") { dismiss(); bot.cuddlePet() }
                    Button("✋ Brincar de pedra, papel e tesoura") { dismiss(); bot.startRPS() }
                    Button("😴 Pôr para dormir") { dismiss(); bot.sleepNow() }
                } footer: {
                    Text("Ele ganha experiência quando você conversa, brinca, faz carinho, tira fotos e completa pomodoros. A energia cai com o tempo e volta quando ele dorme, carrega na base ou quando você diz \"toma energia\".")
                }
            }
            .navigationTitle("Bichinho")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }

    private func bar(_ title: String, _ value: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(value))%").foregroundColor(.secondary)
            }
            ProgressView(value: max(0, min(100, value)), total: 100).tint(color)
        }
    }
}
