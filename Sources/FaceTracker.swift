import Foundation
import AVFoundation
import Vision
import CoreImage
import ImageIO
import UIKit

/// Orientação física do iPhone (mesma lógica de UIDeviceOrientation).
enum ScreenOrientation {
    case portrait, upsideDown, landscapeLeft, landscapeRight
}

/// Formato da mão que a câmera viu.
enum HandShape: String {
    case open, fist, scissors, thumbsUp, ok, other

    var emoji: String {
        switch self {
        case .open: return "✋"
        case .fist: return "✊"
        case .scissors: return "✌️"
        case .thumbsUp: return "👍"
        case .ok: return "👌"
        case .other: return "🤚"
        }
    }
}

struct HandInfo {
    var shape: HandShape
    /// Posição do pulso, de -1 a 1 (como o rosto).
    var x: CGFloat
    var y: CGFloat
}

/// Usa a câmera frontal para achar o rosto (os olhos seguem você), mãos, sorriso,
/// e tira fotos quando a IA precisa "ver" ou quando você pede uma foto.
final class FaceTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFace: ((CGPoint?) -> Void)?
    /// O que a câmera está vendo (classificação do próprio iPhone): rótulo e confiança.
    var onScene: (([(String, Float)]) -> Void)?
    var onHand: ((HandInfo?) -> Void)?
    var onSmile: ((Bool) -> Void)?

    private var classifyEnabled = false
    private var handsEnabled = false
    private var smileEnabled = false
    private var lastClassify = Date.distantPast
    private var lastHand = Date.distantPast
    private var lastSmile = Date.distantPast
    private var faceInFrame = false

    func setClassify(_ on: Bool) { queue.async { self.classifyEnabled = on } }
    func setHands(_ on: Bool) { queue.async { self.handsEnabled = on } }
    func setSmile(_ on: Bool) { queue.async { self.smileEnabled = on } }

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "looi.facetracker")
    private let ciContext = CIContext()
    private lazy var smileDetector: CIDetector? = CIDetector(ofType: CIDetectorTypeFace, context: ciContext,
                                                             options: [CIDetectorAccuracy: CIDetectorAccuracyLow])
    private var configured = false
    private var device: AVCaptureDevice?
    private var lastRun = Date.distantPast
    private var orientation: ScreenOrientation = .landscapeLeft
    private var snapshotHandler: ((Data?) -> Void)?
    private var snapshotMaxSide: CGFloat = 640
    private var photoHandler: ((CIImage?) -> Void)?
    private var photoSkip = 0

    func setOrientation(_ o: ScreenOrientation) {
        queue.async { self.orientation = o }
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            queue.async { self.configureAndRun() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                guard ok else { return }
                self.queue.async { self.configureAndRun() }
            }
        default:
            break
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    var isRunning: Bool { session.isRunning }

    /// Entrega uma foto JPEG (até maxSide px) do próximo quadro da câmera.
    func snapshot(maxSide: CGFloat = 640, _ completion: @escaping (Data?) -> Void) {
        queue.async {
            guard self.session.isRunning else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.snapshotMaxSide = maxSide
            self.snapshotHandler = { data in
                DispatchQueue.main.async { completion(data) }
            }
        }
    }

    /// Tira uma foto boa (resolução alta) para salvar nas Fotos.
    func capturePhoto(_ completion: @escaping (UIImage?) -> Void) {
        captureHighRes { image in
            var result: UIImage?
            if let img = image, let cg = self.ciContext.createCGImage(img, from: img.extent) {
                result = UIImage(cgImage: cg)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Foto JPEG em resolução alta (para ler textos, rótulos e papéis).
    func snapshotHD(maxSide: CGFloat = 1600, _ completion: @escaping (Data?) -> Void) {
        captureHighRes { image in
            let data = image.flatMap { self.makeJPEG($0, maxSide: maxSide) }
            DispatchQueue.main.async { completion(data) }
        }
    }

    /// Troca a câmera para alta resolução por um instante e entrega um quadro (na fila da câmera).
    private func captureHighRes(_ done: @escaping (CIImage?) -> Void) {
        queue.async {
            guard self.session.isRunning else {
                done(nil)
                return
            }
            self.session.beginConfiguration()
            if self.session.canSetSessionPreset(.hd1920x1080) {
                self.session.sessionPreset = .hd1920x1080
            } else if self.session.canSetSessionPreset(.hd1280x720) {
                self.session.sessionPreset = .hd1280x720
            }
            self.session.commitConfiguration()
            self.photoSkip = 12
            self.photoHandler = done
        }
    }

    private func restorePreset() {
        session.beginConfiguration()
        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        } else {
            session.sessionPreset = .medium
        }
        session.commitConfiguration()
        applyFrameRate()
    }

    private func applyFrameRate() {
        guard let device = device else { return }
        // 15 quadros por segundo bastam e esquentam menos o iPhone.
        let wanted: Double = 15
        if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= wanted && wanted <= $0.maxFrameRate }) {
            if (try? device.lockForConfiguration()) != nil {
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 15)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 15)
                device.unlockForConfiguration()
            }
        }
    }

    private func configureAndRun() {
        if !configured {
            session.beginConfiguration()
            session.automaticallyConfiguresApplicationAudioSession = false
            if session.canSetSessionPreset(.vga640x480) {
                session.sessionPreset = .vga640x480
            } else {
                session.sessionPreset = .medium
            }
            guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                  let input = try? AVCaptureDeviceInput(device: dev),
                  session.canAddInput(input) else {
                session.commitConfiguration()
                return
            }
            session.addInput(input)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                return
            }
            session.addOutput(output)
            session.commitConfiguration()
            device = dev
            applyFrameRate()
            configured = true
        }
        if !session.isRunning { session.startRunning() }
    }

    private func exifOrientation() -> CGImagePropertyOrientation {
        switch orientation {
        case .portrait: return .leftMirrored
        case .upsideDown: return .rightMirrored
        case .landscapeLeft: return .downMirrored
        case .landscapeRight: return .upMirrored
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let exif = exifOrientation()

        if let handler = photoHandler {
            if photoSkip > 0 {
                photoSkip -= 1
                return
            }
            photoHandler = nil
            let image = CIImage(cvPixelBuffer: pixelBuffer).oriented(exif)
            handler(image)
            queue.async { self.restorePreset() }
            return
        }

        if let handler = snapshotHandler {
            snapshotHandler = nil
            handler(makeJPEG(CIImage(cvPixelBuffer: pixelBuffer).oriented(exif), maxSide: snapshotMaxSide))
        }

        let now = Date()
        guard now.timeIntervalSince(lastRun) > 0.12 else { return }
        lastRun = now

        if classifyEnabled && now.timeIntervalSince(lastClassify) > 1.4 {
            lastClassify = now
            let classify = VNClassifyImageRequest()
            let h = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: exif, options: [:])
            try? h.perform([classify])
            let labels: [(String, Float)] = (classify.results ?? [])
                .filter { $0.confidence > 0.08 }
                .sorted { $0.confidence > $1.confidence }
                .prefix(10)
                .map { ($0.identifier, $0.confidence) }
            DispatchQueue.main.async { self.onScene?(labels) }
        }

        if handsEnabled && now.timeIntervalSince(lastHand) > 0.22 {
            lastHand = now
            let info = detectHand(pixelBuffer, exif)
            DispatchQueue.main.async { self.onHand?(info) }
        }

        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: exif, options: [:])
        try? handler.perform([request])
        let faces = request.results ?? []
        if let best = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            faceInFrame = true
            let box = best.boundingBox
            let point = CGPoint(x: (box.midX - 0.5) * 2, y: (box.midY - 0.5) * 2)
            DispatchQueue.main.async { self.onFace?(point) }
        } else {
            faceInFrame = false
            DispatchQueue.main.async { self.onFace?(nil) }
        }

        if smileEnabled && faceInFrame && now.timeIntervalSince(lastSmile) > 0.8 {
            lastSmile = now
            let image = CIImage(cvPixelBuffer: pixelBuffer).oriented(exif)
            let features = smileDetector?.features(in: image, options: [CIDetectorSmile: true]) ?? []
            let biggest = features
                .compactMap { $0 as? CIFaceFeature }
                .max(by: { $0.bounds.width < $1.bounds.width })
            if let f = biggest {
                let smiling = f.hasSmile
                DispatchQueue.main.async { self.onSmile?(smiling) }
            }
        }
    }

    // MARK: Mãos

    private func detectHand(_ pixelBuffer: CVPixelBuffer, _ exif: CGImagePropertyOrientation) -> HandInfo? {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 1
        let h = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: exif, options: [:])
        try? h.perform([req])
        guard let obs = req.results?.first,
              let pts = try? obs.recognizedPoints(.all) else { return nil }
        return FaceTracker.classify(pts)
    }

    static func classify(_ pts: [VNHumanHandPoseObservation.JointName: VNRecognizedPoint]) -> HandInfo? {
        func p(_ j: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let r = pts[j], r.confidence > 0.3 else { return nil }
            return r.location
        }
        func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        guard let wrist = p(.wrist), let middleMCP = p(.middleMCP), let indexMCP = p(.indexMCP) else { return nil }
        let scale = dist(wrist, middleMCP)
        guard scale > 0.03 else { return nil }

        func extended(_ tip: VNHumanHandPoseObservation.JointName, _ pip: VNHumanHandPoseObservation.JointName) -> Bool? {
            guard let t = p(tip), let q = p(pip) else { return nil }
            return dist(t, wrist) > dist(q, wrist) * 1.2
        }
        guard let index = extended(.indexTip, .indexPIP),
              let middle = extended(.middleTip, .middlePIP),
              let ring = extended(.ringTip, .ringPIP),
              let little = extended(.littleTip, .littlePIP) else { return nil }
        let thumbTip = p(.thumbTip)
        let thumbOut = thumbTip.map { dist($0, indexMCP) > scale * 0.65 } ?? false
        let thumbUp = thumbTip.map { $0.y > indexMCP.y + scale * 0.35 } ?? false

        let count = [index, middle, ring, little].filter { $0 }.count
        let shape: HandShape
        let pinch = thumbTip.flatMap { t in p(.indexTip).map { dist(t, $0) } }
        if let d = pinch, d < scale * 0.32, middle, ring, little {
            // 👌: polegar encostado no indicador, os outros três dedos esticados.
            shape = .ok
        } else if count >= 4 || (count == 3 && index && middle && ring && thumbOut) {
            shape = .open
        } else if index && middle && !ring && !little {
            shape = .scissors
        } else if count == 0 && thumbOut && thumbUp {
            shape = .thumbsUp
        } else if count == 0 {
            shape = .fist
        } else {
            shape = .other
        }
        return HandInfo(shape: shape, x: (wrist.x - 0.5) * 2, y: (wrist.y - 0.5) * 2)
    }

    private func makeJPEG(_ source: CIImage, maxSide limit: CGFloat) -> Data? {
        var image = source
        let maxSide = max(image.extent.width, image.extent.height)
        if maxSide > limit {
            let s = limit / maxSide
            image = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.7
        ]
        return ciContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options)
    }
}
