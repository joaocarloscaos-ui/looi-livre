import Foundation
import Combine
import EventKit

/// Agenda e Lembretes do próprio iPhone (EventKit).
final class Agenda {
    private let store = EKEventStore()
    /// Próximos compromissos (carregados de tempos em tempos).
    private(set) var upcoming: [EKEvent] = []
    private(set) var lastRefresh = Date.distantPast

    var eventsOK: Bool {
        let st = EKEventStore.authorizationStatus(for: .event)
        if #available(iOS 17.0, *) { return st == .fullAccess }
        return st == .authorized
    }

    var remindersOK: Bool {
        let st = EKEventStore.authorizationStatus(for: .reminder)
        if #available(iOS 17.0, *) { return st == .fullAccess }
        return st == .authorized
    }

    var eventsAsked: Bool { EKEventStore.authorizationStatus(for: .event) != .notDetermined }
    var remindersAsked: Bool { EKEventStore.authorizationStatus(for: .reminder) != .notDetermined }

    func requestEvents(_ done: @escaping (Bool) -> Void) {
        if eventsOK {
            done(true)
            return
        }
        if #available(iOS 17.0, *) {
            store.requestFullAccessToEvents { ok, _ in
                DispatchQueue.main.async { done(ok) }
            }
        } else {
            store.requestAccess(to: .event) { ok, _ in
                DispatchQueue.main.async { done(ok) }
            }
        }
    }

    func requestReminders(_ done: @escaping (Bool) -> Void) {
        if remindersOK {
            done(true)
            return
        }
        if #available(iOS 17.0, *) {
            store.requestFullAccessToReminders { ok, _ in
                DispatchQueue.main.async { done(ok) }
            }
        } else {
            store.requestAccess(to: .reminder) { ok, _ in
                DispatchQueue.main.async { done(ok) }
            }
        }
    }

    /// Recarrega os compromissos das próximas 48 horas.
    func refresh() {
        guard eventsOK else { return }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Date().addingTimeInterval(48 * 3600)
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        upcoming = store.events(matching: pred).sorted { $0.startDate < $1.startDate }
        lastRefresh = Date()
    }

    private func describe(_ e: EKEvent, withDay: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = withDay ? "EEEE HH:mm" : "HH:mm"
        let title = (e.title ?? "compromisso").trimmingCharacters(in: .whitespaces)
        if e.isAllDay {
            let d = DateFormatter()
            d.locale = Locale(identifier: "pt_BR")
            d.dateFormat = "EEEE"
            return withDay ? "\(title) (dia inteiro, \(d.string(from: e.startDate)))" : "\(title) (dia inteiro)"
        }
        var s = "\(f.string(from: e.startDate)) \(title)"
        if let loc = e.location, !loc.isEmpty { s += " em \(loc)" }
        return s
    }

    private func events(on day: Date) -> [EKEvent] {
        upcoming.filter { Calendar.current.isDate($0.startDate, inSameDayAs: day) || ($0.isAllDay && $0.startDate <= day && $0.endDate > day) }
    }

    /// Resumo para a IA.
    var summary: String {
        guard eventsOK else { return "sem acesso à agenda (a pessoa pode liberar em Ajustes > Looi Livre)" }
        if upcoming.isEmpty { return "nenhum compromisso nos próximos 2 dias" }
        return upcoming.prefix(12).map { describe($0, withDay: true) }.joined(separator: "; ")
    }

    func todayText() -> String {
        let list = events(on: Date()).filter { $0.isAllDay || $0.endDate > Date() }
        if list.isEmpty { return "" }
        return list.map { describe($0, withDay: false) }.joined(separator: "; ")
    }

    func tomorrowText() -> String {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        let list = events(on: tomorrow)
        if list.isEmpty { return "" }
        return list.map { describe($0, withDay: false) }.joined(separator: "; ")
    }

    /// Cria um compromisso na agenda padrão, com aviso 15 minutos antes.
    func addEvent(title: String, start: Date, end: Date?, done: @escaping (Bool) -> Void) {
        requestEvents { [weak self] ok in
            guard ok, let self = self, let cal = self.store.defaultCalendarForNewEvents else {
                done(false)
                return
            }
            let e = EKEvent(eventStore: self.store)
            e.title = title
            e.startDate = start
            let fin = end ?? start.addingTimeInterval(3600)
            e.endDate = fin > start ? fin : start.addingTimeInterval(3600)
            e.calendar = cal
            e.addAlarm(EKAlarm(relativeOffset: -15 * 60))
            do {
                try self.store.save(e, span: .thisEvent, commit: true)
                self.refresh()
                done(true)
            } catch {
                done(false)
            }
        }
    }

    // MARK: Listas no app Lembretes

    static func reminderListTitle(_ list: String) -> String {
        "Looi - " + list.prefix(1).uppercased() + list.dropFirst()
    }

    private func calendar(for list: String, create: Bool) -> EKCalendar? {
        let title = Agenda.reminderListTitle(list)
        if let c = store.calendars(for: .reminder).first(where: { $0.title == title }) { return c }
        guard create else { return nil }
        let c = EKCalendar(for: .reminder, eventStore: store)
        c.title = title
        guard let source = store.defaultCalendarForNewReminders()?.source
                ?? store.sources.first(where: { $0.sourceType == .local }) else { return nil }
        c.source = source
        do {
            try store.saveCalendar(c, commit: true)
            return c
        } catch {
            return nil
        }
    }

    func pushAdd(list: String, items: [String]) {
        guard remindersOK, let cal = calendar(for: list, create: true) else { return }
        for item in items {
            let r = EKReminder(eventStore: store)
            r.title = item
            r.calendar = cal
            try? store.save(r, commit: false)
        }
        try? store.commit()
    }

    /// Marca como concluídos os itens com esses nomes (ou todos, se items for nil).
    func pushComplete(list: String, items: [String]?) {
        guard remindersOK, let cal = calendar(for: list, create: false) else { return }
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [cal])
        let wanted = items?.map { Lists.norm($0) }
        store.fetchReminders(matching: pred) { [weak self] found in
            guard let self = self else { return }
            DispatchQueue.main.async {
                for r in found ?? [] {
                    let t = Lists.norm(r.title ?? "")
                    if wanted == nil || wanted!.contains(where: { t == $0 || t.contains($0) }) {
                        r.isCompleted = true
                        try? self.store.save(r, commit: false)
                    }
                }
                try? self.store.commit()
            }
        }
    }

    /// Lê os itens pendentes de uma lista do Looi no app Lembretes.
    func pull(list: String, done: @escaping ([String]?) -> Void) {
        guard remindersOK, let cal = calendar(for: list, create: false) else {
            done(nil)
            return
        }
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [cal])
        store.fetchReminders(matching: pred) { found in
            let titles = (found ?? []).compactMap { $0.title }.filter { !$0.isEmpty }
            DispatchQueue.main.async { done(titles) }
        }
    }
}

/// Listas faladas (compras, tarefas...). Ficam no app e, se permitido, no app Lembretes do iPhone.
final class Lists: ObservableObject {
    @Published private(set) var lists: [String: [String]] = [:]
    private let key = "looi.lists"

    init() {
        if let d = UserDefaults.standard.dictionary(forKey: key) as? [String: [String]] {
            lists = d
        }
    }

    private func save() {
        UserDefaults.standard.set(lists, forKey: key)
    }

    static func norm(_ s: String) -> String {
        s.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// "lista de compras" → "compras"; "mercado" → "compras".
    static func name(_ raw: String) -> String {
        var n = norm(raw)
        for prefix in ["lista de ", "lista do ", "lista da ", "lista "] where n.hasPrefix(prefix) {
            n = String(n.dropFirst(prefix.count))
        }
        if n.isEmpty || n.contains("compra") || n.contains("mercado") { return "compras" }
        if n.contains("tarefa") || n.contains("fazer") || n.contains("afazer") { return "tarefas" }
        return n
    }

    var names: [String] { lists.keys.sorted() }

    func add(_ items: [String], to list: String) -> [String] {
        let l = Lists.name(list)
        var cur = lists[l] ?? []
        var added: [String] = []
        for raw in items {
            let item = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !item.isEmpty, !cur.contains(where: { Lists.norm($0) == Lists.norm(item) }) else { continue }
            cur.append(item)
            added.append(item)
        }
        lists[l] = cur
        save()
        return added
    }

    func remove(_ items: [String], from list: String) {
        let l = Lists.name(list)
        let wanted = items.map { Lists.norm($0) }
        lists[l] = (lists[l] ?? []).filter { item in
            let n = Lists.norm(item)
            return !wanted.contains(where: { n == $0 || n.contains($0) })
        }
        save()
    }

    func clear(_ list: String) {
        lists[Lists.name(list)] = []
        save()
    }

    func delete(_ list: String) {
        lists[list] = nil
        save()
    }

    func replace(_ list: String, with items: [String]) {
        lists[list] = items
        save()
    }

    var summary: String {
        let parts = names.compactMap { n -> String? in
            let items = lists[n] ?? []
            return "\(n): \(items.isEmpty ? "vazia" : items.joined(separator: ", "))"
        }
        return parts.isEmpty ? "nenhuma lista ainda" : parts.joined(separator: "; ")
    }
}
