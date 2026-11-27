import Foundation
import Combine
import UserNotifications

/// Um lembrete ou timer.
struct Reminder: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var date: Date
    var isTimer: Bool
    /// Despertador (toca alarme até alguém tocar na tela).
    var isAlarm: Bool? = nil

    var alarm: Bool { isAlarm ?? false }
}

/// Guarda lembretes e timers, agenda avisos do iPhone e diz quais já venceram.
final class Reminders: ObservableObject {
    @Published private(set) var items: [Reminder] = []
    private let key = "looi.reminders"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([Reminder].self, from: data) {
            items = list.sorted { $0.date < $1.date }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func add(text: String, date: Date, isTimer: Bool, isAlarm: Bool = false) {
        let r = Reminder(text: text, date: date, isTimer: isTimer, isAlarm: isAlarm ? true : nil)
        var list = items
        list.append(r)
        items = list.sorted { $0.date < $1.date }
        save()
        Reminders.requestPermission()

        let content = UNMutableNotificationContent()
        content.title = isAlarm ? "Despertador do Looi" : (isTimer ? "Timer do Looi" : "Lembrete do Looi")
        content.body = text
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        let request = UNNotificationRequest(identifier: r.id.uuidString, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        save()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    }

    func removeAll() {
        let ids = items.map { $0.id.uuidString }
        items = []
        save()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// Tira da lista e devolve o primeiro que já venceu.
    func popDue(now: Date = Date()) -> Reminder? {
        guard let first = items.first, first.date <= now else { return nil }
        remove(first.id)
        return first
    }

    var nextTimer: Reminder? { items.first { $0.isTimer } }

    var summary: String {
        if items.isEmpty { return "nenhum" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "dd/MM HH:mm"
        return items.prefix(8).map { "\($0.alarm ? "despertador" : ($0.isTimer ? "timer" : "lembrete")) \"\($0.text)\" às \(f.string(from: $0.date))" }
            .joined(separator: "; ")
    }

    /// Lê datas como "2026-11-27T15:00:00" ou "2026-11-27 15:00" no fuso do iPhone.
    static func parseDate(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let formats = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm",
                       "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        for fmt in formats {
            f.dateFormat = fmt
            if let d = f.date(from: t) { return d }
        }
        return nil
    }

    static func countdown(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func durationText(_ seconds: Int) -> String {
        if seconds % 3600 == 0 && seconds >= 3600 { return seconds == 3600 ? "1 hora" : "\(seconds / 3600) horas" }
        if seconds % 60 == 0 && seconds >= 60 { return seconds == 60 ? "1 minuto" : "\(seconds / 60) minutos" }
        return "\(seconds) segundos"
    }
}

/// Casa inteligente: roda atalhos do app Atalhos (que podem controlar SmartLife, Casa da Apple etc.).
enum HomeShortcuts {
    static func url(for name: String) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let enc = name.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        let back = "looilivre%3A%2F%2Fvoltar"
        return URL(string: "shortcuts://x-callback-url/run-shortcut?name=\(enc)&x-success=\(back)&x-error=\(back)&x-cancel=\(back)")
    }

    /// Procura, no texto falado, o nome de algum atalho cadastrado.
    static func match(_ text: String, in names: [String]) -> String? {
        let t = WakeWord.normalize(text)
        return names
            .filter { !WakeWord.normalize($0).isEmpty }
            .sorted { $0.count > $1.count }
            .first { t.contains(WakeWord.normalize($0)) }
    }
}
