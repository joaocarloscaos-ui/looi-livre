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

            FaceView(face: bot.face)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { bot.tapFace() }

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    LinkBadge(robot: bot.robot)
                    Spacer()
                    Button { showControl = true } label: {
                        Image(systemName: "gamecontroller.fill").padding(10)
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

                CaptionBar(listener: bot.listener)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 10)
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
