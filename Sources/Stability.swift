import Foundation

// MARK: - 4.0: relatório de problemas e controle da cota grátis do Google

/// Guarda os últimos problemas para o relatório (sem nenhuma chave).
enum Diag {
    private static let lock = NSLock()
    private static var lines: [String] = UserDefaults.standard.stringArray(forKey: "diag.lines") ?? []

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "dd/MM HH:mm:ss"
        return f
    }()

    private static let short: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func time(_ d: Date) -> String { clock.string(from: d) }
    static func hour(_ d: Date) -> String { short.string(from: d) }

    static func log(_ text: String) {
        let one = redact(text).replacingOccurrences(of: "\n", with: " ")
        let line = time(Date()) + "  " + String(one.prefix(260))
        lock.lock()
        lines.append(line)
        if lines.count > 150 { lines.removeFirst(lines.count - 150) }
        let copy = lines
        lock.unlock()
        UserDefaults.standard.set(copy, forKey: "diag.lines")
    }

    static var recent: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }

    static func clear() {
        lock.lock()
        lines = []
        lock.unlock()
        UserDefaults.standard.set([String](), forKey: "diag.lines")
    }

    /// Tira chaves e tokens de qualquer texto.
    static func redact(_ s: String) -> String {
        var out = s
        let patterns = [
            "AIza[0-9A-Za-z_\\-]{10,}",
            "sk-[0-9A-Za-z_\\-]{8,}",
            "[0-9]{6,}:[0-9A-Za-z_\\-]{20,}",
            "key=[^&\\s\"]+",
            "Bearer [^\\s\"]+"
        ]
        for p in patterns {
            out = out.replacingOccurrences(of: p, with: "•••", options: .regularExpression)
        }
        return out
    }
}

/// Cota grátis do Google: conta os pedidos do dia e pausa o modelo que estourou
/// (o app passa sozinho para outro modelo, sem erro na sua cara).
final class Quota {
    static let shared = Quota()
    private let d = UserDefaults.standard
    private let lock = NSLock()

    /// Modelos de texto grátis que aguentam muitos pedidos por dia (500 cada, na conta grátis).
    static let workhorses = ["gemini-3.5-flash-lite", "gemini-3.1-flash-lite"]
    /// Modelo mais esperto (na conta grátis, só 20 pedidos por dia).
    static let smart = "gemini-3.8-flash"
    /// Quantos pedidos por dia o modo automático gasta com o modelo esperto.
    static let smartBudget = 16

    private static var pacific: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        return cal
    }

    /// Dia do Google: a cota diária zera à meia-noite do horário do Pacífico.
    static var googleDay: String {
        let c = pacific.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static var nextReset: Date {
        let cal = pacific
        let start = cal.startOfDay(for: Date())
        return cal.date(byAdding: .day, value: 1, to: start) ?? Date().addingTimeInterval(86_400)
    }

    func count(_ name: String) -> Int {
        d.integer(forKey: "q.\(Quota.googleDay).\(name)")
    }

    func used(_ name: String) {
        lock.lock()
        defer { lock.unlock() }
        let day = Quota.googleDay
        let k = "q.\(day).\(name)"
        d.set(d.integer(forKey: k) + 1, forKey: k)
        var list = d.stringArray(forKey: "q.names.\(day)") ?? []
        if !list.contains(name) {
            list.append(name)
            d.set(list, forKey: "q.names.\(day)")
        }
    }

    /// Uso de hoje, para o relatório.
    var todayUsage: String {
        let names = d.stringArray(forKey: "q.names.\(Quota.googleDay)") ?? []
        if names.isEmpty { return "nenhum pedido ainda" }
        return names.map { "\($0): \(count($0))" }.joined(separator: ", ")
    }

    func blockedUntil(_ model: String) -> Date? {
        let t = d.double(forKey: "qb.\(model)")
        guard t > Date().timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    func isBlocked(_ model: String) -> Bool { blockedUntil(model) != nil }

    func block(_ model: String, until: Date, reason: String) {
        d.set(until.timeIntervalSince1970, forKey: "qb.\(model)")
        d.set(reason, forKey: "qbr.\(model)")
        var list = d.stringArray(forKey: "qb.models") ?? []
        if !list.contains(model) {
            list.append(model)
            d.set(list, forKey: "qb.models")
        }
        Diag.log("Pausei \(model) até \(Diag.time(until)): \(reason)")
    }

    func unblockAll() {
        for m in d.stringArray(forKey: "qb.models") ?? [] {
            d.removeObject(forKey: "qb.\(m)")
        }
    }

    /// Modelos pausados agora, para o relatório.
    var pausedSummary: String {
        let list = (d.stringArray(forKey: "qb.models") ?? []).compactMap { m -> String? in
            guard let until = blockedUntil(m) else { return nil }
            return "\(m) até \(Diag.hour(until)) (\(d.string(forKey: "qbr.\(m)") ?? ""))"
        }
        return list.isEmpty ? "nenhum" : list.joined(separator: "; ")
    }

    /// Hora (no relógio do iPhone) em que a cota grátis do dia volta.
    static var resetHour: String { Diag.hour(nextReset) }

    enum Verdict {
        case tryNext      // problema deste modelo: tenta o próximo
        case badKey       // a chave está errada: nenhum modelo vai funcionar
        case giveUp       // erro do pedido em si
    }

    /// Lê o erro do Google, pausa o modelo se for o caso e diz o que fazer.
    @discardableResult
    func handle(model: String, code: Int, body: String) -> Verdict {
        let low = body.lowercased()
        if low.contains("api key not valid") || low.contains("api_key_invalid") || low.contains("invalid api key")
            || code == 401 {
            return .badKey
        }
        switch code {
        case 429:
            if low.contains("perday") || low.contains("per_day") || low.contains("per day") || low.contains("daily") {
                block(model, until: Quota.nextReset, reason: "cota grátis do dia acabou")
            } else {
                block(model, until: Date().addingTimeInterval(Quota.retryDelay(low) ?? 60), reason: "muitos pedidos por minuto")
            }
            return .tryNext
        case 404:
            block(model, until: Date().addingTimeInterval(3 * 86_400), reason: "modelo não encontrado")
            return .tryNext
        case 403:
            block(model, until: Date().addingTimeInterval(6 * 3600), reason: "sem permissão para este modelo")
            return .tryNext
        case 400:
            if low.contains("not found") || low.contains("not supported") || low.contains("free tier")
                || low.contains("billing") || low.contains("deprecated") {
                block(model, until: Date().addingTimeInterval(6 * 3600), reason: "modelo recusou o pedido")
                return .tryNext
            }
            return .giveUp
        case 500, 502, 503, 504:
            block(model, until: Date().addingTimeInterval(45), reason: "servidor ocupado")
            return .tryNext
        default:
            return code >= 500 ? .tryNext : .giveUp
        }
    }

    /// "Please retry in 41.5s" / "retryDelay": "41s"
    static func retryDelay(_ low: String) -> TimeInterval? {
        for p in ["retry in ([0-9]+(\\.[0-9]+)?)s", "retrydelay\"\\s*:\\s*\"([0-9]+(\\.[0-9]+)?)s"] {
            if let r = low.range(of: p, options: .regularExpression) {
                let digits = low[r].filter { "0123456789.".contains($0) }
                if let v = Double(digits) { return min(3600, max(10, v + 2)) }
            }
        }
        return nil
    }

    /// Ordem dos modelos de texto: o escolhido primeiro, depois os de reserva; pausados ficam de fora.
    func chain(first: String) -> [String] {
        var list: [String] = []
        for m in [first] + Quota.workhorses where !m.isEmpty && !list.contains(m) {
            list.append(m)
        }
        return list.filter { !isBlocked($0) }
    }
}
