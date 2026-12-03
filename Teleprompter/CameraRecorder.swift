import AVFoundation
import UIKit

enum PortraitVideoAngle {
    /// Picks the rotation that keeps video upright in this portrait-locked app.
    ///
    /// `relativeToPortrait` is the static angle for portrait, including 0 when the
    /// sensor is already upright. Horizon angles follow gravity, so 0 and 180 are
    /// landscape and would lay the picture on its side while the interface stays portrait.
    static func resolve(relativeToPortrait: CGFloat?, horizonLevel: CGFloat) -> CGFloat {
        if let relativeToPortrait {
            return relativeToPortrait
        }
        if horizonLevel == 90 || horizonLevel == 270 {
            return horizonLevel
        }
        return 90
    }

    static func angle(for device: AVCaptureDevice, previewLayer: CALayer?) -> CGFloat {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        let relative: CGFloat?
        if #available(iOS 27.0, *) {
            relative = coordinator.videoRotationAngleRelative(toDeviceOrientation: .portrait)
        } else {
            relative = nil
        }
        let horizon = previewLayer == nil
            ? coordinator.videoRotationAngleForHorizonLevelCapture
            : coordinator.videoRotationAngleForHorizonLevelPreview
        return resolve(relativeToPortrait: relative, horizonLevel: horizon)
    }
}

enum CameraGate {
    case unknown
    case ready
    case denied
    case missing
}

/// Orders audio-session changes without calling `setActive` on the main thread.
///
/// `deinit` and `stop()` run on the main thread, and `sessionQueue.sync` can
/// execute on that caller. That synchronous call is what iOS warns about.
/// On iOS 27 the work uses `activate` and `deactivate`, which return immediately.
/// The next change waits until the completion runs, and the completion is not
/// waited for on the main thread or the capture queue.
private final class Once {
    private var claimed = false

    func claim() -> Bool {
        if claimed { return false }
        claimed = true
        return true
    }
}

private enum AudioSessionControl {
    private static let queue = DispatchQueue(label: "teleprompter.audio-session")
    private static var pending: [(@escaping () -> Void) -> Void] = []
    private static var busy = false

    static func deactivate() {
        enqueue { done in
            let session = AVAudioSession.sharedInstance()
            if #available(iOS 27.0, *) {
                session.deactivate(options: [.notifyOthersOnDeactivation]) { _, _ in
                    done()
                }
            } else {
                try? session.setActive(false, options: [.notifyOthersOnDeactivation])
                done()
            }
        }
    }

    static func activate(completion: @escaping (Bool) -> Void) {
        enqueue { done in
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker])
            } catch {
                done()
                completion(false)
                return
            }
            if #available(iOS 27.0, *) {
                session.activate(options: []) { activated, error in
                    done()
                    completion(activated && error == nil)
                }
            } else {
                do {
                    try session.setActive(true)
                    done()
                    completion(true)
                } catch {
                    done()
                    completion(false)
                }
            }
        }
    }

    private static func enqueue(_ operation: @escaping (@escaping () -> Void) -> Void) {
        queue.async {
            pending.append(operation)
            pump()
        }
    }

    private static func pump() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !busy, !pending.isEmpty else { return }
        busy = true
        let operation = pending.removeFirst()
        DispatchQueue.global(qos: .userInitiated).async {
            let finish = Once()
            operation {
                queue.async {
                    guard finish.claim() else { return }
                    busy = false
                    pump()
                }
            }
        }
    }
}

final class CameraRecorder: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published var gate: CameraGate = .unknown
    @Published var audioDenied = false
    @Published var isRecording = false
    @Published var startedAt: Date?
    @Published var finishedURL: URL?
    @Published private(set) var acceptedStartCount = 0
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
        center.addObserver(self, selector: #selector(sessionDidStart), name: .AVCaptureSessionDidStartRunning, object: session)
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
        }
        if DispatchQueue.getSpecific(key: sessionQueueKey) != nil {
            halt()
        } else {
            sessionQueue.sync(execute: halt)
        }
        AudioSessionControl.deactivate()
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
        PortraitVideoAngle.angle(for: device, previewLayer: nil)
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
        activateAudio(reportError: true) { [weak self] in
            self?.installInputs()
        }
    }

    private func installInputs() {
        guard wantsRunning else { return }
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
        guard wantsRunning, !session.inputs.isEmpty else { return }
        if session.isRunning {
            publishReady()
            return
        }
        activateAudio(reportError: false) { [weak self] in
            guard let self, self.wantsRunning, !self.session.inputs.isEmpty else { return }
            if !self.session.isRunning {
                self.session.startRunning()
                self.applyMovieConnectionSettings()
            }
            if self.session.isRunning {
                self.publishReady()
            }
        }
    }

    /// `startRunning()` can return before `isRunning` is true. The preview is
    /// already showing by then, so "No front camera" must not be latched from
    /// that early check. The started notification is the signal that recording
    /// can be enabled.
    private func publishReady() {
        DispatchQueue.main.async { self.gate = .ready }
    }

    @objc private func sessionDidStart() {
        sessionQueue.async { [weak self] in
            guard let self, self.wantsRunning else { return }
            self.publishReady()
        }
    }

    private func activateAudio(reportError: Bool, then: @escaping () -> Void) {
        AudioSessionControl.activate { [weak self] succeeded in
            guard let self else { return }
            self.sessionQueue.async {
                if !succeeded {
                    DispatchQueue.main.async {
                        self.audioDenied = true
                        if reportError {
                            self.errorMessage = "The microphone could not be started."
                        }
                    }
                }
                guard self.wantsRunning else { return }
                then()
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
            AudioSessionControl.deactivate()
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
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        DispatchQueue.main.async {
            self.acceptedStartCount += 1
        }
    }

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
