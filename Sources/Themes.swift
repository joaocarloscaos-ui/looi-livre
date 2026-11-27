import SwiftUI

/// Enfeites do rosto conforme a data: gorro de Natal, chapéu de festa, chapéu de palha...
enum FaceTheme: String, CaseIterable, Identifiable {
    case none, christmas, newYear, carnaval, junina, halloween, birthday

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "Nenhum"
        case .christmas: return "Natal"
        case .newYear: return "Ano Novo"
        case .carnaval: return "Carnaval"
        case .junina: return "Festa Junina"
        case .halloween: return "Halloween"
        case .birthday: return "Aniversário"
        }
    }

    /// Escolhe o tema do dia. choice: "auto", "none" ou o nome de um tema.
    static func current(choice: String, birthday: String, date: Date = Date()) -> FaceTheme {
        if choice != "auto" { return FaceTheme(rawValue: choice) ?? .none }
        let cal = Calendar.current
        let day = cal.component(.day, from: date)
        let month = cal.component(.month, from: date)
        if isBirthday(birthday, date: date) { return .birthday }
        if (month == 12 && day == 31) || (month == 1 && day == 1) { return .newYear }
        if month == 12 { return .christmas }
        if month == 10 && day >= 28 { return .halloween }
        if month == 6 { return .junina }
        let year = cal.component(.year, from: date)
        if let easter = easterSunday(year) {
            let start = cal.date(byAdding: .day, value: -51, to: easter) ?? easter
            let end = cal.date(byAdding: .day, value: -45, to: easter) ?? easter
            let today = cal.startOfDay(for: date)
            if today >= start && today < end { return .carnaval }
        }
        return .none
    }

    /// Aniversário no formato "dd/MM" (ex.: 15/03).
    static func isBirthday(_ s: String, date: Date = Date()) -> Bool {
        let parts = s.split(whereSeparator: { $0 == "/" || $0 == "-" || $0 == "." }).compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count >= 2 else { return false }
        let cal = Calendar.current
        return cal.component(.day, from: date) == parts[0] && cal.component(.month, from: date) == parts[1]
    }

    /// Domingo de Páscoa (algoritmo de Meeus/Jones/Butcher).
    static func easterSunday(_ y: Int) -> Date? {
        let a = y % 19, b = y / 100, c = y % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = ((h + l - 7 * m + 114) % 31) + 1
        return Calendar.current.date(from: DateComponents(year: y, month: month, day: day))
    }
}

/// Desenha os enfeites por cima dos olhos.
enum ThemeRenderer {
    static func draw(_ theme: FaceTheme, time t: Double, gazeX: CGFloat, in ctx: inout GraphicsContext, size: CGSize) {
        guard theme != .none else { return }
        let W = size.width
        let H = size.height
        let base = min(W * 0.2, H * 0.40)
        let cx = W / 2 + gazeX * base * 0.15
        let cy = H / 2 - base * 0.08
        let brimY = cy - base * 0.66

        switch theme {
        case .none:
            break
        case .christmas:
            santaHat(&ctx, cx: cx, brimY: brimY, base: base, t: t)
            snow(&ctx, size: size, t: t)
        case .newYear:
            partyHat(&ctx, cx: cx, brimY: brimY, base: base, colors: [Color(red: 1, green: 0.84, blue: 0.2), Color(white: 0.95)])
            confetti(&ctx, size: size, t: t, gold: true)
        case .birthday:
            partyHat(&ctx, cx: cx, brimY: brimY, base: base, colors: [Color(red: 1, green: 0.35, blue: 0.6), Color(red: 0.3, green: 0.8, blue: 1)])
            confetti(&ctx, size: size, t: t, gold: false)
        case .carnaval:
            confetti(&ctx, size: size, t: t, gold: false)
            streamers(&ctx, size: size, t: t)
        case .junina:
            strawHat(&ctx, cx: cx, brimY: brimY, base: base)
            flags(&ctx, size: size, t: t)
        case .halloween:
            witchHat(&ctx, cx: cx, brimY: brimY, base: base)
            bats(&ctx, size: size, t: t)
        }
    }

    private static func rand(_ i: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: i &* 7919 &+ salt &* 104729 &+ 12345)
        x ^= x >> 13
        x = x &* 0x5bd1e995
        x ^= x >> 15
        return Double(x % 10000) / 10000
    }

    private static func santaHat(_ ctx: inout GraphicsContext, cx: CGFloat, brimY: CGFloat, base: CGFloat, t: Double) {
        let red = Color(red: 0.88, green: 0.12, blue: 0.16)
        let sway = CGFloat(sin(t * 1.3)) * base * 0.05
        var hat = Path()
        hat.move(to: CGPoint(x: cx - base * 0.85, y: brimY))
        hat.addQuadCurve(to: CGPoint(x: cx + base * 0.9 + sway, y: brimY - base * 0.55),
                         control: CGPoint(x: cx - base * 0.2, y: brimY - base * 0.95))
        hat.addQuadCurve(to: CGPoint(x: cx + base * 0.85, y: brimY),
                         control: CGPoint(x: cx + base * 0.55, y: brimY - base * 0.35))
        hat.closeSubpath()
        ctx.fill(hat, with: .color(red))
        let brim = CGRect(x: cx - base * 0.95, y: brimY - base * 0.12, width: base * 1.9, height: base * 0.24)
        ctx.fill(Path(roundedRect: brim, cornerRadius: base * 0.12), with: .color(.white))
        let r = base * 0.13
        ctx.fill(Path(ellipseIn: CGRect(x: cx + base * 0.9 + sway - r, y: brimY - base * 0.55 - r, width: r * 2, height: r * 2)),
                 with: .color(.white))
    }

    private static func partyHat(_ ctx: inout GraphicsContext, cx: CGFloat, brimY: CGFloat, base: CGFloat, colors: [Color]) {
        let w = base * 0.75
        let h = base * 0.75
        var cone = Path()
        cone.move(to: CGPoint(x: cx - w / 2, y: brimY))
        cone.addLine(to: CGPoint(x: cx, y: brimY - h))
        cone.addLine(to: CGPoint(x: cx + w / 2, y: brimY))
        cone.closeSubpath()
        ctx.fill(cone, with: .color(colors[0]))
        // Listras
        var stripes = ctx
        stripes.clip(to: cone)
        for i in 0..<5 {
            let y = brimY - h * CGFloat(i) / 5 - h * 0.08
            var band = Path()
            band.move(to: CGPoint(x: cx - w, y: y))
            band.addLine(to: CGPoint(x: cx + w, y: y - h * 0.2))
            stripes.stroke(band, with: .color(colors[1]), lineWidth: base * 0.06)
        }
        let r = base * 0.1
        ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: brimY - h - r, width: r * 2, height: r * 2)), with: .color(colors[1]))
    }

    private static func strawHat(_ ctx: inout GraphicsContext, cx: CGFloat, brimY: CGFloat, base: CGFloat) {
        let straw = Color(red: 0.93, green: 0.78, blue: 0.42)
        let dark = Color(red: 0.62, green: 0.43, blue: 0.18)
        let brim = CGRect(x: cx - base * 1.35, y: brimY - base * 0.14, width: base * 2.7, height: base * 0.28)
        ctx.fill(Path(ellipseIn: brim), with: .color(straw))
        let crown = CGRect(x: cx - base * 0.6, y: brimY - base * 0.62, width: base * 1.2, height: base * 0.6)
        ctx.fill(Path(roundedRect: crown, cornerRadius: base * 0.25), with: .color(straw))
        ctx.fill(Path(CGRect(x: crown.minX, y: brimY - base * 0.2, width: crown.width, height: base * 0.09)),
                 with: .color(Color(red: 0.85, green: 0.2, blue: 0.2)))
        for i in 0..<6 {
            let x = crown.minX + crown.width * CGFloat(i + 1) / 7
            var line = Path()
            line.move(to: CGPoint(x: x, y: crown.minY + base * 0.08))
            line.addLine(to: CGPoint(x: x, y: brimY - base * 0.22))
            ctx.stroke(line, with: .color(dark.opacity(0.5)), lineWidth: 1.5)
        }
    }

    private static func witchHat(_ ctx: inout GraphicsContext, cx: CGFloat, brimY: CGFloat, base: CGFloat) {
        let purple = Color(red: 0.42, green: 0.2, blue: 0.6)
        let orange = Color(red: 1, green: 0.55, blue: 0.1)
        let brim = CGRect(x: cx - base * 1.2, y: brimY - base * 0.1, width: base * 2.4, height: base * 0.22)
        ctx.fill(Path(ellipseIn: brim), with: .color(purple))
        var cone = Path()
        cone.move(to: CGPoint(x: cx - base * 0.55, y: brimY))
        cone.addQuadCurve(to: CGPoint(x: cx + base * 0.5, y: brimY - base * 1.0),
                          control: CGPoint(x: cx - base * 0.2, y: brimY - base * 0.7))
        cone.addQuadCurve(to: CGPoint(x: cx + base * 0.55, y: brimY),
                          control: CGPoint(x: cx + base * 0.25, y: brimY - base * 0.4))
        cone.closeSubpath()
        ctx.fill(cone, with: .color(purple))
        ctx.fill(Path(CGRect(x: cx - base * 0.5, y: brimY - base * 0.2, width: base * 1.0, height: base * 0.1)),
                 with: .color(orange))
    }

    private static func confetti(_ ctx: inout GraphicsContext, size: CGSize, t: Double, gold: Bool) {
        let palette: [Color] = gold
            ? [Color(red: 1, green: 0.84, blue: 0.2), .white, Color(red: 1, green: 0.7, blue: 0.3)]
            : [.pink, .yellow, .green, .cyan, .orange, .purple]
        for i in 0..<40 {
            let speed = 0.05 + rand(i, 1) * 0.08
            let y = CGFloat((rand(i, 2) + t * speed).truncatingRemainder(dividingBy: 1)) * (size.height + 20) - 10
            let x = CGFloat(rand(i, 3)) * size.width + CGFloat(sin(t * 1.5 + Double(i))) * 12
            let s = CGFloat(3 + rand(i, 4) * 5)
            var piece = ctx
            piece.translateBy(x: x, y: y)
            piece.rotate(by: .radians(t * 3 + Double(i)))
            piece.fill(Path(CGRect(x: -s / 2, y: -s / 4, width: s, height: s / 2)),
                       with: .color(palette[i % palette.count].opacity(0.85)))
        }
    }

    private static func snow(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        for i in 0..<30 {
            let speed = 0.03 + rand(i, 5) * 0.04
            let y = CGFloat((rand(i, 6) + t * speed).truncatingRemainder(dividingBy: 1)) * (size.height + 10) - 5
            let x = CGFloat(rand(i, 7)) * size.width + CGFloat(sin(t + Double(i))) * 10
            let r = CGFloat(1.5 + rand(i, 8) * 2.5)
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.7)))
        }
    }

    private static func streamers(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let colors: [Color] = [.pink, .yellow, .green, .cyan]
        for i in 0..<4 {
            var p = Path()
            let x0 = size.width * CGFloat(i + 1) / 5
            p.move(to: CGPoint(x: x0, y: 0))
            for k in 1...12 {
                let y = CGFloat(k) * size.height * 0.03
                let x = x0 + CGFloat(sin(Double(k) * 1.2 + t * 2 + Double(i))) * 14
                p.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.stroke(p, with: .color(colors[i].opacity(0.8)), lineWidth: 3)
        }
    }

    private static func flags(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let colors: [Color] = [.red, .yellow, .green, .blue, .orange, .pink]
        let n = 14
        var line = Path()
        for i in 0...n {
            let x = size.width * CGFloat(i) / CGFloat(n)
            let y = 10 + sin(Double(i) / Double(n) * .pi) * 22
            if i == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.stroke(line, with: .color(.white.opacity(0.5)), lineWidth: 1.5)
        for i in 0..<n {
            let x = size.width * (CGFloat(i) + 0.5) / CGFloat(n)
            let y = 10 + sin((Double(i) + 0.5) / Double(n) * .pi) * 22
            let sway = CGFloat(sin(t * 2 + Double(i))) * 3
            var tri = Path()
            tri.move(to: CGPoint(x: x - 12, y: y))
            tri.addLine(to: CGPoint(x: x + 12, y: y))
            tri.addLine(to: CGPoint(x: x + sway, y: y + 22))
            tri.closeSubpath()
            ctx.fill(tri, with: .color(colors[i % colors.count].opacity(0.85)))
        }
    }

    private static func bats(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        for i in 0..<3 {
            let k = (t * 0.06 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            let x = CGFloat(k) * (size.width + 80) - 40
            let y = size.height * (0.12 + 0.1 * CGFloat(i)) + CGFloat(sin(t * 2 + Double(i))) * 12
            let flap = CGFloat(abs(sin(t * 10 + Double(i)))) * 10
            var bat = Path()
            bat.move(to: CGPoint(x: x, y: y))
            bat.addQuadCurve(to: CGPoint(x: x - 22, y: y - flap), control: CGPoint(x: x - 10, y: y - 12))
            bat.addQuadCurve(to: CGPoint(x: x, y: y + 6), control: CGPoint(x: x - 12, y: y + 2))
            bat.addQuadCurve(to: CGPoint(x: x + 22, y: y - flap), control: CGPoint(x: x + 12, y: y + 2))
            bat.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x + 10, y: y - 12))
            ctx.fill(bat, with: .color(Color(red: 0.55, green: 0.35, blue: 0.75).opacity(0.8)))
        }
    }
}
