import Foundation
import CoreBluetooth
import Combine

/// Eventos que o corpo do robô manda para o app.
enum LooiEvent {
    case connected
    case disconnected
    case docked(Bool)
    case touchLeft
    case touchRight
    case touchFront
    case edge
    case lifted
    case putDown
    case power(Bool)
}

/// Gestos montados só com comandos já confirmados pela comunidade (andar/virar e cabeça).
enum LooiGesture: String, CaseIterable, Identifiable {
    case explore, nod, shakeNo, lookAround, dance, wiggle, spin, forward, back, lookUp, lookDown, excited, rest, center

    var id: String { rawValue }

    var label: String {
        switch self {
        case .explore: return "Explorar a mesa"
        case .nod: return "Sim"
        case .shakeNo: return "Não"
        case .lookAround: return "Olhar em volta"
        case .dance: return "Dançar"
        case .wiggle: return "Rebolar"
        case .spin: return "Girar"
        case .forward: return "Frente"
        case .back: return "Trás"
        case .lookUp: return "Olhar p/ cima"
        case .lookDown: return "Olhar p/ baixo"
        case .excited: return "Animado"
        case .rest: return "Descansar"
        case .center: return "Cabeça no centro"
        }
    }

    /// Gestos que fazem a base andar ou girar (bloqueados no modo "Ficar").
    var movesBase: Bool {
        switch self {
        case .nod, .lookUp, .lookDown, .rest, .center: return false
        default: return true
        }
    }

    static func from(action: String) -> LooiGesture? {
        let a = action.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
            .replacingOccurrences(of: " ", with: "_")
        switch a {
        case "explorar", "explorar_mesa", "explorar_a_mesa", "passear": return .explore
        case "sim", "acenar", "concordar": return .nod
        case "nao", "negar": return .shakeNo
        case "olhar_em_volta", "olhar_ao_redor": return .lookAround
        case "dancar", "danca": return .dance
        case "rebolar": return .wiggle
        case "girar", "rodar": return .spin
        case "frente", "andar_frente": return .forward
        case "tras", "andar_tras", "re": return .back
        case "olhar_cima", "olhar_para_cima": return .lookUp
        case "olhar_baixo", "olhar_para_baixo": return .lookDown
        case "animado", "pular": return .excited
        default: return nil
        }
    }
}

/// Aparelho Bluetooth encontrado na busca (para conectar manualmente).
struct NearbyDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    var rssi: Int
}

/// Conexão Bluetooth com a base do LOOI.
/// Protocolo baseado nos projetos abertos da comunidade (andrey-tut/LOOI-Robot, Dan1el0sky/Looi-Robot,
/// lazybodybuilder/Looi e SOOPERCHARGE). Movimento: FED0 [velocidade, giro] repetido continuamente.
final class LooiRobot: NSObject, ObservableObject {
    enum Link: Equatable { case idle, bluetoothOff, unauthorized, searching, connecting, ready }

    @Published private(set) var link: Link = .idle
    @Published private(set) var status = "Desconectado"
    @Published private(set) var battery: Int?
    @Published private(set) var charging = false
    @Published private(set) var docked: Bool?
    @Published private(set) var lightOn = false
    @Published private(set) var lastPacket = ""
    @Published private(set) var characteristicsList = ""
    @Published private(set) var log: [String] = []
    @Published private(set) var nearby: [NearbyDevice] = []
    @Published private(set) var isExploring = false

    var onEvent: ((LooiEvent) -> Void)?
    var maxSpeed = 50
    var headCenter = 135
    var handshakeMode = 0 // 0 automático, 1 clássico, 2 com horário
    var debugEnabled = false

    var isReady: Bool { link == .ready }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var chars: [String: CBCharacteristic] = [:]
    private var pendingServices = 0
    private var wantConnected = false
    private var sessionToken = 0
    private var gestureToken = 0
    private var heartbeat: Timer?
    private var batteryTimer: Timer?
    private var scanTimer: Timer?
    private var tickCount = 0
    private var lastSentZero = false

    private var speed = 0
    private var turn = 0
    private var motionDeadline = Date.distantPast

    private var cliff: [UInt8] = [1, 1, 1, 1]
    private var isLifted = false
    private var lastFront = Date.distantPast
    private var frontDistance: Int?
    private var frontDistanceAt = Date.distantPast
    private var readyAt: Date?
    private var usedVariant = 1
    private var lastDebugPublish = Date.distantPast
    private var discovered: [UUID: CBPeripheral] = [:]
    private var listScanUntil = Date.distantPast
    private var exploreTimer: Timer?
    private var exploreUntil = Date.distantPast
    private var exploreStep = 0 // 0 frente, 1 ré, 2 girando
    private var exploreStepUntil = Date.distantPast

    private static let mainService = CBUUID(string: "00FF")
    private let variantKey = "looi.handshakeVariant"

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    // MARK: Conexão

    func connect() {
        wantConnected = true
        startConnecting()
    }

    func disconnect() {
        wantConnected = false
        scanTimer?.invalidate()
        if central.state == .poweredOn { central.stopScan() }
        if let p = peripheral, p.state != .disconnected {
            central.cancelPeripheralConnection(p)
        } else {
            link = central.state == .poweredOn ? .idle : link
            status = "Desconectado"
        }
    }

    func addLog(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        var l = log
        l.append("\(f.string(from: Date())) \(text)")
        if l.count > 14 { l.removeFirst(l.count - 14) }
        log = l
    }

    /// Procura aparelhos Bluetooth por 12 s e mostra a lista (para conectar manualmente).
    func scanNearby() {
        guard central.state == .poweredOn else {
            addLog("Bluetooth não está ligado/permitido")
            return
        }
        nearby = []
        listScanUntil = Date().addingTimeInterval(12)
        addLog("Procurando aparelhos por perto…")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + 12.2) { [weak self] in
            guard let self = self else { return }
            if self.link != .searching { self.central.stopScan() }
            self.addLog("Busca terminou: \(self.nearby.count) aparelho(s) com nome")
        }
    }

    func connectManually(_ id: UUID) {
        guard let p = discovered[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        wantConnected = true
        if let current = peripheral, current.state != .disconnected, current.identifier != id {
            central.cancelPeripheralConnection(current)
        }
        addLog("Conectando manualmente em \(p.name ?? "aparelho")")
        attach(p)
    }

    private func startConnecting() {
        guard central.state == .poweredOn else { return }
        if let p = peripheral, p.state != .disconnected { return }
        if link == .searching { return }

        // Se o iPhone já estiver ligado ao robô (ex.: outro app), reaproveita a conexão.
        let already = central.retrieveConnectedPeripherals(withServices: [Self.mainService])
        if let p = already.first(where: { ($0.name ?? "").uppercased().contains("LOOI") }) {
            addLog("O iPhone já estava ligado ao \(p.name ?? "LOOI"); reaproveitando")
            attach(p)
            return
        }

        link = .searching
        status = "Procurando o LOOI…"
        addLog("Procurando o LOOI…")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            guard let self = self, self.link == .searching else { return }
            self.central.stopScan()
            self.link = .idle
            self.status = "Não achei o LOOI. Feche o app oficial e ligue o robô."
            self.addLog("Não achei nenhum aparelho com LOOI no nome em 20 s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self = self, self.wantConnected, self.link == .idle else { return }
                self.startConnecting()
            }
        }
    }

    private func attach(_ p: CBPeripheral) {
        scanTimer?.invalidate()
        central.stopScan()
        peripheral = p
        p.delegate = self
        link = .connecting
        status = "Conectando…"
        central.connect(p, options: nil)
    }

    private func handleDrop() {
        let wasReady = link == .ready
        let quickDrop = readyAt.map { Date().timeIntervalSince($0) < 10 } ?? true
        sessionToken += 1
        gestureToken += 1
        stopTimers()
        readyAt = nil
        chars.removeAll()
        speed = 0
        turn = 0
        link = central.state == .poweredOn ? .idle : .bluetoothOff
        status = "Desconectado"
        if wasReady { onEvent?(.disconnected) }
        stopExplore()
        if wantConnected && handshakeMode == 0 && quickDrop {
            // Caiu logo depois de conectar: tenta o outro tipo de aperto de mão na próxima vez.
            let next = usedVariant == 1 ? 2 : 1
            UserDefaults.standard.set(next, forKey: variantKey)
        }
        if wantConnected {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.startConnecting() }
        }
    }

    private static func key(_ uuid: CBUUID) -> String {
        let s = uuid.uuidString.lowercased()
        if s.count == 4 { return s }
        if s.count == 36, s.hasPrefix("0000"), s.hasSuffix("-0000-1000-8000-00805f9b34fb") {
            let start = s.index(s.startIndex, offsetBy: 4)
            let end = s.index(start, offsetBy: 4)
            return String(s[start..<end])
        }
        return s
    }

    private func beginSession() {
        guard let p = peripheral else { return }
        addLog("Canais encontrados: \(chars.keys.sorted().map { $0.uppercased() }.joined(separator: " "))")
        guard chars["fed0"] != nil else {
            status = "Esse aparelho não parece um LOOI"
            addLog("Não tem o canal de movimento FED0: não parece um LOOI")
            central.cancelPeripheralConnection(p)
            return
        }
        characteristicsList = chars.keys.sorted().map { $0.uppercased() }.joined(separator: " ")
        status = "Fazendo o aperto de mão…"

        var variant: Int
        switch handshakeMode {
        case 1: variant = 1
        case 2: variant = 2
        default:
            let saved = UserDefaults.standard.integer(forKey: variantKey)
            variant = saved != 0 ? saved : (chars["fef0"] != nil ? 2 : 1)
        }
        if variant == 2 && chars["fef0"] == nil { variant = 1 }
        usedVariant = variant
        addLog(variant == 2 ? "Aperto de mão: com horário" : "Aperto de mão: clássico")

        if variant == 2 {
            // Variante "com horário" (lazybodybuilder/Looi): assina notificações, FEDA 03 → FEF0 hora → FEDA 81 01.
            subscribeAll()
            run([
                (0.35, { [weak self] in self?.write("feda", [0x03]) }),
                (0.15, { [weak self] in
                    guard let self = self else { return }
                    self.write("fef0", Array(self.timeString().utf8))
                }),
                (0.15, { [weak self] in self?.write("feda", [0x81, 0x01]) }),
                (0.30, { [weak self] in self?.finishHandshake() })
            ])
        } else {
            // Variante clássica (andrey-tut/LOOI-Robot): FEDA 01 → assina notificações → FEDA 03 → FED0 00 00.
            run([
                (0.10, { [weak self] in self?.write("feda", [0x01]) }),
                (0.10, { [weak self] in self?.subscribeAll() }),
                (0.30, { [weak self] in self?.write("feda", [0x03]) }),
                (0.20, { [weak self] in
                    self?.write("fed0", [0x00, 0x00], response: false)
                    self?.finishHandshake()
                })
            ])
        }
    }

    private func subscribeAll() {
        guard let p = peripheral else { return }
        for c in chars.values where c.properties.contains(.notify) || c.properties.contains(.indicate) {
            p.setNotifyValue(true, for: c)
        }
    }

    private func run(_ steps: [(TimeInterval, () -> Void)]) {
        let token = sessionToken
        var t: TimeInterval = 0
        for (delay, action) in steps {
            t += delay
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in
                guard let self = self, self.sessionToken == token, self.peripheral?.state == .connected else { return }
                action()
            }
        }
    }

    private func timeString() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "'A'yyyy MM dd HH mm ss"
        return f.string(from: Date())
    }

    private func finishHandshake() {
        link = .ready
        readyAt = Date()
        status = "Conectado"
        addLog("Pronto! Corpo conectado")
        startTimers()
        readBattery()
        onEvent?(.connected)
        let token = sessionToken
        let variant = usedVariant
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self = self, self.sessionToken == token, self.link == .ready else { return }
            UserDefaults.standard.set(variant, forKey: self.variantKey)
        }
    }

    private func startTimers() {
        stopTimers()
        let hb = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(hb, forMode: .common)
        heartbeat = hb
        let bt = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.readBattery() }
        RunLoop.main.add(bt, forMode: .common)
        batteryTimer = bt
    }

    private func stopTimers() {
        heartbeat?.invalidate()
        heartbeat = nil
        batteryTimer?.invalidate()
        batteryTimer = nil
    }

    // MARK: Escrita

    private func write(_ key: String, _ bytes: [UInt8], response: Bool = true) {
        guard let p = peripheral, p.state == .connected, let c = chars[key] else { return }
        var type: CBCharacteristicWriteType = response ? .withResponse : .withoutResponse
        if type == .withResponse && !c.properties.contains(.write) { type = .withoutResponse }
        if type == .withoutResponse && !c.properties.contains(.writeWithoutResponse) { type = .withResponse }
        p.writeValue(Data(bytes), for: c, type: type)
    }

    private var cliffOK: Bool { cliff.allSatisfy { $0 != 0 } }

    private func tick() {
        guard link == .ready, let p = peripheral, let c = chars["fed0"] else { return }
        tickCount += 1
        let now = Date()
        if now > motionDeadline {
            speed = 0
            turn = 0
        }
        var s = speed
        var t = turn
        if isLifted {
            s = 0
            t = 0
        }
        if s > 0 && frontBlocked { s = 0 }
        if s < 0 && cliff.count >= 4 && (cliff[2] == 0 || cliff[3] == 0) { s = 0 }
        let isZero = s == 0 && t == 0
        // Parado: manda "00 00" a cada 250 ms para manter a conexão viva.
        if isZero && lastSentZero && tickCount % 5 != 0 { return }
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        if type == .withoutResponse && !p.canSendWriteWithoutResponse { return }
        let sb = UInt8(bitPattern: Int8(max(-127, min(127, s))))
        let tb = UInt8(bitPattern: Int8(max(-127, min(127, t))))
        p.writeValue(Data([sb, tb]), for: c, type: type)
        lastSentZero = isZero
    }

    private func readBattery() {
        guard let p = peripheral, p.state == .connected, let c = chars["fed8"], c.properties.contains(.read) else { return }
        p.readValue(for: c)
    }

    // MARK: Comandos públicos

    /// Anda/vira por um tempo. speed e turn de -100 a 100 (turn positivo = esquerda).
    func move(speed: Int, turn: Int, for seconds: TimeInterval) {
        let cap = max(10, min(127, maxSpeed))
        self.speed = max(-cap, min(cap, speed))
        self.turn = max(-cap, min(cap, turn))
        motionDeadline = Date().addingTimeInterval(max(0.05, min(seconds, 10)))
    }

    /// Controle manual (joystick). Para sozinho depois de 10 s por segurança.
    func joystick(speed: Int, turn: Int) {
        gestureToken += 1
        move(speed: speed, turn: turn, for: 10)
    }

    func stop() {
        gestureToken += 1
        speed = 0
        turn = 0
        motionDeadline = .distantPast
        stopExplore()
    }

    // MARK: Explorar a mesa

    /// Anda sozinho pela mesa: vai para frente, e na beirada ou obstáculo dá ré e vira.
    func explore(for seconds: TimeInterval = 45) {
        guard isReady else { return }
        stop()
        exploreUntil = Date().addingTimeInterval(seconds)
        exploreStep = 0
        exploreStepUntil = Date().addingTimeInterval(Double.random(in: 2...4))
        isExploring = true
        setHead(min(255, headCenter + 25))
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.exploreTick() }
        RunLoop.main.add(t, forMode: .common)
        exploreTimer = t
        addLog("Explorando a mesa por \(Int(seconds)) s")
    }

    func stopExplore() {
        exploreTimer?.invalidate()
        exploreTimer = nil
        if isExploring {
            isExploring = false
            speed = 0
            turn = 0
            setHead(headCenter)
        }
    }

    private var frontBlocked: Bool {
        let obstacle = Date().timeIntervalSince(frontDistanceAt) < 0.6 && (frontDistance.map { $0 > 0 && $0 < 45 } ?? false)
        return !cliffOK || obstacle
    }

    private func exploreTick() {
        let now = Date()
        guard isReady, isExploring, now < exploreUntil, !isLifted else {
            stopExplore()
            return
        }
        switch exploreStep {
        case 0:
            if frontBlocked {
                exploreStep = 1
                exploreStepUntil = now.addingTimeInterval(0.5)
                move(speed: -28, turn: 0, for: 0.5)
            } else if now > exploreStepUntil {
                exploreStep = 2
                let d = Double.random(in: 0.4...1.0)
                exploreStepUntil = now.addingTimeInterval(d)
                move(speed: 0, turn: Bool.random() ? 42 : -42, for: d)
            } else {
                move(speed: 30, turn: 0, for: 0.3)
            }
        case 1:
            if now > exploreStepUntil {
                exploreStep = 2
                let d = Double.random(in: 0.6...1.2)
                exploreStepUntil = now.addingTimeInterval(d)
                move(speed: 0, turn: Bool.random() ? 45 : -45, for: d)
            }
        default:
            if now > exploreStepUntil {
                exploreStep = 0
                exploreStepUntil = now.addingTimeInterval(Double.random(in: 1.5...4))
            }
        }
    }

    /// 0 = cabeça para cima, 255 = para baixo.
    func setHead(_ value: Int) {
        write("fed1", [UInt8(max(0, min(255, value)))], response: false)
    }

    func setLight(_ on: Bool) {
        write("fed2", [on ? 0x01 : 0x00])
        lightOn = on
    }

    func play(_ g: LooiGesture) {
        guard isReady else { return }
        if g == .explore {
            explore()
            return
        }
        stopExplore()
        gestureToken += 1
        let token = gestureToken
        let c = headCenter
        var steps: [(TimeInterval, () -> Void)] = []

        func head(_ v: Int, after wait: TimeInterval) {
            steps.append((wait, { [weak self] in self?.setHead(v) }))
        }
        func drive(_ s: Int, _ t: Int, _ duration: TimeInterval, after wait: TimeInterval) {
            steps.append((wait, { [weak self] in self?.move(speed: s, turn: t, for: duration) }))
        }

        switch g {
        case .nod:
            head(c - 60, after: 0)
            head(c + 60, after: 0.22)
            head(c - 60, after: 0.22)
            head(c + 60, after: 0.22)
            head(c, after: 0.22)
        case .shakeNo:
            drive(0, 40, 0.16, after: 0)
            drive(0, -40, 0.16, after: 0.2)
            drive(0, 40, 0.16, after: 0.2)
            drive(0, -40, 0.16, after: 0.2)
        case .lookAround:
            head(c - 80, after: 0)
            drive(0, 32, 0.35, after: 0.3)
            drive(0, -32, 0.7, after: 0.6)
            drive(0, 32, 0.35, after: 0.9)
            head(c + 60, after: 0.5)
            head(c, after: 0.5)
        case .dance:
            for i in 0..<6 {
                drive(0, i % 2 == 0 ? 50 : -50, 0.22, after: i == 0 ? 0 : 0.26)
                head(i % 2 == 0 ? c - 50 : c + 40, after: 0.02)
            }
            head(c, after: 0.3)
        case .wiggle:
            for i in 0..<4 {
                drive(0, i % 2 == 0 ? 35 : -35, 0.14, after: i == 0 ? 0 : 0.17)
            }
        case .spin:
            drive(0, 55, 1.8, after: 0)
        case .forward:
            drive(35, 0, 0.6, after: 0)
        case .back:
            drive(-30, 0, 0.5, after: 0)
        case .lookUp:
            head(max(0, c - 100), after: 0)
            head(c, after: 2.5)
        case .lookDown:
            head(min(255, c + 90), after: 0)
            head(c, after: 2.5)
        case .excited:
            drive(40, 0, 0.14, after: 0)
            drive(-40, 0, 0.14, after: 0.18)
            drive(40, 0, 0.14, after: 0.18)
            drive(-40, 0, 0.14, after: 0.18)
            head(c - 60, after: 0.1)
            head(c, after: 0.3)
        case .rest:
            head(min(255, c + 90), after: 0)
        case .center:
            head(c, after: 0)
        case .explore:
            break
        }

        var t: TimeInterval = 0
        for (wait, action) in steps {
            t += wait
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in
                guard let self = self, self.gestureToken == token, self.isReady else { return }
                action()
            }
        }
    }

    // MARK: Sensores

    private func handle(_ key: String, _ b: [UInt8]) {
        if key == "fed8" {
            if let first = b.first { battery = Int(first) }
            if b.count >= 2 { charging = b[1] == 1 }
            return
        }
        guard key == "fed9", let type = b.first else { return }

        if debugEnabled && Date().timeIntervalSince(lastDebugPublish) > 0.2 {
            lastDebugPublish = Date()
            lastPacket = b.map { String(format: "%02X", $0) }.joined(separator: " ")
        }

        switch type {
        case 0x05 where b.count == 1:
            setDocked(true)
        case 0x06 where b.count == 1:
            setDocked(false)
        case 0x01 where b.count >= 5:
            updateCliff(Array(b[1...4]))
        case 0x09 where b.count >= 2:
            if b[1] == 1 { onEvent?(.touchLeft) }
        case 0x0A where b.count >= 2:
            if b[1] == 1 { onEvent?(.touchRight) }
        case 0x12:
            if Date().timeIntervalSince(lastFront) > 1.5 { onEvent?(.touchFront) }
            lastFront = Date()
        case 0x0B where b.count >= 2:
            charging = b[1] == 1
            onEvent?(.power(b[1] == 1))
        case 0x0E where b.count >= 3:
            frontDistance = Int(b[1]) | (Int(b[2]) << 8)
            frontDistanceAt = Date()
        default:
            break
        }
    }

    private func setDocked(_ v: Bool) {
        guard docked != v else { return }
        docked = v
        onEvent?(.docked(v))
    }

    private func updateCliff(_ c: [UInt8]) {
        let wasOK = cliffOK
        let wasLifted = isLifted
        let moving = Date() < motionDeadline
        cliff = c
        let allZero = c.allSatisfy { $0 == 0 }
        isLifted = allZero
        if allZero && !wasLifted {
            stop()
            onEvent?(.lifted)
        } else if wasLifted && !allZero && cliffOK {
            onEvent?(.putDown)
        } else if !allZero && !cliffOK && wasOK && moving {
            if speed > 0 { speed = 0 }
            if !isExploring { onEvent?(.edge) }
        }
    }
}

// MARK: - CoreBluetooth

extension LooiRobot: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if link == .bluetoothOff || link == .unauthorized {
                link = .idle
                status = "Desconectado"
            }
            if wantConnected { startConnecting() }
        case .poweredOff:
            link = .bluetoothOff
            status = "Bluetooth desligado"
            addLog("Bluetooth do iPhone está desligado")
        case .unauthorized:
            link = .unauthorized
            status = "Permita o Bluetooth para o Looi Livre nos Ajustes do iPhone"
            addLog("Sem permissão de Bluetooth")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        if !name.isEmpty {
            discovered[peripheral.identifier] = peripheral
            if Date() < listScanUntil || link == .searching {
                var list = nearby
                if let i = list.firstIndex(where: { $0.id == peripheral.identifier }) {
                    list[i].rssi = RSSI.intValue
                } else {
                    list.append(NearbyDevice(id: peripheral.identifier, name: name, rssi: RSSI.intValue))
                }
                nearby = list.sorted { $0.rssi > $1.rssi }
            }
        }
        guard name.uppercased().contains("LOOI"), link == .searching else { return }
        addLog("Achei \(name) (sinal \(RSSI.intValue))")
        attach(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        status = "Preparando…"
        addLog("Conectou no Bluetooth; lendo os canais…")
        sessionToken += 1
        chars.removeAll()
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        addLog("Falhou ao conectar: \(error?.localizedDescription ?? "sem detalhes")")
        handleDrop()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let secs = readyAt.map { Int(Date().timeIntervalSince($0)) }
        addLog("Desconectou\(secs.map { " depois de \($0) s" } ?? "")\(error.map { ": \($0.localizedDescription)" } ?? "")")
        handleDrop()
    }
}

extension LooiRobot: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        pendingServices = services.count
        if services.isEmpty {
            status = "O robô não respondeu. Tente de novo."
            central.cancelPeripheralConnection(peripheral)
            return
        }
        for s in services {
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            let k = Self.key(c.uuid)
            if chars[k] == nil || service.uuid == Self.mainService {
                chars[k] = c
            }
        }
        pendingServices -= 1
        if pendingServices <= 0 {
            pendingServices = 0
            beginSession()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        handle(Self.key(characteristic.uuid), [UInt8](data))
    }
}
