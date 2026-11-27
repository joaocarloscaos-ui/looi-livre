import SwiftUI

enum BotMode {
    case idle, listening, thinking, speaking, sleeping
}

enum Emotion: String, CaseIterable {
    case neutral, happy, laugh, sad, angry, surprised, scared, sleepy, sleeping
    case thinking, love, curious, confused, listening, annoyed

    static func from(portuguese s: String) -> Emotion {
        let k = s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt_BR"))
        switch k {
        case "feliz", "alegre": return .happy
        case "rindo", "risada", "gargalhada": return .laugh
        case "triste": return .sad
        case "bravo", "raiva", "zangado": return .angry
        case "surpreso", "espantado": return .surprised
        case "assustado", "medo": return .scared
        case "sonolento", "cansado": return .sleepy
        case "pensativo", "pensando": return .thinking
        case "apaixonado", "amor", "carinhoso": return .love
        case "curioso": return .curious
        case "confuso": return .confused
        case "irritado", "entediado": return .annoyed
        default: return .neutral
        }
    }
}

/// Forma de um olho. w/h multiplicam o tamanho base; topIn/topOut = quanto a pálpebra de cima cobre
/// no canto de dentro/de fora (0 a 1); bottom = pálpebra de baixo (olho sorrindo); dy = deslocamento vertical.
struct EyeParams {
    var w: CGFloat = 1
    var h: CGFloat = 1
    var topIn: CGFloat = 0
    var topOut: CGFloat = 0
    var bottom: CGFloat = 0
    var dy: CGFloat = 0

    func lerp(to o: EyeParams, _ k: CGFloat) -> EyeParams {
        EyeParams(w: w + (o.w - w) * k,
                  h: h + (o.h - h) * k,
                  topIn: topIn + (o.topIn - topIn) * k,
                  topOut: topOut + (o.topOut - topOut) * k,
                  bottom: bottom + (o.bottom - bottom) * k,
                  dy: dy + (o.dy - dy) * k)
    }
}

struct EyeExpression {
    var left = EyeParams()
    var right = EyeParams()
    var gaze: CGPoint = .zero
    var tint: RGB?
    var tintAmount: Double = 0
    var heart = false
}

extension Emotion {
    var expression: EyeExpression {
        var e = EyeExpression()
        switch self {
        case .neutral:
            break
        case .happy:
            e.left = EyeParams(w: 1.05, h: 0.95, bottom: 0.42)
            e.right = e.left
        case .laugh:
            e.left = EyeParams(w: 1.1, h: 0.85, bottom: 0.58, dy: -0.04)
            e.right = e.left
        case .sad:
            e.left = EyeParams(w: 0.95, h: 0.85, topIn: 0.05, topOut: 0.45, dy: 0.08)
            e.right = e.left
            e.gaze = CGPoint(x: 0, y: -0.45)
            e.tint = RGB(0.35, 0.5, 1.0)
            e.tintAmount = 0.35
        case .angry:
            e.left = EyeParams(w: 1.0, h: 0.85, topIn: 0.5, topOut: 0.05)
            e.right = e.left
            e.tint = RGB(1.0, 0.25, 0.2)
            e.tintAmount = 0.7
        case .surprised:
            e.left = EyeParams(w: 1.15, h: 1.28)
            e.right = e.left
        case .scared:
            e.left = EyeParams(w: 0.85, h: 1.18, topIn: 0.0, topOut: 0.18)
            e.right = e.left
            e.tint = RGB(1, 1, 1)
            e.tintAmount = 0.3
        case .sleepy:
            e.left = EyeParams(w: 1.0, h: 0.9, topIn: 0.5, topOut: 0.5, dy: 0.05)
            e.right = e.left
            e.gaze = CGPoint(x: 0, y: -0.2)
        case .sleeping:
            e.left = EyeParams(w: 1.05, h: 0.9, topIn: 0.93, topOut: 0.93, dy: 0.12)
            e.right = e.left
            e.gaze = CGPoint(x: 0, y: -0.3)
        case .thinking:
            e.left = EyeParams(w: 1.0, h: 0.85, topIn: 0.18, topOut: 0.18)
            e.right = EyeParams(w: 1.0, h: 1.0)
            e.gaze = CGPoint(x: 0.6, y: 0.55)
        case .love:
            e.heart = true
            e.tint = RGB(1.0, 0.35, 0.6)
            e.tintAmount = 1
        case .curious:
            e.left = EyeParams(w: 0.95, h: 0.92, topIn: 0.1, topOut: 0.1)
            e.right = EyeParams(w: 1.15, h: 1.18)
        case .confused:
            e.left = EyeParams(w: 1.0, h: 1.12, dy: -0.06)
            e.right = EyeParams(w: 0.95, h: 0.7, topIn: 0.22, dy: 0.06)
        case .listening:
            e.left = EyeParams(w: 1.06, h: 1.1)
            e.right = e.left
        case .annoyed:
            e.left = EyeParams(w: 1.05, h: 0.9, topIn: 0.38, topOut: 0.38)
            e.right = e.left
            e.gaze = CGPoint(x: -0.5, y: 0)
        }
        return e
    }
}

struct FaceFrame {
    var left: EyeParams
    var right: EyeParams
    var gaze: CGPoint
    var blink: CGFloat
    var color: RGB
    var heart: CGFloat
    var talk: CGFloat
    var talkAmp: CGFloat
    var dreamSymbol: String
    var dreamAlpha: CGFloat
    var time: Double
    var mode: BotMode
    var emotion: Emotion
}

/// Cérebro da animação: decide a expressão, piscadas, olhares e suaviza tudo quadro a quadro.
final class Face {
    var color = EyeColor.ciano.rgb
    var mirror = false
    var mode: BotMode = .idle
    var speakingEmotion: Emotion = .neutral
    /// Volume real da fala (0 a 1) ou -1 quando não dá para medir.
    var levelProvider: (() -> CGFloat)?

    private var transient: Emotion?
    private var transientUntil = Date.distantPast

    private var left = EyeParams()
    private var right = EyeParams()
    private var gaze = CGPoint.zero
    private var gazeTarget = CGPoint.zero
    private var curColor = EyeColor.ciano.rgb
    private var heart: CGFloat = 0
    private var talk: CGFloat = 0
    private var last: Date?
    private var nextBlink = Date().addingTimeInterval(1.5)
    private var blinkStart: Date?
    private var doubleBlink = false
    private var nextSaccade = Date()
    private var lookPoint: CGPoint?
    private var lookTime = Date.distantPast
    private let born = Date()
    private var amp: CGFloat = 0
    private var dreamStart: Date?
    private var nextDream = Date().addingTimeInterval(6)
    private var dreamSymbol = "star.fill"

    static let dreamSymbols = ["star.fill", "moon.stars.fill", "fish.fill", "bird.fill", "pawprint.fill", "heart.fill",
                               "cloud.sun.fill", "car.fill", "airplane", "gamecontroller.fill", "leaf.fill",
                               "birthday.cake.fill", "bolt.fill", "sailboat.fill", "tortoise.fill", "hare.fill",
                               "music.note", "house.fill", "globe.americas.fill", "sparkles", "balloon.fill",
                               "camera.macro", "sun.max.fill", "snowflake", "football.fill"]

    func show(_ e: Emotion, for seconds: TimeInterval) {
        transient = e
        transientUntil = Date().addingTimeInterval(seconds)
    }

    func look(_ p: CGPoint?) {
        if let p = p {
            lookPoint = CGPoint(x: mirror ? -p.x : p.x, y: p.y)
            lookTime = Date()
        } else {
            lookPoint = nil
        }
    }

    var currentEmotion: Emotion {
        if let t = transient, Date() < transientUntil { return t }
        switch mode {
        case .idle: return .neutral
        case .listening: return .listening
        case .thinking: return .thinking
        case .speaking: return speakingEmotion
        case .sleeping: return .sleeping
        }
    }

    private func smooth(_ dt: Double, _ rate: Double) -> CGFloat {
        CGFloat(1 - exp(-dt * rate))
    }

    private func clamp(_ v: CGFloat, _ lim: CGFloat = 1) -> CGFloat {
        max(-lim, min(lim, v))
    }

    func frame(at now: Date) -> FaceFrame {
        let dt = min(0.1, max(0, now.timeIntervalSince(last ?? now)))
        last = now
        let emo = currentEmotion
        let ex = emo.expression

        let k = smooth(dt, 11)
        left = left.lerp(to: ex.left, k)
        right = right.lerp(to: ex.right, k)
        heart += ((ex.heart ? 1 : 0) - heart) * smooth(dt, 8)

        var targetColor = color
        if let t = ex.tint { targetColor = color.mix(t, ex.tintAmount) }
        curColor = curColor.mix(targetColor, Double(smooth(dt, 5)))

        // Para onde os olhos olham.
        let lookingAtPerson = lookPoint != nil && now.timeIntervalSince(lookTime) < 0.8
        if emo == .thinking || emo == .sleeping || emo == .sleepy || emo == .sad || emo == .annoyed {
            gazeTarget = ex.gaze
        } else if lookingAtPerson, let lp = lookPoint {
            gazeTarget = CGPoint(x: clamp(lp.x * 0.95), y: clamp(lp.y * 0.75))
        } else if now >= nextSaccade {
            nextSaccade = now.addingTimeInterval(Double.random(in: 1.2...3.8))
            if Double.random(in: 0...1) < 0.4 {
                gazeTarget = .zero
            } else {
                gazeTarget = CGPoint(x: CGFloat.random(in: -0.7...0.7), y: CGFloat.random(in: -0.45...0.45))
            }
        }
        let gk = smooth(dt, 16)
        gaze.x += (gazeTarget.x - gaze.x) * gk
        gaze.y += (gazeTarget.y - gaze.y) * gk

        // Piscadas.
        var blink: CGFloat = 0
        if emo != .sleeping {
            if blinkStart == nil && now >= nextBlink { blinkStart = now }
            if let bs = blinkStart {
                let t = now.timeIntervalSince(bs)
                if t < 0.07 {
                    blink = CGFloat(t / 0.07)
                } else if t < 0.10 {
                    blink = 1
                } else if t < 0.22 {
                    blink = CGFloat(1 - (t - 0.10) / 0.12)
                } else {
                    blinkStart = nil
                    if !doubleBlink && Double.random(in: 0...1) < 0.15 {
                        doubleBlink = true
                        nextBlink = now.addingTimeInterval(0.08)
                    } else {
                        doubleBlink = false
                        nextBlink = now.addingTimeInterval(Double.random(in: 2.2...6.0))
                    }
                }
            }
        }

        talk += ((mode == .speaking ? 1 : 0) - talk) * smooth(dt, 8)
        let elapsed = now.timeIntervalSince(born)
        let lv = mode == .speaking ? (levelProvider?() ?? -1) : -1
        let targetAmp: CGFloat = lv >= 0 ? lv : CGFloat(0.5 + 0.5 * sin(elapsed * 13))
        amp += (targetAmp - amp) * smooth(dt, 18)

        // Sonhos: enquanto dorme, aparecem balões com imagens.
        var dreamAlpha: CGFloat = 0
        if mode == .sleeping {
            if dreamStart == nil && now >= nextDream {
                dreamStart = now
                dreamSymbol = Face.dreamSymbols.randomElement() ?? "star.fill"
            }
            if let ds = dreamStart {
                let e = now.timeIntervalSince(ds)
                let total = 5.5
                if e > total {
                    dreamStart = nil
                    nextDream = now.addingTimeInterval(Double.random(in: 7...15))
                } else {
                    dreamAlpha = CGFloat(min(1, min(e / 0.9, (total - e) / 0.9)))
                }
            }
        } else {
            dreamStart = nil
            nextDream = now.addingTimeInterval(6)
        }

        return FaceFrame(left: left, right: right, gaze: gaze, blink: blink, color: curColor,
                         heart: heart, talk: talk, talkAmp: amp, dreamSymbol: dreamSymbol, dreamAlpha: dreamAlpha,
                         time: elapsed, mode: mode, emotion: emo)
    }
}

/// Desenha os olhos (estilo robô, com brilho) a partir de um FaceFrame.
enum FaceRenderer {
    static func draw(_ f: FaceFrame, in ctx: inout GraphicsContext, size: CGSize) {
        let W = size.width
        let H = size.height
        let base = min(W * 0.2, H * 0.40)
        let spacing = min(W * 0.19, base * 1.3)
        let cx = W / 2
        let cy = H / 2 - base * 0.08
        let col = Color(red: f.color.r, green: f.color.g, blue: f.color.b)
        let t = f.time
        let talkScale = 1 - 0.1 * f.talk * f.talkAmp
        let laughDy: CGFloat = f.emotion == .laugh ? CGFloat(sin(t * 18)) * base * 0.03 : 0
        let gx = f.gaze.x * base * 0.55
        let gy = -f.gaze.y * base * 0.35
        let glow = base * 0.10
        let sides: [CGFloat] = [-1, 1]

        if f.heart < 0.99 {
            ctx.drawLayer { layer in
                layer.opacity = Double(1 - f.heart)
                layer.addFilter(.shadow(color: col.opacity(0.85), radius: glow))
                layer.drawLayer { inner in
                    for side in sides {
                        let p = side < 0 ? f.left : f.right
                        let persp = 1 + 0.10 * f.gaze.x * side
                        let w = base * p.w * persp
                        let fullH = base * p.h * persp * talkScale
                        let h = max(base * 0.06, fullH * (1 - 0.92 * f.blink))
                        let ex = cx + side * spacing + gx
                        let ey = cy + gy + p.dy * base + laughDy
                        let rect = CGRect(x: ex - w / 2, y: ey - h / 2, width: w, height: h)
                        let radius = min(w, h) * 0.3
                        inner.fill(Path(roundedRect: rect, cornerRadius: radius, style: .continuous), with: .color(col))

                        // Pálpebra de cima (inclinada para bravo/triste).
                        let coverAtMinX = side < 0 ? p.topOut : p.topIn
                        let coverAtMaxX = side < 0 ? p.topIn : p.topOut
                        if coverAtMinX > 0.01 || coverAtMaxX > 0.01 {
                            var lid = Path()
                            lid.move(to: CGPoint(x: rect.minX - 8, y: rect.minY - 8))
                            lid.addLine(to: CGPoint(x: rect.maxX + 8, y: rect.minY - 8))
                            lid.addLine(to: CGPoint(x: rect.maxX + 8, y: rect.minY + h * coverAtMaxX))
                            lid.addLine(to: CGPoint(x: rect.minX - 8, y: rect.minY + h * coverAtMinX))
                            lid.closeSubpath()
                            var eraser = inner
                            eraser.blendMode = .destinationOut
                            eraser.fill(lid, with: .color(.black))
                        }

                        // Pálpebra de baixo curva (olho sorrindo).
                        if p.bottom > 0.01 {
                            let er = CGRect(x: rect.minX - w * 0.3, y: rect.maxY - h * p.bottom,
                                            width: w * 1.6, height: h * 1.4)
                            var eraser = inner
                            eraser.blendMode = .destinationOut
                            eraser.fill(Path(ellipseIn: er), with: .color(.black))
                        }
                    }
                }
            }
        }

        if f.heart > 0.01 {
            ctx.drawLayer { layer in
                layer.opacity = Double(f.heart)
                layer.addFilter(.shadow(color: col.opacity(0.85), radius: glow))
                let pulse = 1 + 0.08 * CGFloat(sin(t * 7))
                for side in sides {
                    let c = CGPoint(x: cx + side * spacing + gx, y: cy + gy)
                    layer.fill(heartPath(center: c, size: base * 1.05 * pulse), with: .color(col))
                }
            }
        }

        // Indicadores: ouvindo (anel), pensando (três pontinhos), dormindo (zzz).
        let indY = cy + base * 0.95
        switch f.mode {
        case .listening:
            let r = base * 0.09 * (1 + 0.25 * CGFloat(sin(t * 6)))
            let ring = CGRect(x: cx - r, y: indY - r, width: r * 2, height: r * 2)
            ctx.stroke(Path(ellipseIn: ring), with: .color(col.opacity(0.9)), lineWidth: max(2, base * 0.025))
        case .thinking:
            for i in 0..<3 {
                let ph = t * 6 - Double(i) * 0.6
                let lift = CGFloat(max(0, sin(ph))) * base * 0.06
                let dr = base * 0.04
                let x = cx + CGFloat(i - 1) * base * 0.16
                let dot = CGRect(x: x - dr, y: indY - lift - dr, width: dr * 2, height: dr * 2)
                ctx.fill(Path(ellipseIn: dot), with: .color(col.opacity(0.9)))
            }
        case .sleeping:
            for i in 0..<3 {
                let ph = (t * 0.45 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                let x = cx + spacing + base * 0.55 + CGFloat(ph) * base * 0.5
                let y = cy - base * 0.35 - CGFloat(ph) * base * 0.8
                let sz = base * (0.14 + 0.14 * CGFloat(ph))
                let z = Text("z").font(.system(size: sz, weight: .bold, design: .rounded)).foregroundColor(col.opacity(1 - ph))
                ctx.draw(z, at: CGPoint(x: x, y: y))
            }
        default:
            break
        }

        if f.dreamAlpha > 0.01 {
            drawDream(f, in: &ctx, cx: cx, cy: cy, base: base, spacing: spacing, col: col)
        }
    }

    /// Balão de sonho com uma imagem, à esquerda dos olhos.
    static func drawDream(_ f: FaceFrame, in ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat,
                          base: CGFloat, spacing: CGFloat, col: Color) {
        let a = Double(f.dreamAlpha)
        let bubble = CGPoint(x: cx - spacing - base * 0.95, y: cy - base * 0.55)
        let r = base * 0.42
        // Bolinhas que ligam a cabeça ao balão
        let start = CGPoint(x: cx - spacing - base * 0.35, y: cy - base * 0.15)
        for i in 0..<3 {
            let k = CGFloat(i + 1) / 4
            let p = CGPoint(x: start.x + (bubble.x - start.x) * k, y: start.y + (bubble.y - start.y) * k + r * 0.4 * k)
            let d = base * (0.04 + 0.025 * CGFloat(i))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - d, y: p.y - d, width: d * 2, height: d * 2)),
                     with: .color(col.opacity(0.55 * a)))
        }
        // Nuvem
        var cloud = Path()
        cloud.addEllipse(in: CGRect(x: bubble.x - r * 1.25, y: bubble.y - r * 0.8, width: r * 2.5, height: r * 1.6))
        cloud.addEllipse(in: CGRect(x: bubble.x - r * 1.0, y: bubble.y - r * 1.15, width: r * 1.2, height: r * 1.1))
        cloud.addEllipse(in: CGRect(x: bubble.x - r * 0.1, y: bubble.y - r * 1.05, width: r * 1.15, height: r * 1.0))
        ctx.fill(cloud, with: .color(col.opacity(0.16 * a)))
        // Imagem do sonho (flutuando de leve)
        let bob = CGFloat(sin(f.time * 2)) * r * 0.06
        let side = r * 1.05
        let rect = CGRect(x: bubble.x - side / 2, y: bubble.y - side / 2 + bob - r * 0.05, width: side, height: side)
        var img = ctx.resolve(Image(systemName: f.dreamSymbol))
        img.shading = .color(col.opacity(a))
        ctx.draw(img, in: rect)
    }

    static func heartPath(center c: CGPoint, size s: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y + 0.38 * s))
        p.addCurve(to: CGPoint(x: c.x - 0.5 * s, y: c.y - 0.08 * s),
                   control1: CGPoint(x: c.x - 0.15 * s, y: c.y + 0.22 * s),
                   control2: CGPoint(x: c.x - 0.5 * s, y: c.y + 0.12 * s))
        p.addCurve(to: CGPoint(x: c.x, y: c.y - 0.25 * s),
                   control1: CGPoint(x: c.x - 0.5 * s, y: c.y - 0.45 * s),
                   control2: CGPoint(x: c.x - 0.06 * s, y: c.y - 0.45 * s))
        p.addCurve(to: CGPoint(x: c.x + 0.5 * s, y: c.y - 0.08 * s),
                   control1: CGPoint(x: c.x + 0.06 * s, y: c.y - 0.45 * s),
                   control2: CGPoint(x: c.x + 0.5 * s, y: c.y - 0.45 * s))
        p.addCurve(to: CGPoint(x: c.x, y: c.y + 0.38 * s),
                   control1: CGPoint(x: c.x + 0.5 * s, y: c.y + 0.12 * s),
                   control2: CGPoint(x: c.x + 0.15 * s, y: c.y + 0.22 * s))
        p.closeSubpath()
        return p
    }
}

struct FaceView: View {
    let face: Face

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: false)) { timeline in
            Canvas { context, size in
                let frame = face.frame(at: timeline.date)
                FaceRenderer.draw(frame, in: &context, size: size)
            }
        }
        .background(Color.black)
    }
}
