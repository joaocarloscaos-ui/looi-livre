import Foundation
import AVFoundation

/// Efeitos sonoros gerados pelo próprio app (sem arquivos de áudio, sem direitos autorais).
final class SoundFX: NSObject, AVAudioPlayerDelegate {
    enum Kind: String {
        case clink, gulp, chew, grr, sneeze, yawn, whistle, giggle, pop, ahh
        case pad0, pad1, pad2, pad3, fail, levelUp, alarm, shutter, tick, win
    }

    var enabled = true
    /// Quando tocou o último som (para não confundir com sons do ambiente).
    private(set) var lastPlay = Date.distantPast
    private var cache: [Kind: Data] = [:]
    private var players: [AVAudioPlayer] = []
    private let rate = 24000.0
    private var seed: UInt32 = 12345

    func play(_ k: Kind, volume: Float = 0.8, force: Bool = false) {
        guard enabled || force else { return }
        lastPlay = Date()
        let data: Data
        if let c = cache[k] {
            data = c
        } else {
            data = make(k)
            cache[k] = data
        }
        try? AudioSessionHelper.activate()
        guard let p = try? AVAudioPlayer(data: data) else { return }
        p.volume = volume
        p.delegate = self
        p.prepareToPlay()
        p.play()
        players.append(p)
    }

    /// Toca um som depois de um tempo (para combinar com a animação).
    func play(_ k: Kind, after delay: TimeInterval, volume: Float = 0.8) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.play(k, volume: volume)
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.players.removeAll { $0 === player }
        }
    }

    // MARK: Síntese

    private func noise() -> Double {
        seed = seed &* 1664525 &+ 1013904223
        return Double(seed) / Double(UInt32.max) * 2 - 1
    }

    private func make(_ k: Kind) -> Data {
        var buf: [Double] = []

        func silence(_ dur: Double) {
            buf.append(contentsOf: [Double](repeating: 0, count: Int(dur * rate)))
        }

        /// Acrescenta um som cuja frequência e volume mudam com o tempo.
        func tone(_ dur: Double, freq: (Double) -> Double, amp: (Double) -> Double, noiseMix: Double = 0) {
            let n = Int(dur * rate)
            var phase = 0.0
            for i in 0..<n {
                let t = Double(i) / rate
                let u = t / dur
                phase += 2 * .pi * freq(u) / rate
                let v = sin(phase) * (1 - noiseMix) + noise() * noiseMix
                buf.append(v * amp(u))
            }
        }

        /// Mistura (soma) um som começando num ponto do buffer.
        func mix(at start: Double, _ samples: [Double]) {
            let s = Int(start * rate)
            if buf.count < s + samples.count {
                buf.append(contentsOf: [Double](repeating: 0, count: s + samples.count - buf.count))
            }
            for i in 0..<samples.count { buf[s + i] += samples[i] }
        }

        func bell(_ dur: Double, _ f: Double) -> [Double] {
            let n = Int(dur * rate)
            return (0..<n).map { i -> Double in
                let t = Double(i) / rate
                let env = exp(-t * 9)
                return (sin(2 * .pi * f * t) * 0.5 + sin(2 * .pi * f * 1.5 * t) * 0.3 + sin(2 * .pi * f * 2 * t) * 0.2) * env * 0.6
            }
        }

        switch k {
        case .clink:
            silence(0.6)
            mix(at: 0, bell(0.5, 2637))
            mix(at: 0.13, bell(0.45, 2794))
        case .gulp:
            for _ in 0..<3 {
                tone(0.12, freq: { 420 - 240 * $0 }, amp: { sin($0 * .pi) * 0.7 })
                silence(0.12)
            }
        case .chew:
            for _ in 0..<5 {
                tone(0.07, freq: { _ in 160 }, amp: { sin($0 * .pi) * 0.5 }, noiseMix: 0.5)
                silence(0.09)
            }
        case .grr:
            let n = Int(0.8 * rate)
            for i in 0..<n {
                let t = Double(i) / rate
                let u = t / 0.8
                var v = 0.0
                for h in 1...6 { v += sin(2 * .pi * 85 * Double(h) * t) / Double(h) }
                let trem = 0.6 + 0.4 * sin(2 * .pi * 22 * t)
                let env = min(1, u * 8) * min(1, (1 - u) * 5)
                buf.append(v * 0.35 * trem * env)
            }
        case .sneeze:
            tone(0.4, freq: { 300 + 350 * $0 }, amp: { min(1, $0 * 3) * 0.3 })
            silence(0.05)
            tone(0.3, freq: { _ in 400 }, amp: { exp(-$0 * 4) * 0.8 }, noiseMix: 0.85)
        case .yawn:
            tone(1.0, freq: { u in 520 - 260 * u + 12 * sin(u * 30) }, amp: { sin($0 * .pi) * 0.35 })
        case .whistle:
            let notes = [1047.0, 1175, 1319, 1568, 1760, 2093]
            var last = -1
            for _ in 0..<6 {
                var idx = Int.random(in: 0..<notes.count)
                if idx == last { idx = (idx + 1) % notes.count }
                last = idx
                let f = notes[idx]
                tone(0.19, freq: { u in f + 8 * sin(u * 40) }, amp: { min(1, $0 * 10) * min(1, (1 - $0) * 6) * 0.35 })
                silence(0.03)
            }
        case .giggle:
            for i in 0..<6 {
                let f = i % 2 == 0 ? 950.0 : 1200.0
                tone(0.06, freq: { u in f - 150 * u }, amp: { sin($0 * .pi) * 0.4 })
                silence(0.05)
            }
        case .pop:
            tone(0.07, freq: { 900 - 300 * $0 }, amp: { sin($0 * .pi) * 0.5 })
        case .ahh:
            tone(0.7, freq: { u in 330 - 60 * u }, amp: { sin($0 * .pi) * 0.3 })
        case .pad0, .pad1, .pad2, .pad3:
            // Notas do jogo da memória (verde, vermelho, amarelo, azul).
            let f: Double = k == .pad0 ? 415 : (k == .pad1 ? 310 : (k == .pad2 ? 252 : 209))
            tone(0.38, freq: { _ in f }, amp: { min(1, $0 * 20) * min(1, (1 - $0) * 8) * 0.55 })
        case .fail:
            tone(0.6, freq: { u in 140 - 50 * u }, amp: { min(1, (1 - $0) * 4) * 0.5 }, noiseMix: 0.15)
        case .levelUp:
            for f in [523.0, 659, 784, 1047] {
                tone(0.11, freq: { _ in f }, amp: { min(1, $0 * 15) * min(1, (1 - $0) * 6) * 0.45 })
            }
            tone(0.3, freq: { _ in 1319 }, amp: { exp(-$0 * 3) * 0.45 })
        case .win:
            for f in [784.0, 988, 1175, 1568, 1175, 1568] {
                tone(0.1, freq: { _ in f }, amp: { min(1, $0 * 15) * min(1, (1 - $0) * 6) * 0.4 })
            }
        case .alarm:
            for _ in 0..<3 {
                tone(0.14, freq: { _ in 1480 }, amp: { min(1, $0 * 20) * min(1, (1 - $0) * 10) * 0.6 })
                silence(0.06)
                tone(0.14, freq: { _ in 1175 }, amp: { min(1, $0 * 20) * min(1, (1 - $0) * 10) * 0.6 })
                silence(0.1)
            }
        case .shutter:
            tone(0.05, freq: { _ in 2000 }, amp: { exp(-$0 * 6) * 0.7 }, noiseMix: 0.9)
            silence(0.04)
            tone(0.07, freq: { _ in 1500 }, amp: { exp(-$0 * 5) * 0.6 }, noiseMix: 0.9)
        case .tick:
            tone(0.06, freq: { _ in 1760 }, amp: { exp(-$0 * 5) * 0.5 })
        }

        var pcm = Data(capacity: buf.count * 2)
        for v in buf {
            let s = Int16(max(-1, min(1, v * 0.9)) * 32767)
            withUnsafeBytes(of: s.littleEndian) { pcm.append(contentsOf: $0) }
        }
        return Voice.wav(pcm, rate: Int(rate))
    }
}
