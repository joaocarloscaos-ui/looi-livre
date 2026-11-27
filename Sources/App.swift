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
                    QuickBar()
                    CaptionBar(listener: bot.listener)
                        .frame(maxWidth: .infinity)
                    Color.clear.frame(width: 150, height: 1)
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
            if listener.isWaiting {
                let n = settings.robotName.trimmingCharacters(in: .whitespaces)
                return "Diga \"Hey \(n.isEmpty ? "Looi" : n)\" ou toque na tela"
            }
            return "Toque na tela para conversar"
        }
    }
}

/// Botões rápidos: Explorar, Ficar e Jogos.
struct QuickBar: View {
    @EnvironmentObject var bot: Companion

    var body: some View {
        HStack(spacing: 16) {
            Button { bot.startExplore() } label: {
                item("figure.walk", "Explorar", on: false)
            }
            Button { bot.toggleStay() } label: {
                item(bot.stayMode ? "hand.raised.fill" : "hand.raised", "Ficar", on: bot.stayMode)
            }
            Menu {
                Button("Pong") { bot.startGame(.pong) }
                Button("Chuva de estrelas") { bot.startGame(.stars) }
                Button("Quiz de perguntas") { bot.startQuiz() }
            } label: {
                item("gamecontroller", "Jogos", on: false)
            }
        }
        .frame(width: 150, alignment: .leading)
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
