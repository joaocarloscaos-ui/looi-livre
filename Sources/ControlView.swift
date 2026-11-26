import SwiftUI

/// Controle manual do corpo do robô.
struct ControlView: View {
    @ObservedObject var robot: LooiRobot
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var head: Double = 135
    @State private var knob: CGSize = .zero

    private let radius: CGFloat = 90

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    statusCard
                    joystick
                    headCard
                    gestures
                    Button {
                        robot.stop()
                    } label: {
                        Label("PARAR", systemImage: "stop.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    debugCard
                }
                .padding()
            }
            .navigationTitle("Controle do corpo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .onAppear {
            head = settings.headCenter
            robot.debugEnabled = true
        }
        .onDisappear {
            robot.stop()
            robot.debugEnabled = false
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(robot.isReady ? Color.green : Color.orange).frame(width: 10, height: 10)
                Text(robot.status).font(.subheadline.bold())
                Spacer()
                if robot.isReady {
                    Button("Desconectar") { robot.disconnect() }.buttonStyle(.bordered)
                } else {
                    Button("Conectar") { robot.connect() }.buttonStyle(.borderedProminent)
                }
            }
            HStack(spacing: 16) {
                Label(robot.battery.map { "\($0)%" } ?? "—", systemImage: robot.charging ? "battery.100.bolt" : "battery.75")
                Label(robot.docked == true ? "iPhone encaixado" : (robot.docked == false ? "iPhone fora" : "—"),
                      systemImage: "iphone")
            }
            .font(.caption)
            .foregroundColor(.secondary)
            if !robot.isReady {
                Text("Dica: feche o app oficial do LOOI (arraste para cima na lista de apps) e ligue o robô.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.gray.opacity(0.15)))
    }

    private var joystick: some View {
        VStack(spacing: 8) {
            Text("Arraste para andar").font(.caption).foregroundColor(.secondary)
            ZStack {
                Circle().fill(Color.gray.opacity(0.18)).frame(width: radius * 2, height: radius * 2)
                Circle().stroke(Color.gray.opacity(0.4), lineWidth: 1).frame(width: radius * 2, height: radius * 2)
                Circle().fill(Color.accentColor).frame(width: 64, height: 64).offset(knob)
            }
            .frame(width: radius * 2 + 20, height: radius * 2 + 20)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        var d = value.translation
                        let len = sqrt(d.width * d.width + d.height * d.height)
                        if len > radius {
                            d = CGSize(width: d.width / len * radius, height: d.height / len * radius)
                        }
                        knob = d
                        let forward = Double(-d.height / radius)
                        let side = Double(d.width / radius)
                        let m = settings.maxSpeed
                        robot.joystick(speed: Int(forward * m), turn: Int(-side * m))
                    }
                    .onEnded { _ in
                        knob = .zero
                        robot.stop()
                    }
            )
            .disabled(!robot.isReady)
            .opacity(robot.isReady ? 1 : 0.4)
        }
    }

    private var headCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cabeça: \(Int(head))").font(.subheadline.bold())
            Slider(value: $head, in: 0...255, step: 1)
                .onChange(of: head) { v in robot.setHead(Int(v)) }
            HStack {
                Button("Cima") { head = 0 }
                Button("Centro") { head = settings.headCenter }
                Button("Baixo") { head = 255 }
                Spacer()
                Button("Usar como centro") { settings.headCenter = head }
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            Toggle("Lanterna", isOn: Binding(get: { robot.lightOn }, set: { robot.setLight($0) }))
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.gray.opacity(0.15)))
        .disabled(!robot.isReady)
    }

    private var gestures: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Gestos").font(.subheadline.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 10) {
                ForEach(LooiGesture.allCases) { g in
                    Button(g.label) { robot.play(g) }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .disabled(!robot.isReady)
    }

    private var debugCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Diagnóstico").font(.caption.bold())
            Text("Último sensor: \(robot.lastPacket.isEmpty ? "—" : robot.lastPacket)")
            Text("Canais: \(robot.characteristicsList.isEmpty ? "—" : robot.characteristicsList)")
        }
        .font(.caption2.monospaced())
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
