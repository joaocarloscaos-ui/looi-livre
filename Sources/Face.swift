import SwiftUI

enum BotMode {
    case idle, listening, thinking, speaking, sleeping
}

enum Emotion: String, CaseIterable {
    case neutral, happy, laugh, sad, angry, surprised, scared, sleepy, sleeping
    case thinking, love, curious, confused, listening, annoyed, furious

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
        case "furioso", "muito bravo": return .furious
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
        case .furious:
            e.left = EyeParams(w: 1.05, h: 0.82, topIn: 0.6, topOut: 0.0, dy: 0.04)
            e.right = e.left
            e.tint = RGB(1.0, 0.08, 0.05)
            e.tintAmount = 1
        }
        return e
    }
}

/// Pequenas animações especiais (cenas).
enum FaceAct {
    case eat, toast, yawn, sneeze, whistle, dizzy, giggle, furious

    var duration: Double {
        switch self {
        case .eat: return 5.0
        case .toast: return 5.5
        case .yawn: return 2.6
        case .sneeze: return 2.2
        case .whistle: return 4.0
        case .dizzy: return 3.2
        case .giggle: return 2.0
        case .furious: return 4.5
        }
    }

    func emotion(at p: Double) -> Emotion {
        switch self {
        case .eat: return p < 0.25 ? .surprised : .happy
        case .toast: return p < 0.3 ? .happy : (p < 0.88 ? .laugh : .happy)
        case .yawn: return .sleepy
        case .sneeze: return p < 0.45 ? .surprised : (p < 0.7 ? .annoyed : .happy)
        case .whistle: return .happy
        case .dizzy: return .confused
        case .giggle: return .laugh
        case .furious: return .furious
        }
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
    var act: FaceAct?
    var actPhase: Double
    var actSymbol: String
    var chew: CGFloat
    var shake: CGFloat
    var time: Double
    var mode: BotMode
    var emotion: Emotion
}

/// Cérebro da animação: decide a expressão, piscadas, olhares e suaviza tudo quadro a quadro.
final class Face {
    var color = EyeColor.ciano.rgb
    var mirror = false
    /// Enfeite do dia (gorro de Natal, chapéu de festa...).
    var theme: FaceTheme = .none
    /// Escurece o rosto (de madrugada, dormindo).
    var dim = false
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
    private var act: FaceAct?
    private var actStart = Date.distantPast
    private var actSymbol = ""

    /// Toca uma cena especial (comer, brindar, bocejar...).
    func play(_ a: FaceAct, symbol: String = "") {
        if mode == .sleeping && a != .furious { return }
        act = a
        actStart = Date()
        actSymbol = symbol
    }

    var isActing: Bool {
        guard let a = act else { return false }
        return Date().timeIntervalSince(actStart) < a.duration
    }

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
        if let a = act {
            let e = Date().timeIntervalSince(actStart)
            if e < a.duration { return a.emotion(at: e / a.duration) }
        }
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

        // Cena especial em andamento
        var actNow: FaceAct?
        var phase = 0.0
        var chew: CGFloat = 0
        var shake: CGFloat = emo == .furious ? 1 : 0
        if let a = act {
            let e = now.timeIntervalSince(actStart)
            if e < a.duration {
                actNow = a
                phase = e / a.duration
                if a == .eat && phase > 0.28 && phase < 0.8 { chew = CGFloat(abs(sin(elapsed * 16))) }
                if a == .sneeze && phase > 0.45 && phase < 0.65 { shake = 1 }
            } else {
                act = nil
            }
        }

        return FaceFrame(left: left, right: right, gaze: gaze, blink: blink, color: curColor,
                         heart: heart, talk: talk, talkAmp: amp, dreamSymbol: dreamSymbol, dreamAlpha: dreamAlpha,
                         act: actNow, actPhase: phase, actSymbol: actSymbol, chew: chew, shake: shake,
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
        let talkScale = 1 - 0.1 * f.talk * f.talkAmp - 0.22 * f.chew
        let laughDy: CGFloat = f.emotion == .laugh ? CGFloat(sin(t * 18)) * base * 0.03 : 0
        let gx = f.gaze.x * base * 0.55 + CGFloat(sin(t * 70)) * base * 0.035 * f.shake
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
        if let a = f.act {
            drawAct(a, f, in: &ctx, size: size, cx: cx, cy: cy, base: base, spacing: spacing, col: col)
        }
    }

    private static func symbol(_ ctx: GraphicsContext, _ name: String, _ color: Color) -> GraphicsContext.ResolvedImage {
        var img = ctx.resolve(Image(systemName: name))
        img.shading = .color(color)
        return img
    }

    private static func lerp(_ a: CGPoint, _ b: CGPoint, _ k: Double) -> CGPoint {
        let t = CGFloat(max(0, min(1, k)))
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    private static func ease(_ k: Double) -> Double {
        let t = max(0, min(1, k))
        return t * t * (3 - 2 * t)
    }

    /// Desenha os objetos das cenas: comida, copo do brinde, notas musicais, estrelinhas, fumaça...
    static func drawAct(_ a: FaceAct, _ f: FaceFrame, in ctx: inout GraphicsContext, size: CGSize,
                        cx: CGFloat, cy: CGFloat, base: CGFloat, spacing: CGFloat, col: Color) {
        let p = f.actPhase
        let t = f.time
        let mouth = CGPoint(x: cx, y: cy + base * 0.9)
        switch a {
        case .eat:
            let name = f.actSymbol.isEmpty ? "bolt.fill" : f.actSymbol
            let tint: Color = name.contains("bolt") ? .yellow : (name.contains("carrot") ? .orange : (name.contains("battery") ? .green : .pink))
            let startP = CGPoint(x: cx + spacing * 1.5, y: size.height + base * 0.6)
            let pos = lerp(startP, mouth, ease(p / 0.25))
            var scale: CGFloat = 1
            if p > 0.3 { scale = 0.67 }
            if p > 0.45 { scale = 0.4 }
            if p > 0.6 { scale = 0.18 }
            if p > 0.75 { scale = 0 }
            if scale > 0 {
                let side = base * 0.7 * scale
                ctx.draw(symbol(ctx, name, tint), in: CGRect(x: pos.x - side / 2, y: pos.y - side / 2, width: side, height: side))
            }
            if p > 0.3 && p < 0.9 {
                for i in 0..<5 {
                    let k = (t * 1.6 + Double(i) * 0.2).truncatingRemainder(dividingBy: 1)
                    let x = mouth.x + CGFloat(i - 2) * base * 0.12
                    let y = mouth.y + CGFloat(k) * base * 0.6
                    let d = base * 0.025
                    ctx.fill(Path(ellipseIn: CGRect(x: x - d, y: y - d, width: d * 2, height: d * 2)),
                             with: .color(tint.opacity(1 - k)))
                }
            }
        case .toast:
            let name = f.actSymbol.isEmpty ? "wineglass.fill" : f.actSymbol
            let tint: Color = name.contains("mug") ? Color(red: 1, green: 0.78, blue: 0.2)
                : (name.contains("cup") ? Color(red: 0.75, green: 0.5, blue: 0.3) : Color(red: 0.85, green: 0.2, blue: 0.4))
            let startP = CGPoint(x: cx - spacing * 1.4, y: size.height + base * 0.6)
            let raised = CGPoint(x: cx - base * 0.35, y: cy + base * 0.75)
            var pos = lerp(startP, raised, ease(p / 0.3))
            var side = base * 0.8
            var angle = 0.0
            if p >= 0.3 && p < 0.45 {
                let k = (p - 0.3) / 0.15
                side *= 1 + 0.35 * CGFloat(sin(k * .pi))
            }
            if p >= 0.45 && p < 0.88 {
                angle = -40 * ease((p - 0.45) / 0.12)
                pos = lerp(raised, CGPoint(x: mouth.x - base * 0.15, y: mouth.y - base * 0.1), ease((p - 0.45) / 0.12))
            }
            if p >= 0.88 {
                pos = lerp(raised, startP, ease((p - 0.88) / 0.12))
            }
            var layer = ctx
            layer.translateBy(x: pos.x, y: pos.y)
            layer.rotate(by: .degrees(angle))
            layer.draw(symbol(ctx, name, tint), in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
            if p >= 0.3 && p < 0.5 {
                let k = (p - 0.3) / 0.2
                for i in 0..<8 {
                    let ang = Double(i) / 8 * 2 * .pi
                    let dist = base * (0.3 + 0.6 * CGFloat(k))
                    let sp = CGPoint(x: raised.x + CGFloat(cos(ang)) * dist, y: raised.y - base * 0.3 + CGFloat(sin(ang)) * dist)
                    let s = base * 0.16
                    ctx.draw(symbol(ctx, "sparkle", Color.yellow.opacity(1 - k)), in: CGRect(x: sp.x - s / 2, y: sp.y - s / 2, width: s, height: s))
                }
            }
        case .yawn:
            let open = CGFloat(sin(min(1, max(0, (p - 0.1) / 0.7)) * .pi))
            let h = base * 0.4 * open
            let w = base * 0.32 * (0.6 + 0.4 * open)
            if h > 1 {
                ctx.stroke(Path(ellipseIn: CGRect(x: mouth.x - w / 2, y: mouth.y - h / 2, width: w, height: h)),
                           with: .color(col.opacity(0.9)), lineWidth: max(2, base * 0.03))
            }
        case .sneeze:
            if p > 0.45 && p < 0.95 {
                let k = (p - 0.45) / 0.5
                let txt = Text("Atchim!").font(.system(size: base * (0.25 + 0.15 * CGFloat(min(1, k * 3))), weight: .heavy, design: .rounded))
                    .foregroundColor(col.opacity(1 - k * 0.8))
                ctx.draw(txt, at: CGPoint(x: mouth.x + base * 0.6, y: mouth.y - base * 0.1))
            }
        case .whistle:
            for i in 0..<4 {
                let k = (p * 2.2 - Double(i) * 0.25)
                guard k > 0 && k < 1 else { continue }
                let x = mouth.x + base * 0.3 + CGFloat(sin(k * 6 + Double(i))) * base * 0.2 + CGFloat(k) * base * 0.6
                let y = mouth.y - CGFloat(k) * base * 1.3
                let s = base * 0.28
                ctx.draw(symbol(ctx, i % 2 == 0 ? "music.note" : "music.quarternote.3", col.opacity(1 - k)),
                         in: CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s))
            }
        case .dizzy:
            for i in 0..<4 {
                let ang = t * 4 + Double(i) * .pi / 2
                let x = cx + CGFloat(cos(ang)) * base * 1.1
                let y = cy - base * 0.95 + CGFloat(sin(ang)) * base * 0.22
                let s = base * 0.2
                ctx.draw(symbol(ctx, "star.fill", Color.yellow), in: CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s))
            }
        case .giggle:
            break
        case .furious:
            for i in 0..<4 {
                let k = (t * 0.9 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1)
                let side: CGFloat = i % 2 == 0 ? -1 : 1
                let x = cx + side * (spacing + base * 0.45) + side * CGFloat(k) * base * 0.3
                let y = cy - base * 0.7 - CGFloat(k) * base * 0.8
                let s = base * (0.22 + 0.25 * CGFloat(k))
                ctx.draw(symbol(ctx, "cloud.fill", Color.white.opacity(0.7 * (1 - k))), in: CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s))
            }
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
                ThemeRenderer.draw(face.theme, time: frame.time, gazeX: frame.gaze.x, in: &context, size: size)
                if face.dim {
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.65)))
                }
            }
        }
        .background(Color.black)
    }
}
