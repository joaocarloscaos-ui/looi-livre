import Foundation
import Combine

/// O robô como bichinho virtual: energia (fome de energia), felicidade e nível.
final class Pet: ObservableObject {
    @Published private(set) var energy: Double = 80
    @Published private(set) var happiness: Double = 80
    @Published private(set) var xp: Int = 0

    private let d = UserDefaults.standard

    init() {
        if d.object(forKey: "pet.energy") != nil {
            energy = d.double(forKey: "pet.energy")
            happiness = d.double(forKey: "pet.happiness")
            xp = d.integer(forKey: "pet.xp")
        }
        // Enquanto o app estava fechado, ele "descansou", mas sentiu um pouco de saudade.
        if let last = d.object(forKey: "pet.saved") as? Date {
            let hours = min(24, max(0, Date().timeIntervalSince(last) / 3600))
            happiness = max(30, happiness - hours * 2)
            energy = min(100, energy + hours * 3)
        }
        save()
    }

    private func save() {
        d.set(energy, forKey: "pet.energy")
        d.set(happiness, forKey: "pet.happiness")
        d.set(xp, forKey: "pet.xp")
        d.set(Date(), forKey: "pet.saved")
    }

    var level: Int { 1 + xp / 100 }
    var xpInLevel: Int { xp % 100 }

    /// Passa um minuto de vida.
    func tick(awake: Bool, charging: Bool) {
        if charging {
            energy = min(100, energy + 2)
        } else if awake {
            energy = max(0, energy - 1.0 / 6.0)
        } else {
            energy = min(100, energy + 1.0 / 3.0)
        }
        happiness = max(0, happiness - 1.0 / 8.0)
        save()
    }

    /// Ganha experiência. Devolve true se subiu de nível.
    @discardableResult
    func gain(_ points: Int) -> Bool {
        let before = level
        xp += max(0, points)
        save()
        return level > before
    }

    func feed() {
        energy = min(100, energy + 35)
        happiness = min(100, happiness + 5)
        save()
    }

    func cheer(_ amount: Double) {
        happiness = min(100, happiness + amount)
        save()
    }

    var hungry: Bool { energy < 20 }
    var lonely: Bool { happiness < 20 }

    var moodText: String {
        if energy < 20 { return "com muita fome de energia" }
        if happiness < 20 { return "carente, querendo atenção" }
        if energy < 45 { return "um pouco cansado" }
        if happiness > 75 && energy > 60 { return "muito feliz e animado" }
        return "bem"
    }

    var summary: String {
        "energia \(Int(energy))%, felicidade \(Int(happiness))%, nível \(level), \(moodText)"
    }
}
