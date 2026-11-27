import SwiftUI

enum GameKind: String {
    case pong, stars

    var title: String {
        switch self {
        case .pong: return "Pong"
        case .stars: return "Chuva de estrelas"
        }
    }
}

enum GameEvent {
    case playerPoint, robotPoint, caught, hit
    case over(playerWon: Bool, score: Int, robotScore: Int)
}

/// Estado do jogo. Controlado pelo movimento da sua cabeça (câmera frontal) ou arrastando o dedo.
final class GameModel: Identifiable {
    let id = UUID()
    let kind: GameKind
    var onEvent: ((GameEvent) -> Void)?

    // Entrada: -1 (esquerda) a 1 (direita).
    var faceX: CGFloat = 0
    private var faceAt = Date.distantPast
    private var touchX: CGFloat = 0.5
    private var touchAt = Date.distantPast

    // Comum
    private(set) var paddleX: CGFloat = 0.5
    private(set) var finished = false
    private(set) var message = ""
    private var last: Date?
    private let started = Date()

    // Pong
    private(set) var ball = CGPoint(x: 0.5, y: 0.5)
    private var vel = CGVector(dx: 0.18, dy: 0.5)
    private(set) var robotX: CGFloat = 0.5
    private(set) var playerScore = 0
    private(set) var robotScore = 0
    private var serveAt: Date?

    // Estrelas
    struct Item { var x: CGFloat; var y: CGFloat; var vy: CGFloat; var rock: Bool }
    private(set) var items: [Item] = []
    private(set) var score = 0
    private(set) var lives = 3
    private var nextSpawn = Date()
    let roundSeconds: Double = 45

    init(kind: GameKind) {
        self.kind = kind
        serveAt = Date().addingTimeInterval(1.5)
        message = kind == .pong ? "Mexa a cabeça para os lados!" : "Pegue as estrelas, desvie dos raios!"
    }

    func setFace(_ x: CGFloat) {
        faceX = x
        faceAt = Date()
    }

    func setTouch(_ fraction: CGFloat) {
        touchX = max(0, min(1, fraction))
        touchAt = Date()
    }

    var timeLeft: Double { max(0, roundSeconds - Date().timeIntervalSince(started)) }

    private func emit(_ e: GameEvent) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(e) }
    }

    func step(now: Date) {
        let dt = CGFloat(min(0.05, max(0, now.timeIntervalSince(last ?? now))))
        last = now
        guard !finished else { return }

        // Para onde a raquete/cesta vai.
        let half: CGFloat = kind == .pong ? 0.11 : 0.09
        var target = paddleX
        if now.timeIntervalSince(touchAt) < 1.5 {
            target = touchX
        } else if now.timeIntervalSince(faceAt) < 1.0 {
            target = (max(-1, min(1, faceX * 1.8)) + 1) / 2
        }
        target = max(half, min(1 - half, target))
        paddleX += (target - paddleX) * min(1, dt * 12)

        switch kind {
        case .pong: stepPong(dt: dt, now: now, half: half)
        case .stars: stepStars(dt: dt, now: now, half: half)
        }
    }

    private func stepPong(dt: CGFloat, now: Date, half: CGFloat) {
        // Raquete do robô segue a bola com atraso (dá para ganhar dele).
        let robotTarget = vel.dy < 0 ? ball.x : 0.5
        let maxMove = 0.55 * dt
        robotX += max(-maxMove, min(maxMove, robotTarget - robotX))
        robotX = max(half, min(1 - half, robotX))

        if let s = serveAt {
            if now < s { return }
            serveAt = nil
            message = ""
        }

        ball.x += vel.dx * dt
        ball.y += vel.dy * dt
        let r: CGFloat = 0.03

        if ball.x < r { ball.x = r; vel.dx = abs(vel.dx) }
        if ball.x > 1 - r { ball.x = 1 - r; vel.dx = -abs(vel.dx) }

        let playerY: CGFloat = 0.9
        let robotY: CGFloat = 0.1
        if vel.dy > 0 && ball.y + r >= playerY && ball.y < playerY + 0.03 && abs(ball.x - paddleX) <= half + r {
            vel.dy = -abs(vel.dy) * 1.05
            vel.dx += (ball.x - paddleX) / half * 0.25
            vel.dx = max(-0.7, min(0.7, vel.dx))
        }
        if vel.dy < 0 && ball.y - r <= robotY && ball.y > robotY - 0.03 && abs(ball.x - robotX) <= half + r {
            vel.dy = abs(vel.dy) * 1.05
            vel.dx += (ball.x - robotX) / half * 0.2
            vel.dx = max(-0.7, min(0.7, vel.dx))
        }

        if ball.y > 1.05 {
            robotScore += 1
            emit(.robotPoint)
            serve(towardPlayer: true, now: now)
        } else if ball.y < -0.05 {
            playerScore += 1
            emit(.playerPoint)
            serve(towardPlayer: false, now: now)
        }

        if playerScore >= 5 || robotScore >= 5 {
            finished = true
            message = playerScore > robotScore ? "Você venceu!" : "O robô venceu!"
            emit(.over(playerWon: playerScore > robotScore, score: playerScore, robotScore: robotScore))
        }
    }

    private func serve(towardPlayer: Bool, now: Date) {
        ball = CGPoint(x: 0.5, y: 0.5)
        let sx: CGFloat = Bool.random() ? 0.18 : -0.18
        vel = CGVector(dx: sx, dy: towardPlayer ? 0.5 : -0.5)
        serveAt = now.addingTimeInterval(1.2)
        message = "\(playerScore) x \(robotScore)"
    }

    private func stepStars(dt: CGFloat, now: Date, half: CGFloat) {
        let elapsed = now.timeIntervalSince(started)
        if now >= nextSpawn {
            let rate = max(0.35, 0.8 - elapsed / 120)
            nextSpawn = now.addingTimeInterval(rate)
            items.append(Item(x: CGFloat.random(in: 0.06...0.94), y: -0.05,
                              vy: CGFloat.random(in: 0.22...0.38) + CGFloat(elapsed) * 0.003,
                              rock: Double.random(in: 0...1) < 0.25))
            if elapsed > 2 { message = "" }
        }
        let basketY: CGFloat = 0.88
        var keep: [Item] = []
        for var it in items {
            it.y += it.vy * dt
            if it.y >= basketY - 0.03 && it.y <= basketY + 0.05 && abs(it.x - paddleX) <= half + 0.03 {
                if it.rock {
                    lives -= 1
                    emit(.hit)
                } else {
                    score += 1
                    emit(.caught)
                }
                continue
            }
            if it.y < 1.1 { keep.append(it) }
        }
        items = keep

        if lives <= 0 || elapsed >= roundSeconds {
            finished = true
            message = "Fim! \(score) estrelas"
            emit(.over(playerWon: lives > 0, score: score, robotScore: 0))
        }
    }
}

enum GameRenderer {
    static func draw(_ g: GameModel, in ctx: inout GraphicsContext, size: CGSize, color: Color) {
        let W = size.width
        let H = size.height
        let s = min(W, H)

        switch g.kind {
        case .pong:
            // Linha do meio
            var mid = Path()
            mid.move(to: CGPoint(x: 0, y: H / 2))
            mid.addLine(to: CGPoint(x: W, y: H / 2))
            ctx.stroke(mid, with: .color(color.opacity(0.2)), style: StrokeStyle(lineWidth: 2, dash: [8, 10]))

            let pw = W * 0.22
            let ph = max(8, H * 0.035)
            // Raquete do robô (com olhinhos)
            let robotRect = CGRect(x: g.robotX * W - pw / 2, y: H * 0.1 - ph, width: pw, height: ph)
            ctx.fill(Path(roundedRect: robotRect, cornerRadius: ph / 2), with: .color(color))
            for dx in [-0.18, 0.18] as [CGFloat] {
                let e = CGRect(x: robotRect.midX + dx * pw - ph * 0.25, y: robotRect.minY + ph * 0.2, width: ph * 0.5, height: ph * 0.6)
                ctx.fill(Path(roundedRect: e, cornerRadius: ph * 0.2), with: .color(.black))
            }
            // Sua raquete
            let playerRect = CGRect(x: g.paddleX * W - pw / 2, y: H * 0.9, width: pw, height: ph)
            ctx.fill(Path(roundedRect: playerRect, cornerRadius: ph / 2), with: .color(.white))
            // Bola
            let r = s * 0.03
            let b = CGRect(x: g.ball.x * W - r, y: g.ball.y * H - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: b), with: .color(color))
            // Placar
            let score = Text("Você \(g.playerScore)  x  \(g.robotScore) Robô")
                .font(.system(size: s * 0.06, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.7))
            ctx.draw(score, at: CGPoint(x: W / 2, y: H / 2 - s * 0.08))

        case .stars:
            for it in g.items {
                let size = s * 0.09
                let rect = CGRect(x: it.x * W - size / 2, y: it.y * H - size / 2, width: size, height: size)
                var img = ctx.resolve(Image(systemName: it.rock ? "bolt.fill" : "star.fill"))
                img.shading = .color(it.rock ? Color.red : Color.yellow)
                ctx.draw(img, in: rect)
            }
            let bw = W * 0.18
            let bh = max(14, H * 0.07)
            let basket = CGRect(x: g.paddleX * W - bw / 2, y: H * 0.88, width: bw, height: bh)
            ctx.fill(Path(roundedRect: basket, cornerRadius: bh * 0.35), with: .color(color))
            for dx in [-0.15, 0.15] as [CGFloat] {
                let e = CGRect(x: basket.midX + dx * bw - bh * 0.15, y: basket.minY + bh * 0.2, width: bh * 0.3, height: bh * 0.45)
                ctx.fill(Path(roundedRect: e, cornerRadius: bh * 0.1), with: .color(.black))
            }
            let hearts = String(repeating: "♥ ", count: max(0, g.lives))
            let hud = Text("Estrelas: \(g.score)    \(hearts)   \(Int(g.timeLeft.rounded(.up)))s")
                .font(.system(size: s * 0.055, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.75))
            ctx.draw(hud, at: CGPoint(x: W / 2, y: s * 0.07))
        }

        if !g.message.isEmpty {
            let m = Text(g.message)
                .font(.system(size: s * 0.085, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            ctx.draw(m, at: CGPoint(x: W / 2, y: H / 2 + s * 0.06))
        }
    }
}

struct GameView: View {
    let model: GameModel
    let color: Color
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black
                TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { timeline in
                    Canvas { context, size in
                        model.step(now: timeline.date)
                        GameRenderer.draw(model, in: &context, size: size, color: color)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in model.setTouch(v.location.x / max(1, geo.size.width)) }
                )
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 30))
                        .foregroundColor(.white.opacity(0.6))
                        .padding(14)
                }
            }
        }
        .ignoresSafeArea()
    }
}
