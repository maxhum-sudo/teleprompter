import AVFoundation
import AVKit
import Photos
import SwiftUI

struct ContentView: View {
    private enum ActiveSheet: String, Identifiable {
        case plan
        case acknowledgement

        var id: String { rawValue }
    }

    @AppStorage("script") private var script = ScriptMetrics.sample
    @AppStorage("fontSize") private var fontSize = 120.0
    @AppStorage("speed") private var speed = ScriptPace.initial
    @State private var showStage = false
    @FocusState private var editorFocused: Bool
    @EnvironmentObject private var purchases: PurchaseStore
    @AppStorage("hasUsedFreeRecording") private var hasUsedFreeRecording = false
    @AppStorage("hasAcknowledgedFreeRecordingTerms") private var hasAcknowledgedFreeRecordingTerms = false
    @State private var showPlan = false

    static func canStartStage(
        script: String,
        entitlementReady: Bool,
        isUnlocked: Bool,
        hasAcknowledgedTerms: Bool
    ) -> Bool {
        guard ScriptMetrics.canStart(script) else { return false }
        if !hasAcknowledgedTerms && !entitlementReady { return false }
        return !PurchaseCopy.shouldAcknowledgeTerms(
            entitlementReady: entitlementReady,
            isUnlocked: isUnlocked,
            hasAcknowledged: hasAcknowledgedTerms
        )
    }

    private var isStartEnabled: Bool {
        Self.canStartStage(
            script: script,
            entitlementReady: purchases.entitlementReady,
            isUnlocked: purchases.isUnlocked,
            hasAcknowledgedTerms: hasAcknowledgedFreeRecordingTerms
        )
    }

    private var shouldShowAcknowledgement: Bool {
        PurchaseCopy.shouldAcknowledgeTerms(
            entitlementReady: purchases.entitlementReady,
            isUnlocked: purchases.isUnlocked,
            hasAcknowledged: hasAcknowledgedFreeRecordingTerms
        )
    }

    private var activeSheet: Binding<ActiveSheet?> {
        Binding(
            get: {
                if shouldShowAcknowledgement {
                    return .acknowledgement
                }
                if showPlan {
                    return .plan
                }
                return nil
            },
            set: { newValue in
                if newValue != .plan {
                    showPlan = false
                }
            }
        )
    }

    var body: some View {
        ZStack {
            if showStage {
                StageView(
                    script: script,
                    fontSize: $fontSize,
                    speed: $speed,
                    onClose: { showStage = false },
                    showPlan: $showPlan
                )
            } else {
                editor
            }
        }
        .sheet(item: activeSheet) { sheet in
            switch sheet {
            case .plan:
                PlanView(store: purchases)
            case .acknowledgement:
                TermsAcknowledgement(
                    text: PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: hasUsedFreeRecording)
                ) {
                    hasAcknowledgedFreeRecordingTerms = true
                }
                .interactiveDismissDisabled(true)
                .presentationDragIndicator(.hidden)
            }
        }
        .onAppear(perform: liftSlowSavedSpeed)
    }

    /// Saved speeds from the old 40...280 slider sit in the crawl. Bring those up to a readable start.
    private func liftSlowSavedSpeed() {
        if speed < ScriptPace.minimum {
            speed = ScriptPace.initial
        } else if speed > ScriptPace.maximum {
            speed = ScriptPace.maximum
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("VidTeleprompter")
                    .font(.largeTitle.bold())
                Spacer()
                if purchases.isUnlocked {
                    Button("Plan") { showPlan = true }
                        .font(.headline)
                }
            }
            editorInstructions

            TextEditor(text: $script)
                .focused($editorFocused)
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                .foregroundStyle(.white)
                .frame(maxHeight: .infinity)

            Button {
                editorFocused = false
                showStage = true
            } label: {
                Text("Start")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(isStartEnabled ? Color.white : Color.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
            .disabled(!isStartEnabled)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black)
        .statusBarHidden(false)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editorFocused = false }
            }
        }
    }

    private var editorInstructions: some View {
        Text("Paste your script into the text box below by long pressing. The script scrolls over the front camera while you record. After recording, you can save the video or retake it.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct StageView: View {
    let script: String
    @Binding var fontSize: Double
    @Binding var speed: Double
    let onClose: () -> Void
    @Binding var showPlan: Bool

    @EnvironmentObject private var purchases: PurchaseStore
    @AppStorage("hasUsedFreeRecording") private var hasUsedFreeRecording = false
    @AppStorage("hasStartedRecording") private var hasStartedRecording = false
    private let funnel = PostHogFunnelReporter()
    @StateObject private var camera = CameraRecorder()
    @StateObject private var stage = StageController()
    @State private var showPaywall = false
    @State private var recordGate = 0
    @State private var isResolvingEntitlement = false
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var viewSize: CGSize = CGSize(width: 390, height: 844)
    @State private var scrub = ScriptScrub()
    @State private var hasDragged = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            ZStack {
                Color.black
                CameraPreview(session: camera.session, device: camera.videoDevice)
                ScriptOverlayRepresentable(stage: stage)
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(dragGesture)
            }
            .ignoresSafeArea()

            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 128, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.65), radius: 18)
            }

            if camera.finishedURL != nil {
                review
            } else {
                controls
            }
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { viewSize = geo.size }
                    .onChange(of: geo.size) { _, size in viewSize = size }
            }
            .ignoresSafeArea()
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            stage.prepare(script: script, fontSize: CGFloat(fontSize), speed: appliedSpeed(speed, fontSize: fontSize))
            camera.start()
        }
        .onDisappear {
            recordGate += 1
            isResolvingEntitlement = false
            countdownTask?.cancel()
            stage.isPlaying = false
            stage.stopClock()
            UIApplication.shared.isIdleTimerDisabled = false
            camera.stop()
        }
        .onChange(of: stage.isPlaying) { _, playing in
            if playing {
                stage.startClock()
            } else {
                stage.stopClock()
            }
        }
        .onChange(of: fontSize) { _, newValue in
            stage.prepare(script: script, fontSize: CGFloat(newValue), speed: appliedSpeed(speed, fontSize: newValue))
        }
        .onChange(of: speed) { _, newValue in
            stage.setSpeed(appliedSpeed(newValue, fontSize: fontSize))
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            recordGate += 1
            isResolvingEntitlement = false
            if countdown != nil {
                countdownTask?.cancel()
                countdown = nil
            }
        }
        .onChange(of: camera.isRecording) { wasRecording, isRecording in
            if wasRecording && !isRecording {
                stage.isPlaying = false
            }
        }
        .onChange(of: camera.acceptedStartCount) { _, count in
            guard count > 0 else { return }
            var memory = funnelMemory()
            let event = FunnelEvents.noteStart(accepted: true, memory: &memory)
            store(memory)
            report(event)
        }
        .onChange(of: camera.finishedURL) { _, url in
            if url != nil {
                stage.isPlaying = false
            }
            var memory = funnelMemory()
            let event = FunnelEvents.noteFinish(succeeded: url != nil, memory: &memory)
            store(memory)
            report(event)
        }
        .onChange(of: camera.errorMessage) { _, message in
            if message != nil {
                stage.isPlaying = false
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(store: purchases) {
                showPaywall = false
            }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { camera.errorMessage != nil },
                set: { if !$0 { camera.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(camera.errorMessage ?? "")
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                var nextScrub = scrub
                let alreadyDragging = nextScrub.didDrag
                let next = nextScrub.changed(
                    scroll: stage.scroll,
                    translationY: value.translation.height,
                    viewWidth: viewSize.width
                )
                scrub = nextScrub
                if !alreadyDragging {
                    stage.isPlaying = false
                    hasDragged = true
                }
                stage.setScroll(next)
            }
            .onEnded { _ in
                scrub = ScriptScrub()
            }
    }

    private var controls: some View {
        VStack {
            HStack {
                Button(action: closeTapped) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")
                Spacer()
                if !camera.isRecording && countdown == nil && purchases.isUnlocked {
                    Button("Plan") { showPlan = true }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .accessibilityLabel("Plan")
                }
                if camera.isRecording, let started = camera.startedAt {
                    TimelineView(.periodic(from: started, by: 0.2)) { context in
                        HStack(spacing: 6) {
                            Circle().fill(.red).frame(width: 8, height: 8)
                            Text(clock(context.date.timeIntervalSince(started)))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            Spacer()

            if camera.gate == .denied {
                permissionNotice(
                    title: "Camera access is off",
                    detail: "Turn it on to read over the front camera and record."
                )
            } else if camera.gate == .missing {
                permissionNotice(
                    title: "No front camera",
                    detail: "This device can't show the camera. You can still preview the script."
                )
            } else if camera.audioDenied && !camera.isRecording && camera.finishedURL == nil {
                Text("Microphone is off, so the video will be silent.")
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 8)
            }

            controlBar
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
        .foregroundStyle(.white)
    }

    private var controlBar: some View {
        VStack(spacing: 14) {
            if !camera.isRecording && countdown == nil {
                labeledSlider(title: "Speed", value: $speed, range: ScriptPace.minimum...ScriptPace.maximum)
                labeledSlider(title: "Size", value: $fontSize, range: 72...210)
                if !hasDragged {
                    Text("Drag the script to move it")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.72))
                }
            }

            HStack(spacing: 28) {
                if !camera.isRecording && countdown == nil {
                    Button {
                        stage.isPlaying = false
                        stage.setScroll(0)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.title3)
                            .frame(width: 56, height: 56)
                    }
                    .accessibilityLabel("Back to start")
                }

                Button {
                    if !stage.isPlaying {
                        stage.resetIfAtEnd()
                    }
                    stage.isPlaying.toggle()
                } label: {
                    Image(systemName: stage.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 56, height: 56)
                        .background(Color.white.opacity(0.16), in: Circle())
                }
                .accessibilityLabel(stage.isPlaying ? "Pause scrolling" : "Play scrolling")
                .disabled(camera.finishedURL != nil)

                recordButton
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private var recordButton: some View {
        Button(action: recordTapped) {
            ZStack {
                Circle()
                    .strokeBorder(.white, lineWidth: 3)
                    .frame(width: 68, height: 68)
                if isResolvingEntitlement {
                    ProgressView().tint(.white)
                } else if camera.isRecording {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.red)
                        .frame(width: 26, height: 26)
                } else {
                    Circle()
                        .fill(camera.gate == .ready ? .red : .red.opacity(0.35))
                        .frame(width: 54, height: 54)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(camera.gate != .ready && !camera.isRecording)
        .accessibilityLabel(isResolvingEntitlement ? "Checking purchase" : (camera.isRecording ? "Stop recording" : "Record"))
    }

    private func appliedSpeed(_ pace: Double, fontSize: Double) -> CGFloat {
        ScriptPace.pointsPerSecond(pace: pace, fontSize: fontSize)
    }

    private func labeledSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .frame(width: 52, alignment: .leading)
            Slider(value: value, in: range)
                .tint(.white)
        }
    }

    private func permissionNotice(title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
            if camera.gate == .denied {
                Button("Open Settings") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var review: some View {
        if let url = camera.finishedURL {
            ReviewView(
                url: url,
                notice: purchases.entitlementReady && !purchases.isUnlocked ? PurchaseCopy.saveTheFreeRecording : nil
            ) {
                camera.finishedURL = nil
                stage.setScroll(0)
            } onClose: {
                camera.stop()
                camera.finishedURL = nil
                onClose()
            }
        }
    }

    private func closeTapped() {
        if countdown != nil {
            countdownTask?.cancel()
            countdown = nil
            return
        }
        if camera.isRecording {
            stage.isPlaying = false
            camera.stopRecording()
            return
        }
        onClose()
    }

    private func recordTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        handleRecordTap()
    }

    private func handleRecordTap(didRefresh: Bool = false) {
        switch RecordAccess.decision(
            isRecording: camera.isRecording,
            isCountingDown: countdown != nil,
            entitlementReady: purchases.entitlementReady,
            isUnlocked: purchases.isUnlocked,
            hasUsedFreeRecording: hasUsedFreeRecording
        ) {
        case .stopOrCancel:
            if camera.isRecording {
                stage.isPlaying = false
                camera.stopRecording()
                return
            }
            if countdown != nil {
                countdownTask?.cancel()
                countdown = nil
            }
        case .waitForEntitlement:
            guard !didRefresh, !isResolvingEntitlement else { return }
            isResolvingEntitlement = true
            let gate = recordGate
            Task {
                await purchases.refreshEntitlements()
                guard gate == recordGate else { return }
                isResolvingEntitlement = false
                guard UIApplication.shared.applicationState == .active else { return }
                handleRecordTap(didRefresh: true)
            }
        case .startCountdown:
            beginCountdown()
        case .showPaywall:
            if didRefresh {
                if purchases.isUnlocked {
                    beginCountdown()
                } else {
                    showPaywall = true
                    report(FunnelEvents.noteRecordTap(.showPaywall))
                }
                return
            }
            guard !isResolvingEntitlement else { return }
            isResolvingEntitlement = true
            let gate = recordGate
            Task {
                await purchases.refreshEntitlements()
                guard gate == recordGate else { return }
                isResolvingEntitlement = false
                guard UIApplication.shared.applicationState == .active else { return }
                if purchases.isUnlocked {
                    beginCountdown()
                } else {
                    showPaywall = true
                    report(FunnelEvents.noteRecordTap(.showPaywall))
                }
            }
        }
    }

    private func funnelMemory() -> FunnelMemory {
        FunnelMemory(
            hasStartedRecording: hasStartedRecording,
            hasUsedFreeRecording: hasUsedFreeRecording
        )
    }

    private func store(_ memory: FunnelMemory) {
        hasStartedRecording = memory.hasStartedRecording
        hasUsedFreeRecording = memory.hasUsedFreeRecording
    }

    private func report(_ event: FunnelEvent?) {
        if let event {
            funnel.report(event)
        }
    }

    private func beginCountdown() {
        countdownTask = Task {
            for value in RecordingCountdown.steps {
                countdown = value
                try? await Task.sleep(for: .milliseconds(RecordingCountdown.stepMilliseconds))
                if Task.isCancelled { return }
            }
            countdown = nil
            guard UIApplication.shared.applicationState == .active else { return }
            stage.resetIfAtEnd()
            stage.isPlaying = true
            camera.startRecording()
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.videoGravity = .resizeAspectFill
        view.backgroundColor = .black
        view.configure(session: session, device: device)
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.configure(session: session, device: device)
    }
}

private final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private var device: AVCaptureDevice?
    private var lastLaidOutSize: CGSize = .zero
    private var hasAppliedOrientation = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionStarted),
            name: .AVCaptureSessionDidStartRunning,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func configure(session: AVCaptureSession, device: AVCaptureDevice?) {
        var needsOrientationUpdate = false
        if previewLayer.session !== session {
            previewLayer.session = session
            needsOrientationUpdate = true
        }
        if self.device !== device {
            self.device = device
            needsOrientationUpdate = true
        }
        if needsOrientationUpdate {
            hasAppliedOrientation = false
            applyPortraitOrientation()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastLaidOutSize || !hasAppliedOrientation else { return }
        lastLaidOutSize = bounds.size
        applyPortraitOrientation()
    }

    @objc private func sessionStarted(_ notification: Notification) {
        guard let session = notification.object as? AVCaptureSession else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, session === self.previewLayer.session else { return }
            self.applyPortraitOrientation()
        }
    }

    func applyPortraitOrientation() {
        guard let device, let connection = previewLayer.connection else { return }
        let rotation = PortraitVideoAngle.angle(for: device, previewLayer: previewLayer)
        guard connection.isVideoRotationAngleSupported(rotation) else { return }
        if connection.videoRotationAngle != rotation {
            connection.videoRotationAngle = rotation
        }
        if connection.isVideoMirroringSupported {
            if connection.automaticallyAdjustsVideoMirroring {
                connection.automaticallyAdjustsVideoMirroring = false
            }
            if !connection.isVideoMirrored {
                connection.isVideoMirrored = true
            }
        }
        hasAppliedOrientation = true
    }
}

private struct ScriptOverlayRepresentable: UIViewRepresentable {
    let stage: StageController

    func makeUIView(context: Context) -> ScriptOverlayView {
        let view = ScriptOverlayView()
        stage.attach(view)
        return view
    }

    func updateUIView(_ view: ScriptOverlayView, context: Context) {
        if stage.overlay !== view {
            stage.attach(view)
        }
        view.scroll = stage.scroll
        view.painter = stage.painter
    }
}

private struct ReviewView: View {
    let url: URL
    let notice: String?
    let onRecordAgain: () -> Void
    let onClose: () -> Void

    @State private var player: AVPlayer?
    @State private var saveState: SaveState = .idle
    @State private var showShare = false
    @Environment(\.scenePhase) private var scenePhase

    private enum SaveState: Equatable {
        case idle
        case saving
        case saved
        case needsSettings
        case failed(String)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                reviewHeader

                ViewThatFits(in: .vertical) {
                    reviewBody(scrollable: false)
                    ScrollView(.vertical) {
                        reviewBody(scrollable: true)
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 16)
            .foregroundStyle(.white)
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
            let player = AVPlayer(url: url)
            self.player = player
            player.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, saveState == .needsSettings {
                saveState = .idle
            }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(url: url)
        }
    }

    private var reviewHeader: some View {
        HStack {
            Button {
                dismiss(andThen: onClose)
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("Close")
            .disabled(saveState == .saving)
            .opacity(saveState == .saving ? 0.45 : 1)
            Spacer()
            Text("Recording")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
    }

    private func reviewBody(scrollable: Bool) -> some View {
        VStack(spacing: 16) {
            VideoPlayer(player: player)
                .frame(
                    minHeight: 220,
                    idealHeight: 220,
                    maxHeight: scrollable ? 220 : .infinity
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 16)

            if case .failed(let message) = saveState {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
            } else if saveState == .needsSettings {
                Text("Photos access is off. Turn it on in Settings, then tap Save to Photos.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
            }

            if let notice {
                Text(notice)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
            }

            HStack(spacing: 12) {
                Button(action: save) {
                    Text(saveLabel)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .disabled(saveState == .saving || saveState == .saved)

                Button {
                    showShare = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.headline)
                        .frame(minWidth: 52, minHeight: 48)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                }
                .accessibilityLabel("Share")
            }
            .padding(.horizontal, 16)

            Button("Record again") {
                dismiss(andThen: onRecordAgain)
            }
            .font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 8)
            .disabled(saveState == .saving)
        }
    }

    private func dismiss(andThen action: () -> Void) {
        guard saveState != .saving else { return }
        player?.pause()
        player = nil
        try? FileManager.default.removeItem(at: url)
        action()
    }

    private var saveLabel: String {
        switch saveState {
        case .idle: return "Save to Photos"
        case .saving: return "Saving…"
        case .saved: return "Saved"
        case .needsSettings: return "Open Settings"
        case .failed: return "Try again"
        }
    }

    private func save() {
        if saveState == .needsSettings {
            guard let settings = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(settings)
            return
        }
        saveState = .saving
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                saveState = .needsSettings
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
                saveState = .saved
            } catch {
                saveState = .failed(error.localizedDescription)
            }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        configurePopover(controller)
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {
        configurePopover(controller)
    }

    private func configurePopover(_ controller: UIActivityViewController) {
        guard let popover = controller.popoverPresentationController else { return }
        popover.sourceView = controller.view
        let bounds = controller.view.bounds
        popover.sourceRect = CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
        popover.permittedArrowDirections = []
    }
}

private struct TermsAcknowledgement: View {
    let text: String
    let onAcknowledge: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Before you record")
                    .font(.largeTitle.bold())
                Text(text)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onAcknowledge) {
                    Text("I understand")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .padding(.horizontal, 12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.black)
        .foregroundStyle(.white)
        .presentationBackground(Color.black)
    }
}
