import AVFoundation
import UIKit

enum CameraGate {
    case unknown
    case ready
    case denied
    case missing
}

final class CameraRecorder: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published var gate: CameraGate = .unknown
    @Published var audioDenied = false
    @Published var isRecording = false
    @Published var startedAt: Date?
    @Published var finishedURL: URL?
    @Published var errorMessage: String?
    @Published private(set) var videoDevice: AVCaptureDevice?

    private let sessionQueue = DispatchQueue(label: "teleprompter.session")
    private let sessionQueueKey = DispatchSpecificKey<UInt8>()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var didRequestStart = false
    private var wantsRunning = false
    private var captureDevice: AVCaptureDevice?
    private var captureAngle: CGFloat = 90

    override init() {
        super.init()
        sessionQueue.setSpecific(key: sessionQueueKey, value: 1)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sessionRuntimeError), name: .AVCaptureSessionRuntimeError, object: session)
        center.addObserver(self, selector: #selector(sessionInterruptionEnded), name: .AVCaptureSessionInterruptionEnded, object: session)
        center.addObserver(self, selector: #selector(appBecameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        let halt = {
            if self.session.isRunning {
                self.session.stopRunning()
            }
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
        if DispatchQueue.getSpecific(key: sessionQueueKey) != nil {
            halt()
        } else {
            sessionQueue.sync(execute: halt)
        }
    }

    func start() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = true
            if self.didRequestStart {
                self.startSessionIfNeeded()
                return
            }
            self.didRequestStart = true
            self.requestAccessThenConfigure()
        }
    }

    func stop() {
        if DispatchQueue.getSpecific(key: sessionQueueKey) != nil {
            wantsRunning = false
            haltSession(releaseAudio: true)
        } else {
            sessionQueue.sync { [weak self] in
                guard let self else { return }
                self.wantsRunning = false
                self.haltSession(releaseAudio: true)
            }
        }
    }

    func startRecording() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Teleprompter-\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: url)
        DispatchQueue.main.async {
            self.isRecording = true
            self.startedAt = Date()
            self.finishedURL = nil
            self.errorMessage = nil
        }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.session.isRunning, !self.movieOutput.isRecording else {
                DispatchQueue.main.async {
                    self.isRecording = false
                    self.startedAt = nil
                    self.errorMessage = "The camera isn't ready."
                }
                return
            }
            self.applyMovieConnectionSettings()
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
        }
    }

    func stopRecording() {
        sessionQueue.async { [weak self] in
            guard let self, self.movieOutput.isRecording else { return }
            self.movieOutput.stopRecording()
        }
    }

    func portraitAngle(for device: AVCaptureDevice) -> CGFloat {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        if #available(iOS 27.0, *) {
            let angle = coordinator.videoRotationAngleRelative(toDeviceOrientation: .portrait)
            if angle != 0 { return angle }
        }
        let horizon = coordinator.videoRotationAngleForHorizonLevelCapture
        if horizon != 0 { return horizon }
        return 90
    }

    private func requestAccessThenConfigure() {
        let videoStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let audioStatus = AVCaptureDevice.authorizationStatus(for: .audio)

        let proceed = { [weak self] in
            self?.sessionQueue.async {
                self?.configureSession()
            }
        }

        if videoStatus == .notDetermined || audioStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { videoGranted in
                AVCaptureDevice.requestAccess(for: .audio) { audioGranted in
                    DispatchQueue.main.async {
                        self.audioDenied = !audioGranted
                    }
                    if videoGranted {
                        proceed()
                    } else {
                        self.sessionQueue.async {
                            self.wantsRunning = false
                        }
                        DispatchQueue.main.async { self.gate = .denied }
                    }
                }
            }
            return
        }

        DispatchQueue.main.async {
            self.audioDenied = audioStatus != .authorized
        }
        if videoStatus == .authorized {
            configureSession()
        } else {
            wantsRunning = false
            DispatchQueue.main.async { self.gate = .denied }
        }
    }

    private func configureSession() {
        guard wantsRunning else { return }
        activateAudio(reportError: true)

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            wantsRunning = false
            DispatchQueue.main.async { self.gate = .missing }
            return
        }
        captureDevice = device

        do {
            let videoInput = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(videoInput) else {
                wantsRunning = false
                DispatchQueue.main.async { self.gate = .missing }
                return
            }
            session.addInput(videoInput)
        } catch {
            wantsRunning = false
            DispatchQueue.main.async {
                self.gate = .missing
                self.errorMessage = error.localizedDescription
            }
            return
        }

        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
        } else {
            DispatchQueue.main.async { self.audioDenied = true }
        }

        guard session.canAddOutput(movieOutput) else {
            wantsRunning = false
            DispatchQueue.main.async { self.gate = .missing }
            return
        }
        session.addOutput(movieOutput)

        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        applyMovieConnectionSettings()
        DispatchQueue.main.async { self.videoDevice = device }

        sessionQueue.async { [weak self] in
            self?.startSessionIfNeeded()
        }
    }

    private func startSessionIfNeeded() {
        guard wantsRunning, !session.isRunning, !session.inputs.isEmpty else { return }
        activateAudio(reportError: false)
        session.startRunning()
        let running = session.isRunning
        DispatchQueue.main.async {
            self.gate = running ? .ready : .missing
        }
    }

    private func activateAudio(reportError: Bool) {
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker])
            try audioSession.setActive(true)
        } catch {
            DispatchQueue.main.async {
                self.audioDenied = true
                if reportError {
                    self.errorMessage = "The microphone could not be started."
                }
            }
        }
    }

    private func applyMovieConnectionSettings() {
        if let captureDevice {
            captureAngle = portraitAngle(for: captureDevice)
        }
        guard let connection = movieOutput.connection(with: .video) else { return }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        if connection.isVideoRotationAngleSupported(captureAngle) {
            connection.videoRotationAngle = captureAngle
        }
    }

    private func haltSession(releaseAudio: Bool) {
        if movieOutput.isRecording {
            movieOutput.stopRecording()
        }
        if session.isRunning {
            session.stopRunning()
        }
        if releaseAudio {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    @objc private func sessionRuntimeError(_ notification: Notification) {
        guard let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError else { return }
        guard error.code == .mediaServicesWereReset else { return }
        sessionQueue.async { [weak self] in
            self?.startSessionIfNeeded()
        }
    }

    @objc private func sessionInterruptionEnded() {
        sessionQueue.async { [weak self] in
            self?.startSessionIfNeeded()
        }
    }

    @objc private func appBecameActive() {
        sessionQueue.async { [weak self] in
            self?.startSessionIfNeeded()
        }
    }
}

extension CameraRecorder: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        let finishedOK: Bool
        if let error = error as NSError? {
            finishedOK = (error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
        } else {
            finishedOK = true
        }
        DispatchQueue.main.async {
            self.isRecording = false
            self.startedAt = nil
            if finishedOK {
                self.finishedURL = outputFileURL
            } else {
                self.errorMessage = error?.localizedDescription ?? "The recording could not be saved."
            }
        }
    }
}
