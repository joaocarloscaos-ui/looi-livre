import Foundation
import AVFoundation
import SoundAnalysis

/// Escuta os sons do ambiente (música, palmas, risadas, cachorro, gato, bebê chorando, campainha,
/// barulho alto) usando o classificador de sons do próprio iPhone. Nada sai do aparelho.
final class SoundSense: NSObject, SNResultsObserving {
    /// Rótulo do som e confiança (0 a 1). Chamado na fila principal.
    var onSound: ((String, Double) -> Void)?
    /// Barulho alto e repentino. Chamado na fila principal.
    var onLoud: (() -> Void)?

    private let queue = DispatchQueue(label: "looi.soundsense")
    private var analyzer: SNAudioStreamAnalyzer?
    private var format: AVAudioFormat?
    private var enabled = false
    private var baseline: Float = 0.02
    private var lastLoud = Date.distantPast
    private var lastReport: [String: Date] = [:]

    func setEnabled(_ on: Bool) {
        queue.async {
            self.enabled = on
            if !on {
                self.analyzer = nil
                self.format = nil
            }
        }
    }

    /// Recebe o áudio do microfone (chamado pela gravação do reconhecimento de voz).
    func feed(_ buffer: AVAudioPCMBuffer, at when: AVAudioTime) {
        queue.async { [weak self] in
            self?.process(buffer, when)
        }
    }

    private func process(_ buffer: AVAudioPCMBuffer, _ when: AVAudioTime) {
        guard enabled else { return }
        let f = buffer.format
        if analyzer == nil || format?.sampleRate != f.sampleRate || format?.channelCount != f.channelCount {
            let a = SNAudioStreamAnalyzer(format: f)
            do {
                let req = try SNClassifySoundRequest(classifierIdentifier: .version1)
                req.overlapFactor = 0.5
                try a.add(req, withObserver: self)
                analyzer = a
                format = f
            } catch {
                analyzer = nil
                return
            }
        }
        analyzer?.analyze(buffer, atAudioFramePosition: when.sampleTime)
        checkLoud(buffer)
    }

    private func checkLoud(_ buffer: AVAudioPCMBuffer) {
        guard let ch = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        var sum: Float = 0
        for i in 0..<n {
            let v = ch[i]
            sum += v * v
        }
        let rms = sqrt(sum / Float(n))
        let now = Date()
        if rms > 0.22 && rms > baseline * 7 && now.timeIntervalSince(lastLoud) > 4 {
            lastLoud = now
            DispatchQueue.main.async { self.onLoud?() }
        }
        // Média lenta do volume do ambiente.
        baseline = baseline * 0.995 + min(rms, 0.2) * 0.005
        baseline = max(0.004, baseline)
    }

    // MARK: SNResultsObserving

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let r = result as? SNClassificationResult else { return }
        let top: [(String, Double)] = r.classifications.prefix(3).map { ($0.identifier, $0.confidence) }
        queue.async { self.report(top) }
    }

    private func report(_ top: [(String, Double)]) {
        let now = Date()
        for (id, conf) in top where conf > 0.55 {
            if id == "speech" || id == "silence" { continue }
            if let last = lastReport[id], now.timeIntervalSince(last) < 0.9 { continue }
            lastReport[id] = now
            DispatchQueue.main.async { self.onSound?(id, conf) }
        }
    }

    func request(_ request: SNRequest, didFailWithError error: Error) {
        queue.async {
            self.analyzer = nil
            self.format = nil
        }
    }

    func requestDidComplete(_ request: SNRequest) {}

    // MARK: Categorias

    enum Kind: String {
        case music, applause, laughter, dog, cat, baby, door, alarm, glass
    }

    static func kind(of id: String) -> Kind? {
        let s = id.lowercased()
        if s.contains("baby_cry") || s.contains("crying") { return .baby }
        if s.contains("laugh") || s.contains("giggl") || s.contains("chuckle") { return .laughter }
        if s.contains("applause") || s.contains("clapping") || s.contains("cheering") { return .applause }
        if s.hasPrefix("dog") || s.contains("bark") || s.contains("howl") { return .dog }
        if s.hasPrefix("cat") || s.contains("meow") || s.contains("purr") { return .cat }
        if s.contains("door_bell") || s.contains("doorbell") || s.contains("knock") || s == "ding_dong" { return .door }
        if s.contains("smoke_detector") || s.contains("fire_alarm") || s.contains("siren") || s.contains("alarm_clock") { return .alarm }
        if s.contains("glass_break") || s.contains("shatter") { return .glass }
        if s == "music" || s.contains("singing") || s.contains("guitar") || s.contains("piano") || s.contains("drum")
            || s.contains("music") || s.contains("song") || s.contains("rapping") { return .music }
        return nil
    }
}
