import AVFoundation
import UIKit

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

final class RecordButton: UIControl {
    private let inner = UIView()
    var isRecording = false { didSet { update(animated: true) } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.borderColor = UIColor.white.cgColor
        layer.borderWidth = 5
        inner.backgroundColor = .systemRed
        inner.isUserInteractionEnabled = false
        addSubview(inner)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width / 2
        update(animated: false)
    }

    private func update(animated: Bool) {
        let side = isRecording ? bounds.width * 0.4 : bounds.width - 16
        let change = {
            self.inner.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            self.inner.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
            self.inner.layer.cornerRadius = self.isRecording ? 6 : side / 2
        }
        animated ? UIView.animate(withDuration: 0.2, animations: change) : change()
    }
}

final class CameraViewController: UIViewController {
    private let engine = CameraEngine()

    private let stage = UIView()          // área 9:16, igual ao vídeo gravado
    private let backView = PreviewView()
    private let frontView = PreviewView()
    private let recordButton = RecordButton()
    private let swapButton = UIButton(type: .system)
    private let timeLabel = UILabel()
    private let toastLabel = UILabel()

    private var frontIsMain = false
    private var isRecording = false
    private var busy = false
    private var recordStart = Date()
    private var timer: Timer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        stage.clipsToBounds = true
        view.addSubview(stage)
        for preview in [backView, frontView] {
            preview.previewLayer.videoGravity = .resizeAspectFill
            preview.previewLayer.setSessionWithNoConnection(engine.session)
            preview.clipsToBounds = true
            preview.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(previewTapped(_:))))
            stage.addSubview(preview)
        }

        recordButton.addTarget(self, action: #selector(recordTapped), for: .touchUpInside)
        view.addSubview(recordButton)

        swapButton.setImage(UIImage(systemName: "arrow.triangle.2.circlepath.camera",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 24)), for: .normal)
        swapButton.tintColor = .white
        swapButton.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        swapButton.layer.cornerRadius = 26
        swapButton.addTarget(self, action: #selector(swapCameras), for: .touchUpInside)
        view.addSubview(swapButton)

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
        timeLabel.textColor = .white
        timeLabel.backgroundColor = .systemRed
        timeLabel.textAlignment = .center
        timeLabel.layer.cornerRadius = 6
        timeLabel.clipsToBounds = true
        timeLabel.isHidden = true
        view.addSubview(timeLabel)

        toastLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        toastLabel.textAlignment = .center
        toastLabel.numberOfLines = 0
        toastLabel.layer.cornerRadius = 10
        toastLabel.clipsToBounds = true
        toastLabel.alpha = 0
        view.addSubview(toastLabel)

        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive),
                                               name: UIApplication.willResignActiveNotification, object: nil)

        recordButton.isEnabled = false
        engine.start(backPreview: backView.previewLayer, frontPreview: frontView.previewLayer) { [weak self] error in
            guard let self else { return }
            if let error {
                self.showToast(error, duration: 10)
            } else {
                self.recordButton.isEnabled = true
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = min(w * 16 / 9, view.bounds.height)
        let y = max((view.bounds.height - h) / 2, 0)
        stage.frame = CGRect(x: 0, y: y, width: w, height: h)
        layoutPreviews()

        let bottom = view.bounds.height - view.safeAreaInsets.bottom
        recordButton.frame = CGRect(x: w / 2 - 38, y: bottom - 96, width: 76, height: 76)
        swapButton.frame = CGRect(x: w - 90, y: recordButton.center.y - 26, width: 52, height: 52)
        timeLabel.frame = CGRect(x: 20, y: stage.frame.minY + w * PiPLayout.marginFraction, width: 80, height: 30)
        toastLabel.frame = CGRect(x: 30, y: recordButton.frame.minY - 80, width: w - 60, height: 56)
    }

    private func layoutPreviews() {
        let main = frontIsMain ? frontView : backView
        let pip = frontIsMain ? backView : frontView
        main.frame = stage.bounds
        main.layer.cornerRadius = 0
        main.layer.borderWidth = 0
        pip.frame = PiPLayout.rect(in: stage.bounds.size, topLeftOrigin: true)
        pip.layer.cornerRadius = stage.bounds.width * PiPLayout.cornerFraction
        pip.layer.borderWidth = 2
        pip.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        stage.bringSubviewToFront(pip)
    }

    // MARK: - Ações

    @objc private func previewTapped(_ gesture: UITapGestureRecognizer) {
        let pip = frontIsMain ? backView : frontView
        if gesture.view === pip { swapCameras() }
    }

    @objc private func swapCameras() {
        frontIsMain.toggle()
        engine.setFrontIsMain(frontIsMain)
        UIView.animate(withDuration: 0.25) { self.layoutPreviews() }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @objc private func recordTapped() {
        guard !busy else { return }
        isRecording ? stop() : start()
    }

    @objc private func appWillResignActive() {
        if isRecording { stop() }
    }

    private func start() {
        busy = true
        engine.startRecording { [weak self] ok in
            guard let self else { return }
            self.busy = false
            guard ok else { self.showToast("Não consegui começar a gravar."); return }
            self.isRecording = true
            self.recordButton.isRecording = true
            UIApplication.shared.isIdleTimerDisabled = true
            self.recordStart = Date()
            self.timeLabel.text = "00:00"
            self.timeLabel.isHidden = false
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self else { return }
                let s = Int(Date().timeIntervalSince(self.recordStart))
                self.timeLabel.text = String(format: "%02d:%02d", s / 60, s % 60)
            }
        }
    }

    private func stop() {
        isRecording = false
        busy = true
        recordButton.isRecording = false
        timer?.invalidate()
        timer = nil
        timeLabel.isHidden = true
        UIApplication.shared.isIdleTimerDisabled = false
        showToast("Salvando…", duration: 30)
        engine.stopRecording { [weak self] message in
            self?.busy = false
            self?.showToast(message)
        }
    }

    private func showToast(_ text: String, duration: TimeInterval = 2.5) {
        toastLabel.text = text
        toastLabel.layer.removeAllAnimations()
        UIView.animate(withDuration: 0.2) { self.toastLabel.alpha = 1 }
        UIView.animate(withDuration: 0.3, delay: duration, options: [.beginFromCurrentState]) {
            self.toastLabel.alpha = 0
        }
    }
}
