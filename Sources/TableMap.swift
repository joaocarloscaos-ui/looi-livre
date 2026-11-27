import Foundation
import Combine
import CoreMotion
import SwiftUI

/// Direção do robô medida pelo giroscópio do iPhone (que está encaixado no robô).
/// Gira para a esquerda (anti-horário visto de cima) = ângulo positivo.
final class HeadingSensor {
    private let mm = CMMotionManager()
    private(set) var heading: Double = 0
    private var last: TimeInterval?
    var sign: Double = 1

    var available: Bool { mm.isDeviceMotionAvailable }
    var running: Bool { mm.isDeviceMotionActive }

    func start() {
        guard mm.isDeviceMotionAvailable, !mm.isDeviceMotionActive else { return }
        last = nil
        mm.deviceMotionUpdateInterval = 1.0 / 60.0
        mm.startDeviceMotionUpdates(to: OperationQueue.main) { [weak self] m, _ in
            guard let self = self, let m = m else { return }
            let g = m.gravity
            let r = m.rotationRate
            let gn = sqrt(g.x * g.x + g.y * g.y + g.z * g.z)
            guard gn > 0.1 else { return }
            // Velocidade de giro em volta do eixo vertical (para cima = contra a gravidade).
            let w = -(r.x * g.x + r.y * g.y + r.z * g.z) / gn
            if let l = self.last {
                let dt = m.timestamp - l
                if dt > 0 && dt < 0.2 { self.heading += self.sign * w * dt }
            }
            self.last = m.timestamp
        }
    }

    func stop() {
        if mm.isDeviceMotionActive { mm.stopDeviceMotionUpdates() }
        last = nil
    }

    func reset(to h: Double = 0) {
        heading = h
    }

    func flipSign() {
        sign = -sign
        heading = -heading
    }
}

/// Mapa da mesa: células de 4 cm visitadas, bordas (beiradas) e obstáculos.
final class TableMap: ObservableObject {
    struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    static let cellCM = 4.0

    @Published private(set) var visited: Set<Cell> = []
    @Published private(set) var edges: Set<Cell> = []
    @Published private(set) var obstacles: Set<Cell> = []
    @Published private(set) var poseX = 0.0
    @Published private(set) var poseY = 0.0
    @Published private(set) var poseH = 0.0
    @Published private(set) var trail: [CGPoint] = []
    @Published var status = ""

    init() {
        load()
    }

    static func cell(_ x: Double, _ y: Double) -> Cell {
        Cell(x: Int((x / cellCM).rounded(.down)), y: Int((y / cellCM).rounded(.down)))
    }

    func reset() {
        visited = []
        edges = []
        obstacles = []
        trail = []
        poseX = 0
        poseY = 0
        poseH = 0
    }

    func setPose(x: Double, y: Double, h: Double) {
        poseX = x
        poseY = y
        poseH = h
        // Marca a área que o corpo do robô cobre (raio ~5 cm).
        let c = TableMap.cell(x, y)
        var v = visited
        for dx in -1...1 {
            for dy in -1...1 {
                v.insert(Cell(x: c.x + dx, y: c.y + dy))
            }
        }
        if v.count != visited.count { visited = v }
        if let lastP = trail.last {
            if hypot(Double(lastP.x) - x, Double(lastP.y) - y) > 2 { trail.append(CGPoint(x: x, y: y)) }
        } else {
            trail.append(CGPoint(x: x, y: y))
        }
        if trail.count > 1500 { trail.removeFirst(trail.count - 1500) }
    }

    func markEdge(x: Double, y: Double) {
        edges.insert(TableMap.cell(x, y))
    }

    func markObstacle(x: Double, y: Double) {
        obstacles.insert(TableMap.cell(x, y))
    }

    func isBlocked(_ c: Cell) -> Bool {
        for dx in -1...1 {
            for dy in -1...1 {
                let n = Cell(x: c.x + dx, y: c.y + dy)
                if edges.contains(n) || obstacles.contains(n) { return true }
            }
        }
        return false
    }

    /// Nota de uma direção: quantas células novas dá para visitar antes de bater numa borda.
    func score(fromX x: Double, y: Double, heading h: Double, range: Double = 70) -> (fresh: Int, free: Double) {
        var fresh = 0
        var d = 6.0
        while d <= range {
            let px = x + cos(h) * d
            let py = y + sin(h) * d
            let c = TableMap.cell(px, py)
            if isBlocked(c) { return (fresh, d) }
            if !visited.contains(c) { fresh += 1 }
            d += TableMap.cellCM
        }
        return (fresh, range)
    }

    /// Tamanho estimado da mesa (pelos eixos principais das bordas).
    var size: (w: Double, d: Double)? {
        let pts = edges.map { (Double($0.x) * TableMap.cellCM, Double($0.y) * TableMap.cellCM) }
        guard pts.count >= 6 else { return nil }
        let mx = pts.map { $0.0 }.reduce(0, +) / Double(pts.count)
        let my = pts.map { $0.1 }.reduce(0, +) / Double(pts.count)
        var sxx = 0.0, syy = 0.0, sxy = 0.0
        for p in pts {
            sxx += (p.0 - mx) * (p.0 - mx)
            syy += (p.1 - my) * (p.1 - my)
            sxy += (p.0 - mx) * (p.1 - my)
        }
        let a = 0.5 * atan2(2 * sxy, sxx - syy)
        var minU = Double.infinity, maxU = -Double.infinity, minV = Double.infinity, maxV = -Double.infinity
        for p in pts {
            let u = (p.0 - mx) * cos(a) + (p.1 - my) * sin(a)
            let v = -(p.0 - mx) * sin(a) + (p.1 - my) * cos(a)
            minU = min(minU, u); maxU = max(maxU, u)
            minV = min(minV, v); maxV = max(maxV, v)
        }
        let w = maxU - minU + TableMap.cellCM
        let d = maxV - minV + TableMap.cellCM
        guard w > 12 && d > 12 else { return nil }
        return (max(w, d), min(w, d))
    }

    /// Centro da área conhecida (bordas, ou o que foi visitado).
    var center: (x: Double, y: Double)? {
        let src = edges.count >= 6 ? edges : visited
        guard !src.isEmpty else { return nil }
        let xs = src.map { Double($0.x) }
        let ys = src.map { Double($0.y) }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
        return ((x0 + x1) / 2 * TableMap.cellCM + TableMap.cellCM / 2, (y0 + y1) / 2 * TableMap.cellCM + TableMap.cellCM / 2)
    }

    var areaCM2: Double { Double(visited.count) * TableMap.cellCM * TableMap.cellCM }

    var summary: String {
        if let s = size {
            return "a mesa tem mais ou menos \(Int(s.w.rounded())) por \(Int(s.d.rounded())) centímetros"
        }
        if visited.isEmpty { return "ainda não mapeei a mesa" }
        return "andei por uns \(Int((areaCM2 / 100).rounded())) decímetros quadrados, mas ainda não achei as bordas todas"
    }

    // MARK: Guardar

    func save() {
        let d = UserDefaults.standard
        d.set(visited.map { [$0.x, $0.y] }, forKey: "map.visited")
        d.set(edges.map { [$0.x, $0.y] }, forKey: "map.edges")
        d.set(obstacles.map { [$0.x, $0.y] }, forKey: "map.obstacles")
    }

    private func load() {
        let d = UserDefaults.standard
        func cells(_ k: String) -> Set<Cell> {
            let arr = d.array(forKey: k) as? [[Int]] ?? []
            return Set(arr.compactMap { $0.count == 2 ? Cell(x: $0[0], y: $0[1]) : nil })
        }
        visited = cells("map.visited")
        edges = cells("map.edges")
        obstacles = cells("map.obstacles")
    }
}

/// Desenho do mapa da mesa.
struct TableMapView: View {
    @ObservedObject var map: TableMap

    var body: some View {
        Canvas { ctx, size in
            let all = map.visited.union(map.edges).union(map.obstacles)
            let pose = TableMap.cell(map.poseX, map.poseY)
            let xs = all.map { $0.x } + [pose.x]
            let ys = all.map { $0.y } + [pose.y]
            let minX = (xs.min() ?? 0) - 2, maxX = (xs.max() ?? 0) + 2
            let minY = (ys.min() ?? 0) - 2, maxY = (ys.max() ?? 0) + 2
            let cols = CGFloat(maxX - minX + 1)
            let rows = CGFloat(maxY - minY + 1)
            let s = min(size.width / cols, size.height / rows)
            let ox = (size.width - cols * s) / 2
            let oy = (size.height - rows * s) / 2
            // y do mapa cresce para cima; na tela, para baixo.
            func rect(_ c: TableMap.Cell) -> CGRect {
                CGRect(x: ox + CGFloat(c.x - minX) * s, y: oy + CGFloat(maxY - c.y) * s, width: s, height: s)
            }
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: ox + (CGFloat(x / TableMap.cellCM) - CGFloat(minX)) * s,
                        y: oy + (CGFloat(maxY) + 1 - CGFloat(y / TableMap.cellCM)) * s)
            }
            for c in map.visited { ctx.fill(Path(rect(c)), with: .color(Color.cyan.opacity(0.25))) }
            for c in map.obstacles { ctx.fill(Path(rect(c)), with: .color(.orange)) }
            for c in map.edges { ctx.fill(Path(rect(c)), with: .color(.red)) }
            if map.trail.count > 1 {
                var p = Path()
                p.move(to: point(Double(map.trail[0].x), Double(map.trail[0].y)))
                for t in map.trail.dropFirst() { p.addLine(to: point(Double(t.x), Double(t.y))) }
                ctx.stroke(p, with: .color(.white.opacity(0.35)), lineWidth: 1)
            }
            // Robô (seta na direção em que está virado).
            let c = point(map.poseX, map.poseY)
            let r = max(6, s * 1.5)
            let h = CGFloat(map.poseH)
            var arrow = Path()
            arrow.move(to: CGPoint(x: c.x + cos(h) * r, y: c.y - sin(h) * r))
            arrow.addLine(to: CGPoint(x: c.x + cos(h + 2.5) * r * 0.7, y: c.y - sin(h + 2.5) * r * 0.7))
            arrow.addLine(to: CGPoint(x: c.x + cos(h - 2.5) * r * 0.7, y: c.y - sin(h - 2.5) * r * 0.7))
            arrow.closeSubpath()
            ctx.fill(arrow, with: .color(.green))
        }
        .background(Color.black.opacity(0.85))
        .cornerRadius(10)
    }
}
