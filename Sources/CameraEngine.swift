import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Photos

/// Posição da janelinha (picture-in-picture), usada tanto no preview quanto no vídeo gravado.
enum PiPLayout {
    static let widthFraction: CGFloat = 0.30
    static let marginFraction: CGFloat = 0.04
    static let cornerFraction: CGFloat = 0.035

    /// Retângulo da janelinha no canto superior direito.
    /// `topLeftOrigin` = true para UIKit, false para Core Image (origem embaixo).
    static func rect(in size: CGSize, topLeftOrigin: Bool) -> CGRect {
        let w = size.width * widthFraction
        let h = w * size.height / size.width
        let m = size.width * marginFraction
        let y = topLeftOrigin ? m : size.height - h - m
        return CGRect(x: size.width - w - m, y: y, width: w, height: h)
    }
}

/// Toda a parte de captura e gravação. Não é ligada à thread principal.
final class CameraEngine: NSObject {
    let session = AVCaptureMultiCamSession()

    private let sessionQueue = DispatchQueue(label: "duocam.session")
    private let dataQueue = DispatchQueue(label: "duocam.data", qos: .userInitiated)

    private let backOutput = AVCaptureVideoDataOutput()
    private let frontOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var hasAudio = false

    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let outputSize = CGSize(width: 1080, height: 1920)

    // Estado acessado só na dataQueue
    private var latestFront: CVPixelBuffer?
    private var frontIsMain = false
    private var recorder: Recorder?

    // MARK: - Configuração

    /// Pede permissões, monta a sessão e liga as câmeras. `completion` roda na main com mensagem de erro (ou nil).
    func start(backPreview: AVCaptureVideoPreviewLayer,
               frontPreview: AVCaptureVideoPreviewLayer,
               completion: @escaping (String?) -> Void) {
        let finish: (String?) -> Void = { msg in DispatchQueue.main.async { completion(msg) } }

        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            finish("Este aparelho não suporta gravar com duas câmeras ao mesmo tempo.")
            return
        }
        AVCaptureDevice.requestAccess(for: .video) { cameraOK in
            guard cameraOK else {
                finish("Sem acesso à câmera. Libere em Ajustes > DuoCam.")
                return
            }
            AVCaptureDevice.requestAccess(for: .audio) { micOK in
                self.sessionQueue.async {
                    let error = self.configure(backPreview: backPreview, frontPreview: frontPreview, withAudio: micOK)
                    if error == nil { self.session.startRunning() }
                    finish(error)
                }
            }
        }
    }

    private func configure(backPreview: AVCaptureVideoPreviewLayer,
                           frontPreview: AVCaptureVideoPreviewLayer,
                           withAudio: Bool) -> String? {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard let back = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let backIn = try? AVCaptureDeviceInput(device: back),
              let frontIn = try? AVCaptureDeviceInput(device: front),
              session.canAddInput(backIn), session.canAddInput(frontIn) else {
            return "Não consegui abrir as câmeras."
        }
        session.addInputWithNoConnections(backIn)
        session.addInputWithNoConnections(frontIn)

        guard connect(input: backIn, device: back, position: .back, output: backOutput, preview: backPreview),
              connect(input: frontIn, device: front, position: .front, output: frontOutput, preview: frontPreview) else {
            return "Não consegui ligar as duas câmeras juntas."
        }

        // Melhor qualidade que caiba no limite de hardware da sessão multicâmera.
        applyFormat(back, maxWidth: 1920)
        applyFormat(front, maxWidth: 1920)
        if session.hardwareCost > 1.0 { applyFormat(front, maxWidth: 1280) }
        if session.hardwareCost > 1.0 { applyFormat(back, maxWidth: 1280) }

        if withAudio { configureAudio() }
        return nil
    }

    private func connect(input: AVCaptureDeviceInput, device: AVCaptureDevice,
                         position: AVCaptureDevice.Position,
                         output: AVCaptureVideoDataOutput,
                         preview: AVCaptureVideoPreviewLayer) -> Bool {
        guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType,
                                     sourceDevicePosition: position).first else { return false }

        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: dataQueue)
        guard session.canAddOutput(output) else { return false }
        session.addOutputWithNoConnections(output)

        let dataConnection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(dataConnection) else { return false }
        session.addConnection(dataConnection)
        if dataConnection.isVideoRotationAngleSupported(90) { dataConnection.videoRotationAngle = 90 }
        if position == .front, dataConnection.isVideoMirroringSupported {
            dataConnection.automaticallyAdjustsVideoMirroring = false
            dataConnection.isVideoMirrored = true
        }

        let previewConnection = AVCaptureConnection(inputPort: port, videoPreviewLayer: preview)
        guard session.canAddConnection(previewConnection) else { return false }
        session.addConnection(previewConnection)
        if previewConnection.isVideoRotationAngleSupported(90) { previewConnection.videoRotationAngle = 90 }
        return true
    }

    private func applyFormat(_ device: AVCaptureDevice, maxWidth: Int32) {
        let candidates = device.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return f.isMultiCamSupported
                && d.width <= maxWidth
                && d.width * 9 == d.height * 16
                && f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
        }
        let best = candidates.max { a, b in
            let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
            let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
            return da.width < db.width
        }
        guard let format = best, (try? device.lockForConfiguration()) != nil else { return }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        device.unlockForConfiguration()
    }

    private func configureAudio() {
        guard let mic = AVCaptureDevice.default(for: .audio),
              let micIn = try? AVCaptureDeviceInput(device: mic),
              session.canAddInput(micIn) else { return }
        session.addInputWithNoConnections(micIn)

        let port = micIn.ports(for: .audio, sourceDeviceType: mic.deviceType, sourceDevicePosition: .back).first
            ?? micIn.ports.first { $0.mediaType == .audio }
        guard let port, session.canAddOutput(audioOutput) else { return }
        session.addOutputWithNoConnections(audioOutput)
        audioOutput.setSampleBufferDelegate(self, queue: dataQueue)
        let connection = AVCaptureConnection(inputPorts: [port], output: audioOutput)
        guard session.canAddConnection(connection) else { return }
        session.addConnection(connection)
        hasAudio = true
    }

    // MARK: - Controles

    func setFrontIsMain(_ value: Bool) {
        dataQueue.async { self.frontIsMain = value }
    }

    /// `completion` roda na main: true se começou a gravar.
    func startRecording(completion: @escaping (Bool) -> Void) {
        dataQueue.async {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("DuoCam-\(UUID().uuidString).mov")
            var audioSettings: [String: Any]?
            if self.hasAudio {
                audioSettings = (self.audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov) as? [String: Any])
                    ?? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1,
                        AVSampleRateKey: 44_100, AVEncoderBitRateKey: 128_000]
            }
            self.recorder = try? Recorder(url: url, size: self.outputSize, audioSettings: audioSettings)
            let ok = self.recorder != nil
            DispatchQueue.main.async { completion(ok) }
        }
    }

    /// Para, grava o arquivo e salva na galeria. `completion` roda na main com uma mensagem.
    func stopRecording(completion: @escaping (String) -> Void) {
        dataQueue.async {
            guard let recorder = self.recorder else { return }
            self.recorder = nil
            recorder.finish { url in
                guard let url else {
                    DispatchQueue.main.async { completion("Falha ao gravar o vídeo.") }
                    return
                }
                Self.saveToPhotos(url) { msg in DispatchQueue.main.async { completion(msg) } }
            }
        }
    }

    private static func saveToPhotos(_ url: URL, completion: @escaping (String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                completion("Sem permissão para salvar na galeria. Libere em Ajustes > DuoCam.")
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
            }) { ok, error in
                completion(ok ? "Salvo na galeria ✓" : "Erro ao salvar: \(error?.localizedDescription ?? "?")")
            }
        }
    }

    // MARK: - Composição (tela principal + janelinha)

    private func composite(main: CVPixelBuffer, pip: CVPixelBuffer?) -> CIImage {
        let canvas = CGRect(origin: .zero, size: outputSize)
        var image = Self.aspectFill(CIImage(cvPixelBuffer: main), into: canvas)
        guard let pip else { return image }

        let rect = PiPLayout.rect(in: outputSize, topLeftOrigin: false)
        let radius = Float(outputSize.width * PiPLayout.cornerFraction)

        let border = CIFilter.roundedRectangleGenerator()
        border.extent = rect.insetBy(dx: -4, dy: -4)
        border.radius = radius + 4
        border.color = CIColor(red: 1, green: 1, blue: 1, alpha: 0.9)

        let mask = CIFilter.roundedRectangleGenerator()
        mask.extent = rect
        mask.radius = radius
        mask.color = .white

        if let borderImage = border.outputImage, let maskImage = mask.outputImage {
            let small = Self.aspectFill(CIImage(cvPixelBuffer: pip), into: rect)
                .applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(),
                    kCIInputMaskImageKey: maskImage,
                ])
            image = small.composited(over: borderImage.composited(over: image))
        }
        return image.cropped(to: canvas)
    }

    private static func aspectFill(_ image: CIImage, into rect: CGRect) -> CIImage {
        let e = image.extent
        let s = max(rect.width / e.width, rect.height / e.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let se = scaled.extent
        return scaled
            .transformed(by: CGAffineTransform(translationX: rect.midX - se.midX, y: rect.midY - se.midY))
            .cropped(to: rect)
    }
}

// MARK: - Frames das câmeras e do microfone (dataQueue)

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            recorder?.appendAudio(sampleBuffer)
            return
        }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if output === frontOutput {
            latestFront = buffer
            return
        }
        // Os frames da traseira ditam o ritmo do vídeo; a frontal usa o último frame recebido.
        guard let recorder else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let image: CIImage
        if frontIsMain, let front = latestFront {
            image = composite(main: front, pip: buffer)
        } else {
            image = composite(main: buffer, pip: latestFront)
        }
        recorder.appendVideo(image, at: time, context: ciContext)
    }
}

// MARK: - Gravação em arquivo

final class Recorder {
    private let url: URL
    private let size: CGSize
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var started = false
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init(url: URL, size: CGSize, audioSettings: [String: Any]?) throws {
        self.url = url
        self.size = size
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 12_000_000,
                AVVideoExpectedSourceFrameRateKey: 30,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        guard writer.canAdd(videoInput) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(videoInput)

        if let audioSettings {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            } else {
                audioInput = nil
            }
        } else {
            audioInput = nil
        }
    }

    func appendVideo(_ image: CIImage, at time: CMTime, context: CIContext) {
        if !started {
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: time)
            started = true
        }
        guard writer.status == .writing, videoInput.isReadyForMoreMediaData,
              let pool = adaptor.pixelBufferPool else { return }
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard let pixelBuffer else { return }
        context.render(image, to: pixelBuffer, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
        adaptor.append(pixelBuffer, withPresentationTime: time)
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        guard started, writer.status == .writing,
              let audioInput, audioInput.isReadyForMoreMediaData else { return }
        audioInput.append(sampleBuffer)
    }

    func finish(completion: @escaping (URL?) -> Void) {
        guard started, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            completion(nil)
            return
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        writer.finishWriting { [writer, url] in
            completion(writer.status == .completed ? url : nil)
        }
    }
}
