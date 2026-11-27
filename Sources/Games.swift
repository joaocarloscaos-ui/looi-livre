import SwiftUI

enum GameKind: String {
    case pong, stars, breakout

    var title: String {
        switch self {
        case .pong: return "Pong"
        case .stars: return "Chuva de estrelas"
        case .breakout: return "Quebra-blocos"
        }
    }
}

enum GameEvent {
    case playerPoint, robotPoint, caught, hit, brick
    case levelUp(Int)
    case lifeLost(Int)
    case over(playerWon: Bool, score: Int, robotScore: Int)
}

/// Estado do jogo. Controlado pelo movimento da sua cabeça (câmera frontal) ou arrastando o dedo.
final class GameModel: Identifiable {
    let id = UUID()
    let kind: GameKind
    var onEvent: ((GameEvent) -> Void)?
    /// Largura / altura da tela (atualizado pelo desenho).
    var aspect: CGFloat = 2.1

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

    // Fases (Pong e Quebra-blocos)
    let maxLevel = 10
    private(set) var level = 1
    private(set) var best: Int
    private var pauseUntil: Date?

    // Pong
    private(set) var ball = CGPoint(x: 0.5, y: 0.5)
    private var vel = CGVector(dx: 0.18, dy: 0.5)
    private(set) var robotX: CGFloat = 0.5
    private(set) var playerScore = 0
    private(set) var robotScore = 0
    private var serveAt: Date?
    let pointsPerLevel = 3

    // Estrelas
    struct Item { var x: CGFloat; var y: CGFloat; var vy: CGFloat; var rock: Bool }
    private(set) var items: [Item] = []
    private(set) var score = 0
    private(set) var lives = 3
    private var nextSpawn = Date()
    let roundSeconds: Double = 45

    // Quebra-blocos
    struct Brick { var rect: CGRect; var hits: Int; var row: Int }
    private(set) var bricks: [Brick] = []
    private var stuck = true
    private var brickHits = 0
    private var speed: CGFloat = 0.7

    init(kind: GameKind) {
        self.kind = kind
        best = UserDefaults.standard.integer(forKey: "best.\(kind.rawValue)")
        serveAt = Date().addingTimeInterval(1.5)
        switch kind {
        case .pong:
            message = "Fase 1 de 10 — mexa a cabeça ou arraste o dedo!"
            serveAt = Date().addingTimeInterval(2.2)
        case .stars:
            message = "Pegue as estrelas, desvie dos raios!"
        case .breakout:
            message = "Fase 1 de 10 — quebre todos os blocos!"
            setupBreakout(level: 1)
        }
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

    var paddleHalf: CGFloat {
        switch kind {
        case .pong: return max(0.08, 0.11 - 0.003 * CGFloat(level - 1))
        case .stars: return 0.09
        case .breakout: return max(0.065, 0.12 - 0.006 * CGFloat(level - 1))
        }
    }

    private func emit(_ e: GameEvent) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(e) }
    }

    private func saveBest(_ v: Int) {
        if v > best {
            best = v
            UserDefaults.standard.set(v, forKey: "best.\(kind.rawValue)")
        }
    }

    func step(now: Date) {
        let dt = CGFloat(min(0.05, max(0, now.timeIntervalSince(last ?? now))))
        last = now
        guard !finished else { return }

        // Para onde a raquete/cesta vai.
        let half = paddleHalf
        var target = paddleX
        if now.timeIntervalSince(touchAt) < 1.5 {
            target = touchX
        } else if now.timeIntervalSince(faceAt) < 1.0 {
            target = (max(-1, min(1, faceX * 1.8)) + 1) / 2
        }
        target = max(half, min(1 - half, target))
        paddleX += (target - paddleX) * min(1, dt * 14)

        switch kind {
        case .pong: stepPong(dt: dt, now: now, half: half)
        case .stars: stepStars(dt: dt, now: now, half: half)
        case .breakout: stepBreakout(dt: dt, now: now, half: half)
        }
    }

    // MARK: Pong (10 fases, cada uma mais rápida)

    private var pongSpeed: CGFloat { 0.5 * (1 + 0.12 * CGFloat(level - 1)) }

    private func stepPong(dt: CGFloat, now: Date, half: CGFloat) {
        // Raquete do robô segue a bola com atraso; fica mais esperta a cada fase.
        let robotTarget = vel.dy < 0 ? ball.x : 0.5
        let maxMove = (0.5 + 0.06 * CGFloat(level - 1)) * dt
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

        let limit = 0.7 + 0.05 * CGFloat(level - 1)
        let playerY: CGFloat = 0.9
        let robotY: CGFloat = 0.1
        if vel.dy > 0 && ball.y + r >= playerY && ball.y < playerY + 0.03 && abs(ball.x - paddleX) <= half + r {
            vel.dy = -abs(vel.dy) * 1.05
            vel.dx += (ball.x - paddleX) / half * 0.25
            vel.dx = max(-limit, min(limit, vel.dx))
        }
        if vel.dy < 0 && ball.y - r <= robotY && ball.y > robotY - 0.03 && abs(ball.x - robotX) <= half + r {
            vel.dy = abs(vel.dy) * 1.05
            vel.dx += (ball.x - robotX) / half * 0.2
            vel.dx = max(-limit, min(limit, vel.dx))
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

        if playerScore >= pointsPerLevel {
            saveBest(level)
            if level >= maxLevel {
                finished = true
                message = "Você venceu as 10 fases!"
                emit(.over(playerWon: true, score: level, robotScore: robotScore))
                return
            }
            level += 1
            playerScore = 0
            robotScore = 0
            ball = CGPoint(x: 0.5, y: 0.5)
            vel = CGVector(dx: (Bool.random() ? 1 : -1) * 0.18, dy: pongSpeed)
            serveAt = now.addingTimeInterval(2.4)
            message = "Fase \(level)! Mais rápido!"
            emit(.levelUp(level))
        } else if robotScore >= pointsPerLevel {
            lives -= 1
            playerScore = 0
            robotScore = 0
            if lives <= 0 {
                finished = true
                message = "Fim de jogo! Fase \(level)"
                emit(.over(playerWon: false, score: level, robotScore: 0))
                return
            }
            ball = CGPoint(x: 0.5, y: 0.5)
            vel = CGVector(dx: (Bool.random() ? 1 : -1) * 0.18, dy: pongSpeed)
            serveAt = now.addingTimeInterval(2.4)
            message = "Tente de novo a fase \(level)!"
            emit(.lifeLost(lives))
        }
    }

    private func serve(towardPlayer: Bool, now: Date) {
        ball = CGPoint(x: 0.5, y: 0.5)
        let sx: CGFloat = (Bool.random() ? 1 : -1) * 0.18 * (1 + 0.05 * CGFloat(level - 1))
        vel = CGVector(dx: sx, dy: towardPlayer ? pongSpeed : -pongSpeed)
        serveAt = now.addingTimeInterval(1.2)
        message = "\(playerScore) x \(robotScore)"
    }

    // MARK: Chuva de estrelas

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
            saveBest(score)
            emit(.over(playerWon: lives > 0, score: score, robotScore: 0))
        }
    }

    // MARK: Quebra-blocos (10 fases, a bola acelera a cada fase)

    static let paddleY: CGFloat = 0.92
    static let ballR: CGFloat = 0.025

    private func setupBreakout(level lv: Int) {
        level = lv
        speed = 0.7 * (1 + 0.1 * CGFloat(lv - 1))
        brickHits = 0
        stuck = true
        ball = CGPoint(x: paddleX, y: GameModel.paddleY - 0.05)
        vel = .zero
        bricks = GameModel.layout(level: lv)
        pauseUntil = Date().addingTimeInterval(lv == 1 ? 2.2 : 2.6)
    }

    /// Desenho dos blocos de cada fase.
    static func layout(level: Int) -> [Brick] {
        let rows = min(7, 2 + (level + 1) / 2)
        let cols = 10
        let top: CGFloat = 0.1
        let h: CGFloat = 0.05
        let gap: CGFloat = 0.008
        let left: CGFloat = 0.04
        let w = (0.92 - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let strongRows = level >= 4 ? min(rows - 1, (level - 1) / 3) : 0
        var list: [Brick] = []
        for r in 0..<rows {
            for c in 0..<cols {
                let keep: Bool
                switch level % 5 {
                case 2: keep = (r + c) % 2 == 0 || r == rows - 1
                case 3: keep = abs(Double(c) - 4.5) <= Double(r) + 1
                case 4: keep = r == 0 || r == rows - 1 || c == 0 || c == cols - 1 || (r + c) % 3 == 0
                case 0: keep = c % 3 != 1
                default: keep = true
                }
                guard keep else { continue }
                let rect = CGRect(x: left + CGFloat(c) * (w + gap), y: top + CGFloat(r) * (h + gap), width: w, height: h)
                list.append(Brick(rect: rect, hits: r < strongRows ? 2 : 1, row: r))
            }
        }
        return list
    }

    private func launch() {
        stuck = false
        let a = CGFloat.random(in: -0.5...0.5)
        vel = CGVector(dx: speed * sin(a), dy: -speed * cos(a))
    }

    private func stepBreakout(dt: CGFloat, now: Date, half: CGFloat) {
        if let p = pauseUntil {
            ball = CGPoint(x: paddleX, y: GameModel.paddleY - 0.05)
            if now < p { return }
            pauseUntil = nil
            message = ""
            launch()
        }
        if stuck { return }
        let rY = GameModel.ballR
        let rX = rY / max(1, aspect)
        let steps = 3
        let sdt = dt / CGFloat(steps)
        for _ in 0..<steps {
            // Velocidade em "alturas de tela por segundo": no eixo x divide pela proporção da tela.
            ball.x += vel.dx * sdt / max(1, aspect)
            ball.y += vel.dy * sdt

            if ball.x < rX { ball.x = rX; vel.dx = abs(vel.dx) }
            if ball.x > 1 - rX { ball.x = 1 - rX; vel.dx = -abs(vel.dx) }
            if ball.y < rY { ball.y = rY; vel.dy = abs(vel.dy) }

            // Raquete: o ângulo depende de onde a bola bate.
            if vel.dy > 0 && ball.y + rY >= GameModel.paddleY && ball.y < GameModel.paddleY + 0.03
                && abs(ball.x - paddleX) <= half + rX {
                let offset = max(-1, min(1, (ball.x - paddleX) / half))
                let angle = offset * 1.05
                let sp = hypot(vel.dx, vel.dy)
                vel = CGVector(dx: sp * sin(angle), dy: -sp * cos(angle))
                ball.y = GameModel.paddleY - rY
            }

            // Blocos
            if let i = bricks.firstIndex(where: { $0.rect.insetBy(dx: -rX, dy: -rY).contains(ball) }) {
                let b = bricks[i].rect.insetBy(dx: -rX, dy: -rY)
                let overlapX = min(ball.x - b.minX, b.maxX - ball.x) * aspect
                let overlapY = min(ball.y - b.minY, b.maxY - ball.y)
                if overlapX < overlapY { vel.dx = -vel.dx } else { vel.dy = -vel.dy }
                bricks[i].hits -= 1
                if bricks[i].hits <= 0 {
                    score += 10 * level
                    bricks.remove(at: i)
                } else {
                    score += 5 * level
                }
                brickHits += 1
                emit(.brick)
                // A cada 8 batidas a bola fica um pouco mais rápida.
                if brickHits % 8 == 0 {
                    vel = CGVector(dx: vel.dx * 1.04, dy: vel.dy * 1.04)
                }
                if bricks.isEmpty { break }
            }
        }

        if bricks.isEmpty {
            saveBest(score)
            if level >= maxLevel {
                finished = true
                message = "Você venceu as 10 fases!"
                emit(.over(playerWon: true, score: score, robotScore: level))
                return
            }
            if (level + 1) % 3 == 1 && lives < 5 { lives += 1 }
            setupBreakout(level: level + 1)
            message = "Fase \(level)! Mais rápido!"
            emit(.levelUp(level))
            return
        }

        if ball.y > 1.05 {
            lives -= 1
            if lives <= 0 {
                finished = true
                saveBest(score)
                message = "Fim de jogo! \(score) pontos"
                emit(.over(playerWon: false, score: score, robotScore: level))
                return
            }
            stuck = true
            pauseUntil = now.addingTimeInterval(1.6)
            message = lives == 1 ? "Última vida!" : "Restam \(lives) vidas"
            emit(.lifeLost(lives))
        }
    }
}

enum GameRenderer {
    static let brickColors: [Color] = [
        Color(red: 1.0, green: 0.3, blue: 0.35), Color(red: 1.0, green: 0.6, blue: 0.2), Color(red: 1.0, green: 0.85, blue: 0.25),
        Color(red: 0.35, green: 0.9, blue: 0.4), Color(red: 0.25, green: 0.8, blue: 1.0), Color(red: 0.45, green: 0.5, blue: 1.0),
        Color(red: 0.8, green: 0.45, blue: 1.0)
    ]

    static func draw(_ g: GameModel, in ctx: inout GraphicsContext, size: CGSize, color: Color) {
        let W = size.width
        let H = size.height
        let s = min(W, H)
        let hearts = String(repeating: "♥ ", count: max(0, g.lives))

        switch g.kind {
        case .pong:
            // Linha do meio
            var mid = Path()
            mid.move(to: CGPoint(x: 0, y: H / 2))
            mid.addLine(to: CGPoint(x: W, y: H / 2))
            ctx.stroke(mid, with: .color(color.opacity(0.2)), style: StrokeStyle(lineWidth: 2, dash: [8, 10]))

            let pw = W * g.paddleHalf * 2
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
            let score = Text("Fase \(g.level)/\(g.maxLevel)    Você \(g.playerScore) x \(g.robotScore) Robô    \(hearts)")
                .font(.system(size: s * 0.052, weight: .bold, design: .rounded))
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
            let hud = Text("Estrelas: \(g.score)    \(hearts)   \(Int(g.timeLeft.rounded(.up)))s")
                .font(.system(size: s * 0.055, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.75))
            ctx.draw(hud, at: CGPoint(x: W / 2, y: s * 0.07))

        case .breakout:
            for b in g.bricks {
                let rect = CGRect(x: b.rect.minX * W, y: b.rect.minY * H, width: b.rect.width * W, height: b.rect.height * H)
                let col = brickColors[b.row % brickColors.count]
                ctx.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(col.opacity(b.hits > 1 ? 1 : 0.85)))
                if b.hits > 1 {
                    ctx.stroke(Path(roundedRect: rect.insetBy(dx: 2, dy: 2), cornerRadius: 3), with: .color(.white.opacity(0.85)), lineWidth: 2)
                }
            }
            // Raquete com olhinhos de robô
            let pw = W * g.paddleHalf * 2
            let ph = max(10, H * 0.04)
            let paddle = CGRect(x: g.paddleX * W - pw / 2, y: GameModel.paddleY * H, width: pw, height: ph)
            ctx.fill(Path(roundedRect: paddle, cornerRadius: ph / 2), with: .color(color))
            for dx in [-0.15, 0.15] as [CGFloat] {
                let e = CGRect(x: paddle.midX + dx * pw - ph * 0.15, y: paddle.minY + ph * 0.2, width: ph * 0.3, height: ph * 0.55)
                ctx.fill(Path(roundedRect: e, cornerRadius: ph * 0.1), with: .color(.black))
            }
            // Bola
            let r = H * GameModel.ballR
            let ballRect = CGRect(x: g.ball.x * W - r, y: g.ball.y * H - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: ballRect), with: .color(.white))
            let hud = Text("Fase \(g.level)/\(g.maxLevel)    Pontos: \(g.score)    \(hearts)   Recorde: \(g.best)")
                .font(.system(size: s * 0.045, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.75))
            ctx.draw(hud, at: CGPoint(x: W / 2, y: H * 0.045))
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
                        model.aspect = size.width / max(1, size.height)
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
