import AVFoundation
import UIKit

enum PortraitVideoAngle {
    /// Picks the rotation that keeps video upright in this portrait-locked app.
    ///
    /// `relativeToPortrait` is the static angle for portrait on iOS 27+, including 0
    /// when the sensor is already upright. On iOS 17–26, horizon angles follow gravity,
    /// so landscape (0 / 180) would lay the picture on its side and upside-down (270)
    /// would flip it 180° relative to the portrait-locked UI; 90 keeps iPhone front
    /// cameras upright in portrait.
    static func resolve(relativeToPortrait: CGFloat?, horizonLevel: CGFloat) -> CGFloat {
        if let relativeToPortrait {
            return relativeToPortrait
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

/// Serializes audio-session changes off the main thread and guards deactivation
/// with ownership tokens so a stale recorder cannot deactivate a newer session.
private final class Once {
    private var claimed = false

    func claim() -> Bool {
        if claimed { return false }
        claimed = true
        return true
    }
}

final class AudioSessionCoordinator {
    typealias Token = UInt64
    typealias ActivateAction = (@escaping (Bool) -> Void) -> Void
    typealias DeactivateAction = (@escaping () -> Void) -> Void

    private let queue = DispatchQueue(label: "teleprompter.audio-session")
    private let stateLock = NSLock()
    private var nextToken: Token = 0
    private var activeToken: Token?
    private var pending: [(@escaping () -> Void) -> Void] = []
    private var busy = false

    private let performActivate: ActivateAction
    private let performDeactivate: DeactivateAction

    init(
        performActivate: @escaping ActivateAction,
        performDeactivate: @escaping DeactivateAction
    ) {
        self.performActivate = performActivate
        self.performDeactivate = performDeactivate
    }

    @discardableResult
    func activate(completion: @escaping (Bool) -> Void) -> Token {
        stateLock.lock()
        nextToken &+= 1
        if nextToken == 0 { nextToken = 1 }
        let token = nextToken
        activeToken = token
        stateLock.unlock()

        enqueue { [performActivate] done in
            performActivate { succeeded in
                done()
                completion(succeeded)
            }
        }
        return token
    }

    func deactivate(token: Token, completion: (() -> Void)? = nil) {
        enqueue { [weak self, performDeactivate] done in
            guard let self else {
                done()
                completion?()
                return
            }
            guard self.claimDeactivation(for: token) else {
                done()
                completion?()
                return
            }
            performDeactivate {
                done()
                completion?()
            }
        }
    }

    private func claimDeactivation(for token: Token) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard activeToken == token else { return false }
        activeToken = nil
        return true
    }

    private func enqueue(_ operation: @escaping (@escaping () -> Void) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pending.append(operation)
            self.pump()
        }
    }

    private func pump() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !busy, !pending.isEmpty else { return }
        busy = true
        let operation = pending.removeFirst()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let finish = Once()
            operation {
                self?.queue.async { [weak self] in
                    guard let self, finish.claim() else { return }
                    self.busy = false
                    self.pump()
                }
            }
        }
    }
}

private enum AudioSessionControl {
    static let shared = AudioSessionCoordinator(
        performActivate: { completion in
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker])
            } catch {
                completion(false)
                return
            }
            if #available(iOS 27.0, *) {
                session.activate(options: []) { activated, error in
                    completion(activated && error == nil)
                }
            } else {
                do {
                    try session.setActive(true)
                    completion(true)
                } catch {
                    completion(false)
                }
            }
        },
        performDeactivate: { completion in
            let session = AVAudioSession.sharedInstance()
            if #available(iOS 27.0, *) {
                session.deactivate(options: [.notifyOthersOnDeactivation]) { _, _ in
                    completion()
                }
            } else {
                try? session.setActive(false, options: [.notifyOthersOnDeactivation])
                completion()
            }
        }
    )
}

final class CameraRecorder: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published var gate: CameraGate = .unknown
    @Published var audioDenied = false
    @Published var isRecording = false
    @Published var startedAt: Date?
    @Published var finishedURL: URL? {
        didSet {
            guard !suppressReviewResume, oldValue != nil, finishedURL == nil else { return }
            resumeFromReview()
        }
    }
    @Published private(set) var acceptedStartCount = 0
    @Published var errorMessage: String?
    @Published private(set) var videoDevice: AVCaptureDevice?

    private let sessionQueue = DispatchQueue(label: "teleprompter.session")
    private let movieOutput = AVCaptureMovieFileOutput()
    private let audioSession: AudioSessionCoordinator
    private let audioAuthorizationStatus: () -> AVAuthorizationStatus
    private let hasAudioInputOverride: (() -> Bool)?
    private var didRequestStart = false
    private var wantsRunning = false
    private var isReviewing = false
    private var audioActivated = false
    private var audioSessionToken: AudioSessionCoordinator.Token?
    private var suppressReviewResume = false
    private var captureDevice: AVCaptureDevice?
    private var captureAngle: CGFloat = 90

    var isSessionPausedForReview: Bool {
        sessionQueue.sync { isReviewing }
    }

    convenience override init() {
        self.init(
            audioSession: AudioSessionControl.shared,
            audioAuthorizationStatus: { AVCaptureDevice.authorizationStatus(for: .audio) }
        )
    }

    init(
        audioSession: AudioSessionCoordinator,
        audioAuthorizationStatus: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) },
        hasAudioInput: (() -> Bool)? = nil
    ) {
        self.audioSession = audioSession
        self.audioAuthorizationStatus = audioAuthorizationStatus
        self.hasAudioInputOverride = hasAudioInput
        super.init()
        session.automaticallyConfiguresApplicationAudioSession = false
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sessionDidStart), name: .AVCaptureSessionDidStartRunning, object: session)
        center.addObserver(self, selector: #selector(sessionRuntimeError), name: .AVCaptureSessionRuntimeError, object: session)
        center.addObserver(self, selector: #selector(sessionInterruptionEnded), name: .AVCaptureSessionInterruptionEnded, object: session)
        center.addObserver(self, selector: #selector(appBecameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        let session = self.session
        let movieOutput = self.movieOutput
        let audioSession = self.audioSession
        let audioToken = self.audioSessionToken
        sessionQueue.async {
            if movieOutput.isRecording {
                movieOutput.stopRecording()
            }
            if session.isRunning {
                session.stopRunning()
            }
            if let audioToken {
                audioSession.deactivate(token: audioToken)
            }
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
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = false
            self.haltSession(releaseAudio: true)
        }
    }

    func startRecording() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Teleprompter-\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: url)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isRecording = true
            self.startedAt = Date()
            self.suppressReviewResume = true
            self.finishedURL = nil
            self.suppressReviewResume = false
            self.errorMessage = nil
        }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.session.isRunning, !self.movieOutput.isRecording else {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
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

    func activateAudioForSession(reportError: Bool, completion: @escaping () -> Void = {}) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = true
            self.activateAudio(reportError: reportError, then: completion)
        }
    }

    private var hasAudioInput: Bool {
        if let hasAudioInputOverride {
            return hasAudioInputOverride()
        }
        return session.inputs.contains { input in
            (input as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true
        }
    }

    private func resumeFromReview() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.isReviewing = false
            self.startSessionIfNeeded()
        }
    }

    private func requestAccessThenConfigure() {
        let videoStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let audioStatus = audioAuthorizationStatus()

        let proceed = { [weak self] in
            self?.sessionQueue.async { [weak self] in
                self?.configureSession()
            }
        }

        if videoStatus == .notDetermined || audioStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] videoGranted in
                guard let self else { return }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] audioGranted in
                    DispatchQueue.main.async { [weak self] in
                        self?.audioDenied = !audioGranted
                    }
                    if videoGranted {
                        proceed()
                    } else {
                        self?.sessionQueue.async { [weak self] in
                            self?.wantsRunning = false
                        }
                        DispatchQueue.main.async { [weak self] in
                            self?.gate = .denied
                        }
                    }
                }
            }
            return
        }

        DispatchQueue.main.async { [weak self] in
            self?.audioDenied = audioStatus != .authorized
        }
        if videoStatus == .authorized {
            configureSession()
        } else {
            wantsRunning = false
            DispatchQueue.main.async { [weak self] in
                self?.gate = .denied
            }
        }
    }

    private func configureSession() {
        guard wantsRunning, !isReviewing else { return }
        activateAudio(reportError: true) { [weak self] in
            self?.installInputs()
        }
    }

    private func installInputs() {
        guard wantsRunning, !isReviewing else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            wantsRunning = false
            DispatchQueue.main.async { [weak self] in
                self?.gate = .missing
            }
            return
        }
        captureDevice = device

        do {
            let videoInput = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(videoInput) else {
                wantsRunning = false
                DispatchQueue.main.async { [weak self] in
                    self?.gate = .missing
                }
                return
            }
            session.addInput(videoInput)
        } catch {
            wantsRunning = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.gate = .missing
                self.errorMessage = error.localizedDescription
            }
            return
        }

        if audioAuthorizationStatus() == .authorized,
           let mic = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.audioDenied = true
            }
        }

        guard session.canAddOutput(movieOutput) else {
            wantsRunning = false
            DispatchQueue.main.async { [weak self] in
                self?.gate = .missing
            }
            return
        }
        session.addOutput(movieOutput)

        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        applyMovieConnectionSettings()
        DispatchQueue.main.async { [weak self] in
            self?.videoDevice = device
        }

        sessionQueue.async { [weak self] in
            self?.startSessionIfNeeded()
        }
    }

    private func startSessionIfNeeded() {
        guard wantsRunning, !isReviewing, !session.inputs.isEmpty else { return }
        if session.isRunning, audioActivated || audioAuthorizationStatus() != .authorized || !hasAudioInput {
            publishReady()
            return
        }
        activateAudio(reportError: false) { [weak self] in
            guard let self, self.wantsRunning, !self.isReviewing, !self.session.inputs.isEmpty else { return }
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
        DispatchQueue.main.async { [weak self] in
            self?.gate = .ready
        }
    }

    @objc private func sessionDidStart() {
        sessionQueue.async { [weak self] in
            guard let self, self.wantsRunning, !self.isReviewing else { return }
            self.publishReady()
        }
    }

    private func activateAudio(reportError: Bool, then: @escaping () -> Void) {
        guard audioAuthorizationStatus() == .authorized else {
            audioActivated = false
            DispatchQueue.main.async { [weak self] in
                self?.audioDenied = true
            }
            guard wantsRunning, !isReviewing else { return }
            then()
            return
        }

        let token = audioSession.activate { [weak self] succeeded in
            guard let self else { return }
            self.sessionQueue.async { [weak self] in
                guard let self else { return }
                self.audioActivated = succeeded
                guard self.wantsRunning, !self.isReviewing else { return }
                if succeeded {
                    if self.audioAuthorizationStatus() == .authorized && self.hasAudioInput {
                        DispatchQueue.main.async { [weak self] in
                            self?.audioDenied = false
                        }
                    }
                } else {
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.audioDenied = true
                        if reportError {
                            self.errorMessage = "The microphone could not be started."
                        }
                    }
                }
                then()
            }
        }
        audioSessionToken = token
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
            audioActivated = false
            if let token = audioSessionToken {
                audioSessionToken = nil
                audioSession.deactivate(token: token)
            }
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
        DispatchQueue.main.async { [weak self] in
            self?.acceptedStartCount += 1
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
        if finishedOK {
            sessionQueue.async { [weak self] in
                guard let self else { return }
                self.isReviewing = true
                self.haltSession(releaseAudio: false)
            }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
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
