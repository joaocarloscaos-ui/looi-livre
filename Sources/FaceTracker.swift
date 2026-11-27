import Foundation
import AVFoundation
import Vision
import CoreImage
import ImageIO

/// Orientação física do iPhone (mesma lógica de UIDeviceOrientation).
enum ScreenOrientation {
    case portrait, upsideDown, landscapeLeft, landscapeRight
}

/// Usa a câmera frontal para achar o rosto da pessoa (os olhos seguem você)
/// e tira uma foto pequena quando a IA precisa "ver".
final class FaceTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFace: ((CGPoint?) -> Void)?
    /// O que a câmera está vendo (classificação do próprio iPhone): rótulo e confiança.
    var onScene: (([(String, Float)]) -> Void)?
    private var classifyEnabled = false
    private var lastClassify = Date.distantPast

    func setClassify(_ on: Bool) {
        queue.async { self.classifyEnabled = on }
    }

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "looi.facetracker")
    private let ciContext = CIContext()
    private var configured = false
    private var lastRun = Date.distantPast
    private var orientation: ScreenOrientation = .landscapeLeft
    private var snapshotHandler: ((Data?) -> Void)?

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

    /// Entrega uma foto JPEG (até 640 px) do próximo quadro da câmera.
    func snapshot(_ completion: @escaping (Data?) -> Void) {
        queue.async {
            guard self.session.isRunning else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.snapshotHandler = { data in
                DispatchQueue.main.async { completion(data) }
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
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                  let input = try? AVCaptureDeviceInput(device: device),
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

            // 15 quadros por segundo bastam e esquentam menos o iPhone.
            let wanted: Double = 15
            if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= wanted && wanted <= $0.maxFrameRate }) {
                if (try? device.lockForConfiguration()) != nil {
                    device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 15)
                    device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 15)
                    device.unlockForConfiguration()
                }
            }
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

        if let handler = snapshotHandler {
            snapshotHandler = nil
            handler(makeJPEG(pixelBuffer, exif))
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

        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: exif, options: [:])
        try? handler.perform([request])
        let faces = request.results ?? []
        if let best = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            let box = best.boundingBox
            let point = CGPoint(x: (box.midX - 0.5) * 2, y: (box.midY - 0.5) * 2)
            DispatchQueue.main.async { self.onFace?(point) }
        } else {
            DispatchQueue.main.async { self.onFace?(nil) }
        }
    }

    private func makeJPEG(_ pixelBuffer: CVPixelBuffer, _ exif: CGImagePropertyOrientation) -> Data? {
        var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(exif)
        let maxSide = max(image.extent.width, image.extent.height)
        if maxSide > 640 {
            let s = 640 / maxSide
            image = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.6
        ]
        return ciContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options)
    }
}
