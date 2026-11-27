import SwiftUI
import Combine

// MARK: - Pedra, papel e tesoura (com a mão na câmera)

enum RPSMove: CaseIterable {
    case rock, paper, scissors

    var emoji: String {
        switch self {
        case .rock: return "✊"
        case .paper: return "✋"
        case .scissors: return "✌️"
        }
    }

    var name: String {
        switch self {
        case .rock: return "pedra"
        case .paper: return "papel"
        case .scissors: return "tesoura"
        }
    }

    func beats(_ o: RPSMove) -> Bool {
        (self == .rock && o == .scissors) || (self == .paper && o == .rock) || (self == .scissors && o == .paper)
    }

    static func from(_ s: HandShape) -> RPSMove? {
        switch s {
        case .open: return .paper
        case .fist, .thumbsUp: return .rock
        case .scissors: return .scissors
        case .ok, .other: return nil
        }
    }
}

enum RPSEvent {
    case countdown(Int)
    case go
    case noHand
    case round(String)
    case over(playerWon: Bool, text: String)
}

final class RPSGame: ObservableObject {
    @Published private(set) var playerScore = 0
    @Published private(set) var robotScore = 0
    @Published private(set) var count: Int?
    @Published private(set) var playerMove: RPSMove?
    @Published private(set) var robotMove: RPSMove?
    @Published private(set) var message = "Melhor de três! Mostre a mão para a câmera."
    @Published private(set) var live: HandShape?
    @Published private(set) var finished = false

    var onEvent: ((RPSEvent) -> Void)?

    private var seen: [(date: Date, shape: HandShape)] = []
    private var generation = 0
    private var misses = 0
    private var rounds = 0

    func start() {
        schedule(3.0) { [weak self] in self?.countdown(3) }
    }

    func stop() {
        generation += 1
    }

    func see(_ s: HandShape?) {
        live = s
        let now = Date()
        if let s = s { seen.append((date: now, shape: s)) }
        seen = seen.filter { now.timeIntervalSince($0.date) < 3 }
    }

    private func schedule(_ delay: TimeInterval, _ block: @escaping () -> Void) {
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.generation == g else { return }
            block()
        }
    }

    private func countdown(_ n: Int) {
        playerMove = nil
        robotMove = nil
        if n > 0 {
            count = n
            message = n == 3 ? "Pedra…" : (n == 2 ? "Papel…" : "Tesoura…")
            onEvent?(.countdown(n))
            schedule(0.8) { [weak self] in self?.countdown(n - 1) }
        } else {
            count = 0
            message = "Já!"
            onEvent?(.go)
            let since = Date().addingTimeInterval(-0.3)
            schedule(1.1) { [weak self] in self?.judge(since: since) }
        }
    }

    private func judge(since t: Date) {
        count = nil
        let moves = seen.filter { $0.date >= t }.compactMap { RPSMove.from($0.shape) }
        var tally: [RPSMove: Int] = [:]
        for m in moves { tally[m, default: 0] += 1 }
        guard let pick = tally.max(by: { $0.value < $1.value })?.key else {
            misses += 1
            if misses >= 3 {
                finish()
                return
            }
            message = "Não vi sua mão! Mostre bem para a câmera."
            onEvent?(.noHand)
            schedule(3.0) { [weak self] in self?.countdown(3) }
            return
        }
        misses = 0
        rounds += 1
        let bot = RPSMove.allCases.randomElement() ?? .rock
        playerMove = pick
        robotMove = bot
        if pick.beats(bot) {
            playerScore += 1
            message = "\(pick.name.capitalized) ganha de \(bot.name)! Ponto seu!"
        } else if bot.beats(pick) {
            robotScore += 1
            message = "\(bot.name.capitalized) ganha de \(pick.name)! Ponto meu!"
        } else {
            message = "Empate! Deu \(pick.name) nos dois."
        }
        onEvent?(.round(message))
        if playerScore >= 2 || robotScore >= 2 || rounds >= 7 {
            schedule(3.0) { [weak self] in self?.finish() }
        } else {
            schedule(3.5) { [weak self] in self?.countdown(3) }
        }
    }

    private func finish() {
        finished = true
        count = nil
        let won = playerScore > robotScore
        if playerScore == 0 && robotScore == 0 {
            message = "Não consegui ver sua mão. Vamos jogar outra hora!"
        } else if won {
            message = "Você ganhou de \(playerScore) a \(robotScore)! Parabéns!"
        } else if robotScore > playerScore {
            message = "Ganhei de \(robotScore) a \(playerScore)! Quer revanche?"
        } else {
            message = "Empatamos em \(playerScore) a \(robotScore)!"
        }
        onEvent?(.over(playerWon: won, text: message))
    }
}

struct RPSView: View {
    @ObservedObject var game: RPSGame
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("Você \(game.playerScore)  ×  \(game.robotScore) Looi")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .foregroundColor(.white.opacity(0.85))
                HStack(spacing: 60) {
                    VStack(spacing: 6) {
                        Text(game.playerMove?.emoji ?? (game.live.flatMap { RPSMove.from($0) }?.emoji ?? "❔"))
                            .font(.system(size: 96))
                            .opacity(game.playerMove == nil ? 0.45 : 1)
                        Text("Você").font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundColor(.white.opacity(0.6))
                    }
                    if let c = game.count {
                        Text(c > 0 ? "\(c)" : "JÁ!")
                            .font(.system(size: 80, weight: .black, design: .rounded))
                            .foregroundColor(.orange)
                            .frame(width: 150)
                    } else {
                        Text("vs")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.4))
                            .frame(width: 150)
                    }
                    VStack(spacing: 6) {
                        Text(game.robotMove?.emoji ?? "🤖")
                            .font(.system(size: 96))
                        Text("Looi").font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundColor(.white.opacity(0.6))
                    }
                }
                Text(game.message)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                Text("Vejo agora: \(game.live?.emoji ?? "nenhuma mão")")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundColor(.white.opacity(0.4))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.white.opacity(0.6))
                    .padding(14)
            }
        }
    }
}

// MARK: - Jogo da memória de cores (estilo Genius)

enum SimonEvent {
    case tone(Int)
    case success(Int)
    case fail(Int)
}

final class SimonGame: ObservableObject {
    @Published private(set) var lit: Int?
    @Published private(set) var level = 0
    @Published private(set) var message = "Preste atenção nas cores!"
    @Published private(set) var yourTurn = false
    @Published private(set) var finished = false
    @Published private(set) var best: Int

    var onEvent: ((SimonEvent) -> Void)?

    private var sequence: [Int] = []
    private var index = 0
    private var generation = 0

    init() {
        best = UserDefaults.standard.integer(forKey: "simon.best")
    }

    func start() {
        schedule(1.5) { [weak self] in self?.nextRound() }
    }

    func stop() {
        generation += 1
    }

    private func schedule(_ delay: TimeInterval, _ block: @escaping () -> Void) {
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.generation == g else { return }
            block()
        }
    }

    private func nextRound() {
        sequence.append(Int.random(in: 0..<4))
        level = sequence.count
        yourTurn = false
        index = 0
        message = "Nível \(level): observe!"
        let step = max(0.38, 0.8 - Double(level) * 0.03)
        for (i, pad) in sequence.enumerated() {
            schedule(0.6 + Double(i) * step) { [weak self] in self?.flash(pad, duration: step * 0.6) }
        }
        schedule(0.7 + Double(sequence.count) * step) { [weak self] in
            self?.yourTurn = true
            self?.message = "Sua vez!"
        }
    }

    private func flash(_ pad: Int, duration: TimeInterval) {
        lit = pad
        onEvent?(.tone(pad))
        schedule(duration) { [weak self] in
            if self?.lit == pad { self?.lit = nil }
        }
    }

    func tap(_ pad: Int) {
        guard yourTurn, !finished, index < sequence.count else { return }
        flash(pad, duration: 0.25)
        if pad == sequence[index] {
            index += 1
            if index == sequence.count {
                yourTurn = false
                message = "Isso!"
                onEvent?(.success(level))
                schedule(1.3) { [weak self] in self?.nextRound() }
            }
        } else {
            yourTurn = false
            finished = true
            let score = level - 1
            if score > best {
                best = score
                UserDefaults.standard.set(score, forKey: "simon.best")
            }
            message = "Errou! Você completou \(score) \(score == 1 ? "nível" : "níveis")."
            onEvent?(.fail(score))
        }
    }
}

struct SimonView: View {
    @ObservedObject var game: SimonGame
    let onClose: () -> Void

    private let colors: [Color] = [
        Color(red: 0.15, green: 0.85, blue: 0.35),
        Color(red: 0.95, green: 0.2, blue: 0.25),
        Color(red: 1.0, green: 0.85, blue: 0.15),
        Color(red: 0.2, green: 0.5, blue: 1.0)
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.95).ignoresSafeArea()
            HStack(spacing: 24) {
                VStack(spacing: 10) {
                    Text("Memória")
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                    Text("Nível \(game.level)")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundColor(.orange)
                    Text(game.message)
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .multilineTextAlignment(.center)
                    Text("Recorde: \(game.best)")
                        .font(.system(size: 14, design: .rounded))
                        .foregroundColor(.white.opacity(0.5))
                }
                .foregroundColor(.white)
                .frame(width: 220)
                VStack(spacing: 14) {
                    HStack(spacing: 14) { pad(0); pad(1) }
                    HStack(spacing: 14) { pad(2); pad(3) }
                }
                .frame(maxWidth: 430)
            }
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.white.opacity(0.6))
                    .padding(14)
            }
        }
    }

    private func pad(_ i: Int) -> some View {
        let on = game.lit == i
        return RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(colors[i].opacity(on ? 1 : 0.28))
            .shadow(color: colors[i].opacity(on ? 0.9 : 0), radius: on ? 24 : 0)
            .scaleEffect(on ? 1.04 : 1)
            .animation(.easeOut(duration: 0.12), value: on)
            .onTapGesture { game.tap(i) }
    }
}

// MARK: - Contagem da foto

struct PhotoCountdownView: View {
    let count: Int?
    let flash: Bool

    var body: some View {
        ZStack {
            if let c = count {
                Text(c > 0 ? "\(c)" : "😁")
                    .font(.system(size: 140, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(color: .black, radius: 10)
            }
            if flash {
                Color.white.ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
    }
}
