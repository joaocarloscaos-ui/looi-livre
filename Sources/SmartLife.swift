import Foundation
import Combine

/// Uma função de um aparelho (ex.: switch_led, bright_value).
struct SLProperty {
    let code: String
    let name: String
    let type: String
    let access: String
    let min: Double?
    let max: Double?
    let step: Double?
    let unit: String
    let range: [String]

    var writable: Bool { access != "ro" && ["bool", "value", "enum", "string"].contains(type) }

    var spec: String {
        switch type {
        case "bool": return "bool"
        case "value":
            let a = min.map { String(Int($0)) } ?? "?"
            let b = max.map { String(Int($0)) } ?? "?"
            return "\(a)-\(b)\(unit.isEmpty ? "" : " " + unit)"
        case "enum": return range.prefix(8).joined(separator: "|")
        default: return "texto"
        }
    }

    init(code: String, name: String, type: String, access: String, min: Double?, max: Double?, step: Double?, unit: String, range: [String]) {
        self.code = code
        self.name = name
        self.type = type
        self.access = access
        self.min = min
        self.max = max
        self.step = step
        self.unit = unit
        self.range = range
    }

    init?(json p: [String: Any]) {
        guard let code = p["code"] as? String, !code.isEmpty else { return nil }
        let spec = p["typeSpec"] as? [String: Any] ?? [:]
        func num(_ v: Any?) -> Double? {
            if let n = v as? NSNumber { return n.doubleValue }
            if let s = v as? String { return Double(s) }
            return nil
        }
        self.init(code: code,
                  name: (p["name"] as? String) ?? code,
                  type: ((spec["type"] as? String) ?? "").lowercased(),
                  access: ((p["accessMode"] as? String) ?? "rw").lowercased(),
                  min: num(spec["min"]), max: num(spec["max"]), step: num(spec["step"]),
                  unit: (spec["unit"] as? String) ?? "",
                  range: (spec["range"] as? [Any])?.map { "\($0)" } ?? [])
    }

    var json: [String: Any] {
        var spec: [String: Any] = ["type": type, "unit": unit, "range": range]
        if let v = min { spec["min"] = v }
        if let v = max { spec["max"] = v }
        if let v = step { spec["step"] = v }
        return ["code": code, "name": name, "accessMode": access, "typeSpec": spec]
    }
}

/// Um aparelho do Smart Life.
struct SLDevice: Identifiable {
    let id: String
    var alias: String
    var name: String
    var category: String
    var online: Bool
    var room: String
    var props: [SLProperty] = []
    var state: [String: Any] = [:]

    static let lightCategories: Set<String> = ["dj", "dd", "xdd", "fwd", "dc", "tgq", "fsd", "sxd", "gyd", "tyndj", "mbd", "tgkg"]

    var isLight: Bool {
        if SLDevice.lightCategories.contains(category) { return true }
        let n = SmartLife.norm(name)
        return ["luz", "lampada", "abajur", "luminaria", "fita", "led", "lustre", "spot"].contains { n.contains($0) }
    }

    /// Palavras que o povo usa para esse tipo de aparelho.
    var kindWords: [String] {
        if isLight { return ["luz", "luzes", "lampada", "lampadas", "abajur", "luminaria", "fita", "led", "lustre"] }
        switch category {
        case "cz", "pc": return ["tomada", "tomadas", "plug", "filtro", "regua"]
        case "kg", "tdq", "cjkg", "qjdcz": return ["interruptor", "luz", "luzes"]
        case "fs", "fskg": return ["ventilador"]
        case "kt", "ktkzq", "infrared_ac": return ["ar", "condicionado", "climatizador"]
        case "cl", "clkg": return ["cortina", "persiana"]
        case "qn", "rs": return ["aquecedor"]
        case "sd": return ["aspirador"]
        case "jsq": return ["umidificador"]
        case "cs": return ["desumidificador"]
        default: return []
        }
    }

    var kindLabel: String {
        if isLight { return "luz" }
        switch category {
        case "cz", "pc": return "tomada"
        case "kg", "tdq", "cjkg": return "interruptor"
        case "fs": return "ventilador"
        case "kt", "infrared_ac": return "ar-condicionado"
        case "cl", "clkg": return "cortina"
        case "qn", "rs": return "aquecedor"
        case "sd": return "aspirador"
        case "sp": return "câmera"
        case "ms": return "fechadura"
        default: return category
        }
    }

    /// Qual função liga e desliga esse aparelho.
    var switchCode: String? {
        let bools = props.filter { $0.writable && $0.type == "bool" }
        for c in ["switch_led", "switch", "switch_1", "switch_on", "power", "switch_main"] where bools.contains(where: { $0.code == c }) {
            return c
        }
        if let c = bools.first(where: { $0.code.hasPrefix("switch") }) { return c.code }
        if !props.isEmpty { return nil }
        if isLight { return "switch_led" }
        if ["cz", "pc", "kg", "tdq", "cjkg"].contains(category) { return "switch_1" }
        return "switch"
    }

    var isOn: Bool? {
        guard let c = switchCode else { return nil }
        return state[c] as? Bool
    }

    var json: [String: Any] {
        var st: [String: Any] = [:]
        for (k, v) in state where v is NSNumber || v is String { st[k] = v }
        return ["id": id, "alias": alias, "name": name, "category": category, "online": online, "room": room,
                "props": props.map { $0.json }, "state": st]
    }

    init(id: String, alias: String, name: String, category: String, online: Bool, room: String) {
        self.id = id
        self.alias = alias
        self.name = name
        self.category = category
        self.online = online
        self.room = room
    }

    init?(json d: [String: Any]) {
        guard let id = d["id"] as? String else { return nil }
        self.init(id: id, alias: (d["alias"] as? String) ?? "", name: (d["name"] as? String) ?? "Aparelho",
                  category: (d["category"] as? String) ?? "", online: (d["online"] as? Bool) ?? true,
                  room: (d["room"] as? String) ?? "")
        props = (d["props"] as? [[String: Any]] ?? []).compactMap { SLProperty(json: $0) }
        state = d["state"] as? [String: Any] ?? [:]
    }
}

/// Junta respostas de várias chamadas (tudo na fila principal).
private final class SLBag {
    var pending = 0
    var rooms: [String: String] = [:]
    var found: [[String: Any]] = []
    var errors: [String] = []
}

/// Conversa direto com o Smart Life (nuvem da Tuya) usando a chave pessoal "sk-...".
final class SmartLife: ObservableObject {
    @Published private(set) var devices: [SLDevice] = []
    @Published private(set) var status = ""
    @Published private(set) var syncing = false

    var key = "" {
        didSet {
            if key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !devices.isEmpty {
                devices = []
                save()
            }
        }
    }

    private let storeKey = "looi.smartlife.devices"
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 25
        return URLSession(configuration: c)
    }()

    private(set) var lastSync: Date {
        get { UserDefaults.standard.object(forKey: "looi.smartlife.lastSync") as? Date ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "looi.smartlife.lastSync") }
    }
    private var lastStates = Date.distantPast

    init() {
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            devices = arr.compactMap { SLDevice(json: $0) }
        }
    }

    private func save() {
        let arr = devices.map { $0.json }
        if let data = try? JSONSerialization.data(withJSONObject: arr) {
            UserDefaults.standard.set(data, forKey: storeKey)
        }
    }

    static let regions: [String: String] = [
        "AY": "https://openapi.tuyacn.com",
        "AZ": "https://openapi.tuyaus.com",
        "EU": "https://openapi.tuyaeu.com",
        "IN": "https://openapi.tuyain.com",
        "UE": "https://openapi-ueaz.tuyaus.com",
        "WE": "https://openapi-weaz.tuyaeu.com",
        "SG": "https://openapi-sg.iotbing.com"
    ]

    private var cleanKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var baseURL: String? {
        let k = cleanKey
        guard k.hasPrefix("sk-"), k.count > 8 else { return nil }
        return SmartLife.regions[String(k.dropFirst(3).prefix(2)).uppercased()]
    }

    var ready: Bool { baseURL != nil }
    var hasLights: Bool { devices.contains { $0.isLight } }

    static func norm(_ s: String) -> String { WakeWord.normalize(s) }

    // MARK: Rede

    private enum Outcome {
        case ok(Any?)
        case fail(String)
    }

    private static func explain(_ code: Any?, _ msg: String?) -> String {
        let c = Brain.text(code)
        switch c {
        case "1010": return "A chave do Smart Life expirou ou é inválida. Gere uma nova."
        case "10010": return "A chave do Smart Life não está ligada a nenhuma conta."
        case "429": return "Muitos pedidos ao Smart Life. Tente daqui a pouco."
        case "40000901": return "Esse aparelho não existe mais no Smart Life."
        default: return "Smart Life respondeu: \(msg ?? "erro") (\(c))"
        }
    }

    private func call(_ method: String, _ path: String, body: [String: Any]? = nil, retry: Bool = true,
                      done: @escaping (Outcome) -> Void) {
        guard let base = baseURL, let url = URL(string: base + path) else {
            done(.fail("Cole uma chave do Smart Life válida (começa com sk-)."))
            return
        }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        if let b = body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: b)
        }
        session.dataTask(with: r) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any]
            let outcome: Outcome
            var again = false
            if let e = error {
                outcome = .fail("Sem conexão com o Smart Life: \(e.localizedDescription)")
            } else if let j = json, (j["success"] as? Bool) == true {
                outcome = .ok(j["result"])
            } else if code == 429 || code >= 500 || Brain.text(json?["code"]) == "429" {
                outcome = .fail(SmartLife.explain(json?["code"] ?? code, json?["msg"] as? String))
                again = retry
            } else {
                outcome = .fail(SmartLife.explain(json?["code"] ?? code, json?["msg"] as? String))
            }
            if case .fail(let why) = outcome, !again { Diag.log("Smart Life \(path.prefix(60)): \(why)") }
            DispatchQueue.main.async {
                if again {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        self?.call(method, path, body: body, retry: false, done: done)
                    }
                } else {
                    done(outcome)
                }
            }
        }.resume()
    }

    // MARK: Buscar aparelhos

    /// Busca casas, cômodos, aparelhos, funções e estado atual.
    func sync(_ done: ((String) -> Void)? = nil) {
        guard ready else {
            status = "Cole a chave do Smart Life (começa com sk-)."
            done?(status)
            return
        }
        guard !syncing else { return }
        syncing = true
        status = "Conectando ao Smart Life…"
        call("GET", "/v1.0/end-user/homes/all") { [weak self] out in
            guard let self = self else { return }
            switch out {
            case .fail(let msg):
                self.finishSync(msg, done)
            case .ok(let result):
                let homes = (result as? [String: Any])?["homes"] as? [[String: Any]] ?? []
                let bag = SLBag()
                bag.pending = homes.count * 2
                if homes.isEmpty {
                    self.fetchAllDevices(bag, done)
                    return
                }
                for h in homes {
                    let hid = Brain.text(h["home_id"])
                    self.call("GET", "/v1.0/end-user/homes/\(hid)/rooms") { out in
                        if case .ok(let r) = out {
                            for room in (r as? [String: Any])?["rooms"] as? [[String: Any]] ?? [] {
                                bag.rooms[Brain.text(room["room_id"])] = (room["name"] as? String) ?? ""
                            }
                        }
                        bag.pending -= 1
                        if bag.pending == 0 { self.gotDevices(bag, done) }
                    }
                    self.call("GET", "/v1.0/end-user/homes/\(hid)/devices") { out in
                        switch out {
                        case .ok(let r): bag.found += (r as? [String: Any])?["devices"] as? [[String: Any]] ?? []
                        case .fail(let m): bag.errors.append(m)
                        }
                        bag.pending -= 1
                        if bag.pending == 0 { self.gotDevices(bag, done) }
                    }
                }
            }
        }
    }

    private func fetchAllDevices(_ bag: SLBag, _ done: ((String) -> Void)?) {
        call("GET", "/v1.0/end-user/devices/all") { [weak self] out in
            guard let self = self else { return }
            switch out {
            case .ok(let r):
                bag.found = (r as? [String: Any])?["devices"] as? [[String: Any]] ?? []
                self.gotDevices(bag, done)
            case .fail(let m):
                self.finishSync(m, done)
            }
        }
    }

    private func gotDevices(_ bag: SLBag, _ done: ((String) -> Void)?) {
        if bag.found.isEmpty && !bag.errors.isEmpty {
            fetchAllDevices(SLBag(), done)
            return
        }
        var seen = Set<String>()
        var list: [SLDevice] = []
        for d in bag.found {
            let id = Brain.text(d["device_id"])
            guard !id.isEmpty, !seen.contains(id) else { continue }
            seen.insert(id)
            let room = bag.rooms[Brain.text(d["room_id"])] ?? ""
            var dev = SLDevice(id: id, alias: "", name: (d["name"] as? String) ?? "Aparelho",
                               category: (d["category"] as? String) ?? "", online: (d["online"] as? Bool) ?? true, room: room)
            if let old = devices.first(where: { $0.id == id }) {
                dev.props = old.props
                dev.state = old.state
            }
            list.append(dev)
        }
        list.sort { ($0.room, $0.name) < ($1.room, $1.name) }
        for i in list.indices { list[i].alias = "d\(i + 1)" }
        devices = list
        save()
        guard !list.isEmpty else {
            finishSync("Conectei, mas não achei aparelhos nessa conta do Smart Life.", done)
            return
        }
        status = "Lendo as funções de \(list.count) aparelhos…"
        let bag2 = SLBag()
        bag2.pending = list.count * 2
        let check: () -> Void = { [weak self] in
            bag2.pending -= 1
            if bag2.pending == 0 {
                self?.save()
                self?.finishSync("Pronto! Achei \(list.count) \(list.count == 1 ? "aparelho" : "aparelhos") no Smart Life.", done)
            }
        }
        for dev in list {
            loadModel(dev.id) { _ in check() }
            refreshState(dev.id) { check() }
        }
    }

    private func finishSync(_ msg: String, _ done: ((String) -> Void)?) {
        syncing = false
        status = msg
        if msg.hasPrefix("Pronto") {
            lastSync = Date()
            lastStates = Date()
        }
        done?(msg)
    }

    /// Lê as funções (modelo) de um aparelho.
    func loadModel(_ id: String, _ done: @escaping (Bool) -> Void) {
        call("GET", "/v1.0/end-user/devices/\(id)/model") { [weak self] out in
            guard let self = self else { return }
            guard case .ok(let r) = out,
                  let str = (r as? [String: Any])?["model"] as? String,
                  let model = (try? JSONSerialization.jsonObject(with: Data(str.utf8))) as? [String: Any] else {
                done(false)
                return
            }
            var props: [SLProperty] = []
            for svc in model["services"] as? [[String: Any]] ?? [] {
                for p in svc["properties"] as? [[String: Any]] ?? [] {
                    if let prop = SLProperty(json: p) { props.append(prop) }
                }
            }
            if let i = self.devices.firstIndex(where: { $0.id == id }) {
                self.devices[i].props = props
            }
            done(!props.isEmpty)
        }
    }

    /// Lê o estado atual (ligado, brilho...) de um aparelho.
    func refreshState(_ id: String, _ done: @escaping () -> Void) {
        call("GET", "/v1.0/end-user/devices/\(id)/detail") { [weak self] out in
            guard let self = self else { return }
            if case .ok(let r) = out, let d = r as? [String: Any], let i = self.devices.firstIndex(where: { $0.id == id }) {
                if let p = d["properties"] as? [String: Any] { self.devices[i].state = p }
                if let o = d["online"] as? Bool { self.devices[i].online = o }
                if let n = d["name"] as? String, !n.isEmpty { self.devices[i].name = n }
            }
            done()
        }
    }

    /// Atualiza o estado de alguns aparelhos (ou de todos) com limite de tempo.
    func refreshStates(_ ids: [String]? = nil, timeout: TimeInterval = 3, _ done: @escaping () -> Void) {
        let list = ids ?? devices.map { $0.id }
        guard ready, !list.isEmpty, list.count <= 25 else {
            done()
            return
        }
        if ids == nil && Date().timeIntervalSince(lastStates) < 20 {
            done()
            return
        }
        let once = OnceFlag()
        let bag = SLBag()
        bag.pending = list.count
        for id in list {
            refreshState(id) { [weak self] in
                bag.pending -= 1
                if bag.pending == 0 {
                    if ids == nil { self?.lastStates = Date() }
                    self?.save()
                    if once.take() { done() }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
            if once.take() { done() }
        }
    }

    // MARK: Controlar

    /// Confere e ajusta os valores pedidos às faixas do aparelho.
    func prepare(_ dev: SLDevice, _ raw: [String: Any]) -> (values: [String: Any], problems: [String]) {
        var out: [String: Any] = [:]
        var problems: [String] = []
        for (code, v) in raw {
            guard let p = dev.props.first(where: { $0.code == code }) ?? dev.props.first(where: { $0.code.lowercased() == code.lowercased() }) else {
                if dev.props.isEmpty { out[code] = v } else { problems.append("\(dev.name) não tem a função \(code)") }
                continue
            }
            guard p.writable else {
                problems.append("a função \(p.name) de \(dev.name) é só de leitura")
                continue
            }
            switch p.type {
            case "bool":
                if let b = v as? Bool {
                    out[p.code] = b
                } else {
                    let s = SmartLife.norm(Brain.text(v))
                    out[p.code] = ["true", "1", "on", "ligar", "ligado", "sim"].contains(s)
                }
            case "value":
                var x: Double
                if let n = v as? NSNumber { x = n.doubleValue } else if let d = Double(Brain.text(v)) { x = d } else {
                    problems.append("valor inválido para \(p.name)")
                    continue
                }
                if let mn = p.min { x = Swift.max(mn, x) }
                if let mx = p.max { x = Swift.min(mx, x) }
                let st = (p.step ?? 1) > 0 ? (p.step ?? 1) : 1
                let base = p.min ?? 0
                x = base + ((x - base) / st).rounded() * st
                out[p.code] = Int(x.rounded())
            case "enum":
                let s = Brain.text(v)
                if let m = p.range.first(where: { $0.lowercased() == s.lowercased() }) {
                    out[p.code] = m
                } else {
                    problems.append("\(p.name) aceita só: \(p.range.joined(separator: ", "))")
                }
            default:
                if let obj = v as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: obj),
                   let s = String(data: data, encoding: .utf8) {
                    out[p.code] = s
                } else {
                    out[p.code] = Brain.text(v)
                }
            }
        }
        return (out, problems)
    }

    /// Envia comandos para um aparelho. done(ok, mensagem de erro).
    func set(_ id: String, _ values: [String: Any], _ done: @escaping (Bool, String) -> Void) {
        guard !values.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: values),
              let text = String(data: data, encoding: .utf8) else {
            done(false, "nada para enviar")
            return
        }
        call("POST", "/v1.0/end-user/devices/\(id)/shadow/properties/issue", body: ["properties": text]) { [weak self] out in
            switch out {
            case .ok:
                if let self = self, let i = self.devices.firstIndex(where: { $0.id == id }) {
                    for (k, v) in values { self.devices[i].state[k] = v }
                    self.save()
                }
                done(true, "")
            case .fail(let m):
                done(false, m)
            }
        }
    }

    /// Liga ou desliga (carrega as funções antes, se precisar).
    func power(_ dev: SLDevice, on: Bool, _ done: @escaping (Bool, String) -> Void) {
        let go: (SLDevice) -> Void = { [weak self] d in
            guard let code = d.switchCode else {
                done(false, "\(d.name) não tem botão de liga e desliga")
                return
            }
            self?.set(d.id, [code: on], done)
        }
        if dev.props.isEmpty {
            loadModel(dev.id) { [weak self] _ in
                go(self?.devices.first(where: { $0.id == dev.id }) ?? dev)
            }
        } else {
            go(dev)
        }
    }

    /// Notificação no app Smart Life (para o próprio dono da conta).
    func push(_ subject: String, _ content: String) {
        call("POST", "/v1.0/end-user/services/push/self-send", body: ["subject": subject, "content": content]) { _ in }
    }

    func device(_ ref: String) -> SLDevice? {
        let r = ref.trimmingCharacters(in: .whitespaces)
        if let d = devices.first(where: { $0.alias.lowercased() == r.lowercased() || $0.id == r }) { return d }
        let n = SmartLife.norm(r)
        return devices.first { SmartLife.norm($0.name) == n } ?? devices.first { SmartLife.norm($0.name).contains(n) && !n.isEmpty }
    }

    // MARK: Entender a frase

    private static let stopWords: Set<String> = ["a", "o", "as", "os", "da", "do", "das", "dos", "de", "na", "no", "nas", "nos",
                                                 "em", "e", "pra", "pro", "para", "por", "favor", "minha", "meu", "minhas", "meus",
                                                 "looi", "ai", "la", "aqui", "agora", "ja", "um", "uma", "tambem"]

    static func words(_ s: String) -> [String] {
        norm(s).split(separator: " ").map(String.init).filter { !stopWords.contains($0) }
    }

    /// Acha os aparelhos citados na frase (nome, ou cômodo + tipo).
    func match(_ text: String) -> [SLDevice] {
        let t = Set(SmartLife.words(text))
        guard !t.isEmpty else { return [] }
        let all = t.contains("todas") || t.contains("todos") || t.contains("tudo")
        if all {
            let rooms = devices.filter { d in
                let rw = SmartLife.words(d.room)
                return !rw.isEmpty && rw.allSatisfy { t.contains($0) }
            }
            let pool = rooms.isEmpty ? devices : rooms
            let kinds = pool.filter { d in d.kindWords.contains { t.contains($0) } }
            if !kinds.isEmpty { return kinds }
            if t.contains("luzes") || t.contains("lampadas") { return pool.filter { $0.isLight } }
        }
        // 1) Nome completo do aparelho na frase.
        var best: [SLDevice] = []
        var bestScore = 0
        for d in devices {
            let nw = SmartLife.words(d.name)
            guard !nw.isEmpty, nw.allSatisfy({ t.contains($0) }) else { continue }
            if nw.count > bestScore {
                bestScore = nw.count
                best = [d]
            } else if nw.count == bestScore {
                best.append(d)
            }
        }
        if !best.isEmpty { return best }
        // 2) Cômodo + tipo ("luz da sala").
        let byRoomKind = devices.filter { d in
            let rw = SmartLife.words(d.room)
            return !rw.isEmpty && rw.allSatisfy { t.contains($0) } && d.kindWords.contains { t.contains($0) }
        }
        if !byRoomKind.isEmpty { return byRoomKind }
        // 3) Só o tipo, se houver um único aparelho desse tipo ("liga o ventilador").
        let byKind = devices.filter { d in d.kindWords.contains { t.contains($0) } }
        return byKind.count == 1 ? byKind : []
    }

    /// Resumo para a IA: aparelhos, estado e funções.
    var promptSummary: String {
        guard ready, !devices.isEmpty else { return "" }
        var lines: [String] = []
        for d in devices.prefix(30) {
            var line = "- \(d.alias) \"\(d.name)\" [\(d.room.isEmpty ? "sem cômodo" : d.room), \(d.kindLabel), \(d.online ? "online" : "OFFLINE")]"
            let writable = d.props.filter { $0.writable }.prefix(8)
            let codes = Set(writable.map { $0.code })
            let now = d.state
                .filter { (codes.isEmpty || codes.contains($0.key)) && "\($0.value)".count <= 40 }
                .sorted { $0.key < $1.key }
                .prefix(8)
                .map { "\($0.key)=\($0.value)" }
            if !now.isEmpty { line += " agora: " + now.joined(separator: " ") }
            if !writable.isEmpty {
                line += " | controles: " + writable.map { "\($0.code)(\($0.spec))" }.joined(separator: ", ")
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
