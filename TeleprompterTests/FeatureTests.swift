import AVFoundation
import UIKit
import XCTest
@testable import Teleprompter

@MainActor
final class FeatureTests: XCTestCase {
    func testStartRequiresVisibleScriptText() {
        XCTAssertTrue(ScriptMetrics.canStart(ScriptMetrics.sample))
        XCTAssertTrue(ScriptMetrics.canStart("a"))
        XCTAssertFalse(ScriptMetrics.canStart(""))
        XCTAssertFalse(ScriptMetrics.canStart("   \n\t"))
    }

    func testSampleScriptIsWhatANewLaunchShows() {
        XCTAssertTrue(ScriptMetrics.canStart(ScriptMetrics.sample))
        XCTAssertTrue(ScriptMetrics.sample.contains("Look into the lens"))
    }

    func testLargerTypeAndLongerScriptsTakeMoreScrollRoom() {
        let small = ScriptPainter(text: ScriptMetrics.sample, fontSize: 40)
        let large = ScriptPainter(text: ScriptMetrics.sample, fontSize: 120)
        XCTAssertGreaterThan(large.textHeight, small.textHeight)
        XCTAssertEqual(large.fontSize, 120)

        let oneLine = ScriptPainter(text: "Hello", fontSize: 48)
        let manyLines = ScriptPainter(text: String(repeating: "Hello ", count: 400), fontSize: 48)
        XCTAssertGreaterThan(manyLines.textHeight, oneLine.textHeight)
    }

    func testTinyTypeDoesNotShrinkBelowAReadableSize() {
        let painter = ScriptPainter(text: "Hello", fontSize: 1)
        XCTAssertEqual(painter.fontSize, 24)
        XCTAssertGreaterThanOrEqual(painter.textHeight, 24)
    }

    func testBlankScriptStillHasALayout() {
        let painter = ScriptPainter(text: " \n\t", fontSize: 48)
        XCTAssertGreaterThanOrEqual(painter.textHeight, 48)
    }

    func testVideoSizeMatchesTheScreenAndStaysEven() {
        XCTAssertEqual(
            ScriptMetrics.outputSize(for: CGSize(width: 390, height: 844)),
            CGSize(width: 1080, height: 2338)
        )
        XCTAssertEqual(
            ScriptMetrics.outputSize(for: CGSize(width: 400, height: 800)),
            CGSize(width: 1080, height: 2160)
        )
        XCTAssertEqual(
            ScriptMetrics.outputSize(for: .zero),
            CGSize(width: 1080, height: 1920)
        )
        let size = ScriptMetrics.outputSize(for: CGSize(width: 390, height: 844))
        XCTAssertEqual(Int(size.width) % 2, 0)
        XCTAssertEqual(Int(size.height) % 2, 0)
    }

    func testSpeedRangeStartsReadableAndReachesAFastRead() {
        XCTAssertGreaterThanOrEqual(ScriptPace.minimum, 160)
        XCTAssertGreaterThanOrEqual(ScriptPace.maximum, 760)
        XCTAssertGreaterThan(ScriptPace.initial, ScriptPace.minimum)
        XCTAssertLessThan(ScriptPace.initial, ScriptPace.maximum)
        XCTAssertEqual(ScriptPace.pointsPerSecond(pace: 240, fontSize: 120), 240)
        XCTAssertEqual(ScriptPace.pointsPerSecond(pace: 240, fontSize: 240), 480)
    }

    func testScrollLimitMatchesTheDrawnScript() {
        let stage = StageController()
        stage.prepare(script: ScriptMetrics.sample, fontSize: 80, speed: 130)
        stage.setScroll(999_999)
        let painter = ScriptPainter(text: ScriptMetrics.sample, fontSize: 80)
        XCTAssertEqual(stage.scroll, painter.textHeight)
    }

    func testPlayingMovesAtTheChosenSpeedAndStopsAtTheEnd() {
        let stage = StageController()
        stage.prepare(script: String(repeating: "Read this line. ", count: 80), fontSize: 48, speed: 100)
        stage.setScroll(999_999)
        XCTAssertGreaterThan(stage.scroll, 250, "The script is too short to prove speed and the ending.")
        let end = stage.scroll

        stage.setScroll(0)
        stage.isPlaying = true
        stage.tick(dt: 1)
        XCTAssertEqual(stage.scroll, 100)
        XCTAssertTrue(stage.isPlaying)

        stage.setSpeed(40)
        stage.tick(dt: 0.5)
        XCTAssertEqual(stage.scroll, 120)

        stage.isPlaying = false
        stage.tick(dt: 1)
        XCTAssertEqual(stage.scroll, 120)

        stage.isPlaying = true
        stage.setScroll(end - 10)
        stage.setSpeed(100)
        stage.tick(dt: 1)
        XCTAssertEqual(stage.scroll, end)
        XCTAssertFalse(stage.isPlaying)
    }

    func testScrollCannotMoveBeforeTheStart() {
        let stage = StageController()
        stage.prepare(script: ScriptMetrics.sample, fontSize: 80, speed: 130)
        stage.setScroll(-40)
        XCTAssertEqual(stage.scroll, 0)
    }

    func testResetIfAtEndResetsOnlyWhenAtEndOfPreparedScript() {
        let stage = StageController()
        XCTAssertFalse(stage.isAtEnd)
        stage.resetIfAtEnd()
        XCTAssertEqual(stage.scroll, 0)

        let overlay = ScriptOverlayView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        stage.attach(overlay)
        stage.prepare(script: String(repeating: "Read this line. ", count: 80), fontSize: 48, speed: 100)
        XCTAssertFalse(stage.isAtEnd)

        stage.setScroll(50)
        XCTAssertFalse(stage.isAtEnd)
        stage.resetIfAtEnd()
        XCTAssertEqual(stage.scroll, 50)
        XCTAssertEqual(overlay.scroll, 50)

        stage.setScroll(999_999)
        XCTAssertTrue(stage.isAtEnd)
        stage.resetIfAtEnd()
        XCTAssertEqual(stage.scroll, 0)
        XCTAssertEqual(overlay.scroll, 0)
        XCTAssertFalse(stage.isAtEnd)

        stage.isPlaying = true
        stage.tick(dt: 1)
        XCTAssertEqual(stage.scroll, 100)
        XCTAssertTrue(stage.isPlaying)
    }

    func testANormalFrameAdvancesAndAHitchDoesNot() {
        XCTAssertTrue(ScrollClock.shouldAdvance(dt: 1.0 / 30.0))
        XCTAssertTrue(ScrollClock.shouldAdvance(dt: 0.249))
        XCTAssertFalse(ScrollClock.shouldAdvance(dt: 0))
        XCTAssertFalse(ScrollClock.shouldAdvance(dt: -0.1))
        XCTAssertFalse(ScrollClock.shouldAdvance(dt: 0.25))
        XCTAssertFalse(ScrollClock.shouldAdvance(dt: 2))
    }

    func testDraggingUpMovesForwardAndKeepsTheGrabPoint() {
        var scrub = ScriptScrub()
        let grabbed = scrub.changed(scroll: 200, translationY: -39, viewWidth: 390)
        XCTAssertEqual(grabbed, 308)
        XCTAssertTrue(scrub.didDrag)

        let further = scrub.changed(scroll: 0, translationY: -78, viewWidth: 390)
        XCTAssertEqual(further, 416, "A second move still uses the original grab point, not the latest scroll.")

        let back = scrub.changed(scroll: 416, translationY: 39, viewWidth: 390)
        XCTAssertEqual(back, 92)
    }

    func testDraggingWithAnUnknownWidthStillMoves() {
        let moved = ScriptScroll.dragged(start: 0, translationY: -10.8, viewWidth: 0)
        XCTAssertEqual(moved, 11_664)
    }

    func testReleasingTheDragStartsANewGrab() {
        var scrub = ScriptScrub()
        _ = scrub.changed(scroll: 50, translationY: -10, viewWidth: 390)
        scrub.reset()
        XCTAssertFalse(scrub.didDrag)
        let next = scrub.changed(scroll: 10, translationY: 0, viewWidth: 390)
        XCTAssertEqual(next, 10)
    }

    func testOverlayShowsTheGuideAndTheScript() {
        let bare = ScriptOverlayView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let guideOnly = opaquePixelCount(drawing: bare)
        XCTAssertGreaterThan(guideOnly, 50, "The reading guide line was not drawn.")

        let withScript = ScriptOverlayView(frame: bare.frame)
        withScript.painter = ScriptPainter(text: ScriptMetrics.sample, fontSize: 72)
        let withWords = opaquePixelCount(drawing: withScript)
        XCTAssertGreaterThan(withWords, guideOnly, "The script was not drawn over the guide.")
        XCTAssertFalse(withScript.isUserInteractionEnabled)
    }

    func testCountdownIsThreeTwoOne() {
        XCTAssertEqual(RecordingCountdown.steps, [3, 2, 1])
        XCTAssertEqual(RecordingCountdown.stepMilliseconds, 700)
    }

    func testRecordButtonChoices() {
        XCTAssertEqual(decision(recording: true, countdown: false, ready: false, unlocked: false, used: false), .stopOrCancel)
        XCTAssertEqual(decision(recording: false, countdown: true, ready: true, unlocked: true, used: true), .stopOrCancel)
        XCTAssertEqual(decision(recording: false, countdown: false, ready: false, unlocked: true, used: true), .waitForEntitlement)
        XCTAssertEqual(decision(recording: false, countdown: false, ready: true, unlocked: false, used: false), .startCountdown)
        XCTAssertEqual(decision(recording: false, countdown: false, ready: true, unlocked: true, used: true), .startCountdown)
        XCTAssertEqual(decision(recording: false, countdown: false, ready: true, unlocked: false, used: true), .showPaywall)
    }

    func testRecordBeforeTheCameraIsReadyDoesNotStart() async {
        let recorder = CameraRecorder()
        recorder.startRecording()
        let finished = await until(timeout: 2) {
            recorder.errorMessage == "The camera isn't ready." && recorder.isRecording == false
        }
        XCTAssertTrue(finished)
        XCTAssertNil(recorder.finishedURL)
        XCTAssertNil(recorder.startedAt)
    }

    func testAFinishedRecordingBecomesPlayback() async {
        let recorder = CameraRecorder()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("teleprompter-test-\(UUID().uuidString).mov")
        recorder.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: url, from: [], error: nil)
        let appeared = await until(timeout: 2) { recorder.finishedURL == url }
        XCTAssertTrue(appeared)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertNil(recorder.startedAt)
    }

    func testAFailedRecordingDoesNotBecomePlayback() async {
        let recorder = CameraRecorder()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("teleprompter-failed-\(UUID().uuidString).mov")
        let error = NSError(domain: AVFoundationErrorDomain, code: AVError.sessionNotRunning.rawValue)
        recorder.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: url, from: [], error: error)
        let settled = await until(timeout: 2) { recorder.errorMessage != nil && recorder.isRecording == false }
        XCTAssertTrue(settled)
        XCTAssertNil(recorder.finishedURL)
        XCTAssertFalse(recorder.errorMessage?.isEmpty ?? true)
        XCTAssertEqual(
            RecordAccess.decision(
                isRecording: false,
                isCountingDown: false,
                entitlementReady: true,
                isUnlocked: false,
                hasUsedFreeRecording: false
            ),
            .startCountdown,
            "A recording that never reaches playback must leave the free recording unused."
        )
    }

    func testAUsableFileStillReachesPlaybackWhenTheFinishReportsAnError() async {
        let recorder = CameraRecorder()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("teleprompter-usable-\(UUID().uuidString).mov")
        let error = NSError(
            domain: AVFoundationErrorDomain,
            code: AVError.sessionNotRunning.rawValue,
            userInfo: [AVErrorRecordingSuccessfullyFinishedKey: true]
        )
        recorder.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: url, from: [], error: error)
        let appeared = await until(timeout: 2) { recorder.finishedURL == url }
        XCTAssertTrue(appeared)
    }

    func testPortraitVideoDoesNotLieOnItsSide() {
        XCTAssertEqual(PortraitVideoAngle.resolve(relativeToPortrait: nil, horizonLevel: 0), 90)
        XCTAssertEqual(PortraitVideoAngle.resolve(relativeToPortrait: nil, horizonLevel: 180), 90)
        XCTAssertEqual(PortraitVideoAngle.resolve(relativeToPortrait: nil, horizonLevel: 90), 90)
        XCTAssertEqual(
            PortraitVideoAngle.resolve(relativeToPortrait: nil, horizonLevel: 270),
            90,
            "Holding the phone upside-down on iOS 17–26 must stay upright in this portrait-locked app."
        )
        XCTAssertEqual(PortraitVideoAngle.resolve(relativeToPortrait: 90, horizonLevel: 180), 90)
        XCTAssertEqual(PortraitVideoAngle.resolve(relativeToPortrait: 270, horizonLevel: 0), 270)
        XCTAssertEqual(
            PortraitVideoAngle.resolve(relativeToPortrait: 0, horizonLevel: 90),
            0,
            "A camera whose sensor is already upright in portrait must not be turned on its side."
        )
    }

    func testCameraRecorderDisablesAutomaticAudioSessionConfiguration() {
        let recorder = CameraRecorder()
        XCTAssertFalse(recorder.session.automaticallyConfiguresApplicationAudioSession)
    }

    func testAudioSessionCoordinatorIgnoresStaleAndDuplicateDeactivations() async {
        let activateCount = LockedValue(0)
        let deactivateCount = LockedValue(0)
        let coordinator = AudioSessionCoordinator(
            performActivate: { completion in
                activateCount.withValue { $0 += 1 }
                completion(true)
            },
            performDeactivate: { completion in
                deactivateCount.withValue { $0 += 1 }
                completion()
            }
        )

        let firstDone = LockedValue(false)
        let firstToken = coordinator.activate { _ in firstDone.value = true }
        let activatedFirst = await until(timeout: 2) { firstDone.value }
        XCTAssertTrue(activatedFirst)

        let secondDone = LockedValue(false)
        let secondToken = coordinator.activate { _ in secondDone.value = true }
        let activatedSecond = await until(timeout: 2) { secondDone.value }
        XCTAssertTrue(activatedSecond)
        XCTAssertEqual(activateCount.value, 2)

        let staleDone = LockedValue(false)
        coordinator.deactivate(token: firstToken) { staleDone.value = true }
        let finishedStale = await until(timeout: 2) { staleDone.value }
        XCTAssertTrue(finishedStale)
        XCTAssertEqual(deactivateCount.value, 0, "A stale token must not deactivate a newer recorder's audio session.")

        let currentDone = LockedValue(false)
        coordinator.deactivate(token: secondToken) { currentDone.value = true }
        let finishedCurrent = await until(timeout: 2) { currentDone.value }
        XCTAssertTrue(finishedCurrent)
        XCTAssertEqual(deactivateCount.value, 1)

        let duplicateDone = LockedValue(false)
        coordinator.deactivate(token: secondToken) { duplicateDone.value = true }
        let finishedDuplicate = await until(timeout: 2) { duplicateDone.value }
        XCTAssertTrue(finishedDuplicate)
        XCTAssertEqual(deactivateCount.value, 1, "Deactivating the same token twice must only deactivate once.")
    }

    func testAudioSessionCoordinatorSkipsQueuedDeactivationWhenNewerActivationArrives() async {
        let pendingActivations = LockedValue<[(Bool) -> Void]>([])
        let deactivateCount = LockedValue(0)
        let coordinator = AudioSessionCoordinator(
            performActivate: { completion in
                pendingActivations.withValue { $0.append(completion) }
            },
            performDeactivate: { completion in
                deactivateCount.withValue { $0 += 1 }
                completion()
            }
        )

        let firstToken = coordinator.activate { _ in }
        let firstQueued = await until(timeout: 2) { pendingActivations.value.count == 1 }
        XCTAssertTrue(firstQueued)

        let staleDeactivateDone = LockedValue(false)
        coordinator.deactivate(token: firstToken) { staleDeactivateDone.value = true }

        let secondActivated = LockedValue(false)
        let secondToken = coordinator.activate { _ in secondActivated.value = true }

        let finishFirst = pendingActivations.withValue { $0.first }
        finishFirst?(true)

        let secondStarted = await until(timeout: 2) {
            staleDeactivateDone.value && pendingActivations.value.count == 2
        }
        XCTAssertTrue(secondStarted)
        XCTAssertEqual(deactivateCount.value, 0)

        let finishSecond = pendingActivations.withValue { $0.last }
        finishSecond?(true)
        let completedSecond = await until(timeout: 2) { secondActivated.value }
        XCTAssertTrue(completedSecond)
        XCTAssertEqual(deactivateCount.value, 0)

        let finalDeactivateDone = LockedValue(false)
        coordinator.deactivate(token: secondToken) { finalDeactivateDone.value = true }
        let finishedFinal = await until(timeout: 2) { finalDeactivateDone.value }
        XCTAssertTrue(finishedFinal)
        XCTAssertEqual(deactivateCount.value, 1)
    }

    func testCameraRecorderStopAndDeinitRespectAudioOwnershipAndAvoidDoubleDeactivation() async {
        let activateCount = LockedValue(0)
        let deactivateCount = LockedValue(0)
        let coordinator = AudioSessionCoordinator(
            performActivate: { completion in
                activateCount.withValue { $0 += 1 }
                completion(true)
            },
            performDeactivate: { completion in
                deactivateCount.withValue { $0 += 1 }
                completion()
            }
        )

        var unused: CameraRecorder? = CameraRecorder(
            audioSession: coordinator,
            audioAuthorizationStatus: { .authorized },
            hasAudioInput: { true }
        )
        unused?.stop()
        unused = nil
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(deactivateCount.value, 0)

        var first: CameraRecorder? = CameraRecorder(
            audioSession: coordinator,
            audioAuthorizationStatus: { .authorized },
            hasAudioInput: { true }
        )
        let firstReady = LockedValue(false)
        first?.activateAudioForSession(reportError: false) { firstReady.value = true }
        let activatedFirst = await until(timeout: 2) { firstReady.value }
        XCTAssertTrue(activatedFirst)
        XCTAssertEqual(activateCount.value, 1)

        var second: CameraRecorder? = CameraRecorder(
            audioSession: coordinator,
            audioAuthorizationStatus: { .authorized },
            hasAudioInput: { true }
        )
        let secondReady = LockedValue(false)
        second?.activateAudioForSession(reportError: false) { secondReady.value = true }
        let activatedSecond = await until(timeout: 2) { secondReady.value }
        XCTAssertTrue(activatedSecond)
        XCTAssertEqual(activateCount.value, 2)

        first = nil
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(
            deactivateCount.value,
            0,
            "Deallocating a dismissed recorder after a new stage started must not deactivate the active audio session."
        )

        second?.stop()
        let deactivatedOnce = await until(timeout: 2) { deactivateCount.value == 1 }
        XCTAssertTrue(deactivatedOnce)

        second = nil
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(deactivateCount.value, 1, "Deinit after stop() must not deactivate audio a second time.")
    }

    func testAudioActivationIsSkippedWhenMicrophonePermissionIsDeniedOrRestricted() async {
        for status in [AVAuthorizationStatus.denied, AVAuthorizationStatus.restricted] {
            let activateCount = LockedValue(0)
            let coordinator = AudioSessionCoordinator(
                performActivate: { completion in
                    activateCount.withValue { $0 += 1 }
                    completion(true)
                },
                performDeactivate: { $0() }
            )
            let recorder = CameraRecorder(
                audioSession: coordinator,
                audioAuthorizationStatus: { status },
                hasAudioInput: { false }
            )
            let continued = LockedValue(false)
            recorder.activateAudioForSession(reportError: true) { continued.value = true }
            let settled = await until(timeout: 2) { continued.value && recorder.audioDenied }
            XCTAssertTrue(settled)
            XCTAssertEqual(activateCount.value, 0)
            XCTAssertNil(recorder.errorMessage)
            recorder.stop()
        }
    }

    func testAudioDeniedResetsAfterTransientFailureOnlyWhenAudioInputIsPresent() async {
        let shouldSucceed = LockedValue(false)
        let hasMicInput = LockedValue(true)
        let coordinator = AudioSessionCoordinator(
            performActivate: { completion in
                completion(shouldSucceed.value)
            },
            performDeactivate: { $0() }
        )
        let recorder = CameraRecorder(
            audioSession: coordinator,
            audioAuthorizationStatus: { .authorized },
            hasAudioInput: { hasMicInput.value }
        )

        recorder.activateAudioForSession(reportError: true)
        let failed = await until(timeout: 2) {
            recorder.audioDenied && recorder.errorMessage == "The microphone could not be started."
        }
        XCTAssertTrue(failed)

        shouldSucceed.value = true
        hasMicInput.value = false
        let noInputDone = LockedValue(false)
        recorder.activateAudioForSession(reportError: false) { noInputDone.value = true }
        let completedWithoutInput = await until(timeout: 2) { noInputDone.value }
        XCTAssertTrue(completedWithoutInput)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(recorder.audioDenied, "audioDenied must stay true when no audio input is attached.")

        hasMicInput.value = true
        recorder.activateAudioForSession(reportError: false)
        let recovered = await until(timeout: 2) { !recorder.audioDenied }
        XCTAssertTrue(recovered, "audioDenied must clear once activation succeeds with mic authorization and an audio input.")
        recorder.stop()
    }

    func testCameraRecorderPausesForReviewAndResumesWhenDismissed() async {
        let activateCount = LockedValue(0)
        let coordinator = AudioSessionCoordinator(
            performActivate: { completion in
                activateCount.withValue { $0 += 1 }
                completion(true)
            },
            performDeactivate: { $0() }
        )
        let recorder = CameraRecorder(
            audioSession: coordinator,
            audioAuthorizationStatus: { .authorized },
            hasAudioInput: { true }
        )
        XCTAssertFalse(recorder.isSessionPausedForReview)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("teleprompter-review-\(UUID().uuidString).mov")
        recorder.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: url, from: [], error: nil)
        let finished = await until(timeout: 2) { recorder.finishedURL == url }
        XCTAssertTrue(finished)
        XCTAssertTrue(recorder.isSessionPausedForReview)

        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(recorder.isSessionPausedForReview)
        XCTAssertEqual(activateCount.value, 0)

        recorder.finishedURL = nil
        let resumed = await until(timeout: 2) { !recorder.isSessionPausedForReview }
        XCTAssertTrue(resumed)

        recorder.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: url, from: [], error: nil)
        let finishedAgain = await until(timeout: 2) { recorder.finishedURL == url }
        XCTAssertTrue(finishedAgain)
        XCTAssertTrue(recorder.isSessionPausedForReview)

        recorder.startRecording()
        let rejected = await until(timeout: 2) {
            recorder.errorMessage == "The camera isn't ready." && !recorder.isRecording
        }
        XCTAssertTrue(rejected)
        XCTAssertTrue(recorder.isSessionPausedForReview, "startRecording() clearing finishedURL must not spuriously trigger review resume.")
        recorder.stop()
    }

    func testRecordingOnAFrontCameraProducesAPlayableFile() async throws {
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil else {
            throw XCTSkip("This simulator has no front camera, so a live recording cannot be produced here.")
        }
        let video = AVCaptureDevice.authorizationStatus(for: .video)
        if video == .notDetermined {
            let granted = await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { continuation.resume(returning: $0) }
            }
            guard granted else {
                XCTFail("Camera access was denied, so recording cannot be tested.")
                return
            }
        } else if video != .authorized {
            XCTFail("Camera access is \(video). Recording cannot start.")
            return
        }

        let recorder = CameraRecorder()
        recorder.start()
        let ready = await until(timeout: 8) { recorder.gate == .ready || recorder.gate == .denied || recorder.gate == .missing }
        XCTAssertTrue(ready)
        XCTAssertEqual(recorder.gate, .ready)
        recorder.startRecording()
        let rolling = await until(timeout: 3) { recorder.isRecording && recorder.errorMessage == nil }
        XCTAssertTrue(rolling, recorder.errorMessage ?? "Recording did not start.")
        try await Task.sleep(for: .milliseconds(700))
        recorder.stopRecording()
        let stopped = await until(timeout: 5) { recorder.finishedURL != nil }
        XCTAssertTrue(stopped, recorder.errorMessage ?? "The recording did not finish.")
        let url = try XCTUnwrap(recorder.finishedURL)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0.2)
        recorder.stop()
    }

    func testPurchaseCopyKeepsPricesOutUntilStoreKitSendsThem() {
        XCTAssertEqual(PurchaseCopy.unlockTitle(price: nil), "Unlock, one-time purchase")
        XCTAssertEqual(PurchaseCopy.unlockTitle(price: "$4.99"), "Unlock for $4.99, one-time purchase")
        XCTAssertEqual(PurchaseCopy.monthlyTitle(price: nil), "Teleprompter Monthly, renews automatically")
        XCTAssertEqual(PurchaseCopy.monthlyTitle(price: "$0.99"), "Teleprompter Monthly · $0.99 a month, renews automatically")
        XCTAssertTrue(PurchaseCopy.unlockTitle(price: "$4.99").contains("one-time purchase"))
        XCTAssertTrue(PurchaseCopy.monthlyTitle(price: "$0.99").contains("renews automatically"))
        XCTAssertFalse(PurchaseCopy.unlockTitle(price: nil).contains("$"))
        XCTAssertFalse(PurchaseCopy.monthlyTitle(price: nil).contains("$"))
        XCTAssertTrue(PurchaseCopy.subscriptionTerms.contains("within 24 hours"))
        XCTAssertTrue(PurchaseCopy.subscriptionTerms.contains("Apple Account"))
        XCTAssertTrue(PurchaseCopy.sameAccess.contains("both unlock recording"))
        XCTAssertTrue(PurchaseCopy.sameAccess.contains("one-time purchase"))
        XCTAssertTrue(PurchaseCopy.sameAccess.contains("renews automatically"))
        XCTAssertTrue(PurchaseCopy.unlockDoesNotCancel.contains("does not auto-cancel"))
        XCTAssertTrue(PurchaseCopy.unlockDoesNotCancel.contains("no refund"))
        XCTAssertTrue(PurchaseCopy.unlockDoesNotCancel.contains("your subscriptions"))
        XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("as many times as you want"))
        XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("first finished recording is free to save"))
        XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("After that recording"))
        XCTAssertFalse(PurchaseCopy.beforeYouRecord.contains("next time you tap Record"))
        XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("Unlock"))
        XCTAssertTrue(PurchaseCopy.beforeYouRecord.contains("Teleprompter Monthly"))
        XCTAssertTrue(PurchaseCopy.afterTheFreeRecording.contains("free recording has been used"))
        XCTAssertTrue(PurchaseCopy.afterTheFreeRecording.contains("red Record button"))
        XCTAssertFalse(PurchaseCopy.afterTheFreeRecording.contains("free to save"))
        XCTAssertTrue(PurchaseCopy.afterTheFreeRecording.contains("Unlock"))
        XCTAssertTrue(PurchaseCopy.afterTheFreeRecording.contains("Teleprompter Monthly"))
        XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Save to Photos"))
        XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Share"))
        XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Record again returns to the prompter"))
        XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("red Record button"))
        XCTAssertFalse(PurchaseCopy.saveTheFreeRecording.contains("next time you tap Record"))
        XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Unlock"))
        XCTAssertTrue(PurchaseCopy.saveTheFreeRecording.contains("Teleprompter Monthly"))
        XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: false, isUnlocked: false, hasUsedFreeRecording: false), .none)
        XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: true, isUnlocked: true, hasUsedFreeRecording: false), .none)
        XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: true, isUnlocked: true, hasUsedFreeRecording: true), .none)
        XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: true, isUnlocked: false, hasUsedFreeRecording: false), .beforeFreeRecording)
        XCTAssertEqual(PurchaseCopy.editorNotice(entitlementReady: true, isUnlocked: false, hasUsedFreeRecording: true), .freeRecordingUsed)
        let combined = [
            PurchaseCopy.sameAccess,
            PurchaseCopy.unlockDoesNotCancel,
            PurchaseCopy.subscriptionTerms,
            PurchaseCopy.beforeYouRecord,
            PurchaseCopy.afterTheFreeRecording,
            PurchaseCopy.saveTheFreeRecording,
            PurchaseCopy.payOncePoints.joined(separator: " "),
            PurchaseCopy.payMonthlyPoints.joined(separator: " "),
            PurchaseCopy.payOnceCadence,
            PurchaseCopy.payMonthlyCadence,
        ].joined(separator: " ")
        XCTAssertFalse(combined.lowercased().contains("free trial"))
        XCTAssertFalse(combined.lowercased().contains("only way"))
        XCTAssertFalse(PurchaseCopy.subscriptionTerms.contains("$"))
        XCTAssertFalse(PurchaseCopy.beforeYouRecord.contains("$"))
        XCTAssertFalse(PurchaseCopy.afterTheFreeRecording.contains("$"))
        XCTAssertFalse(PurchaseCopy.saveTheFreeRecording.contains("$"))
        XCTAssertEqual(PurchaseCopy.payOncePoints, [
            "Own current features forever",
            "Updates included",
        ])
        XCTAssertEqual(PurchaseCopy.payMonthlyPoints, [
            "Lowest price for a month",
            "Updates included",
        ])
        XCTAssertEqual(PurchaseCopy.payOncePoints.count, 2)
        XCTAssertEqual(PurchaseCopy.payMonthlyPoints.count, 2)
        XCTAssertFalse(PurchaseCopy.payOncePoints.joined().contains("$"))
        XCTAssertFalse(PurchaseCopy.payMonthlyPoints.joined().contains("$"))
        XCTAssertFalse(PurchaseCopy.payMonthlyPoints.joined().lowercased().contains("free trial"))
        XCTAssertTrue(PurchaseCopy.payOnceCadence.contains("One-time"))
        XCTAssertTrue(PurchaseCopy.payMonthlyCadence.contains("Renews"))
        XCTAssertNil(PurchaseCopy.cardPrice(displayPrice: nil, perMonth: false))
        XCTAssertNil(PurchaseCopy.cardPrice(displayPrice: "", perMonth: true))
        XCTAssertEqual(PurchaseCopy.cardPrice(displayPrice: "$4.99", perMonth: false), "$4.99")
        XCTAssertEqual(PurchaseCopy.cardPrice(displayPrice: "$0.99", perMonth: true), "$0.99 / month")
        XCTAssertEqual(PurchaseCopy.cardPrice(displayPrice: "4,99 €", perMonth: true), "4,99 € / month")
    }

    func testFreeThenPaidTermsRequireAcknowledgement() {
        XCTAssertFalse(PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: false, isUnlocked: false, hasAcknowledged: false))
        XCTAssertFalse(PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: true, isUnlocked: true, hasAcknowledged: false))
        XCTAssertFalse(PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: true, isUnlocked: false, hasAcknowledged: true))
        XCTAssertTrue(PurchaseCopy.shouldAcknowledgeTerms(entitlementReady: true, isUnlocked: false, hasAcknowledged: false))
        XCTAssertEqual(PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: false), PurchaseCopy.beforeYouRecord)
        XCTAssertEqual(PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: true), PurchaseCopy.afterTheFreeRecording)
        XCTAssertFalse(PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: false).lowercased().contains("free trial"))
        XCTAssertFalse(PurchaseCopy.acknowledgementCopy(hasUsedFreeRecording: true).contains("free to save"))
    }

    func testStartButtonStaysDisabledUntilTermsOrEntitlementSettle() {
        XCTAssertFalse(
            ContentView.canStartStage(
                script: "   \n",
                entitlementReady: true,
                isUnlocked: true,
                hasAcknowledgedTerms: true
            )
        )
        XCTAssertFalse(
            ContentView.canStartStage(
                script: ScriptMetrics.sample,
                entitlementReady: false,
                isUnlocked: false,
                hasAcknowledgedTerms: false
            )
        )
        XCTAssertFalse(
            ContentView.canStartStage(
                script: ScriptMetrics.sample,
                entitlementReady: true,
                isUnlocked: false,
                hasAcknowledgedTerms: false
            )
        )
        XCTAssertTrue(
            ContentView.canStartStage(
                script: ScriptMetrics.sample,
                entitlementReady: true,
                isUnlocked: false,
                hasAcknowledgedTerms: true
            )
        )
        XCTAssertTrue(
            ContentView.canStartStage(
                script: ScriptMetrics.sample,
                entitlementReady: true,
                isUnlocked: true,
                hasAcknowledgedTerms: false
            )
        )
        XCTAssertTrue(
            ContentView.canStartStage(
                script: ScriptMetrics.sample,
                entitlementReady: false,
                isUnlocked: false,
                hasAcknowledgedTerms: true
            )
        )
    }

    func testFirstRecordingStartsOnceAndARejectedStartDoesNotCount() {
        var memory = FunnelMemory()
        XCTAssertNil(FunnelEvents.noteStart(accepted: false, memory: &memory))
        XCTAssertFalse(memory.hasStartedRecording)

        XCTAssertEqual(FunnelEvents.noteStart(accepted: true, memory: &memory), .firstRecordingStarted)
        XCTAssertTrue(memory.hasStartedRecording)
        XCTAssertNil(FunnelEvents.noteStart(accepted: true, memory: &memory))
    }

    func testFirstFinishedRecordingSendsOnce() {
        var memory = FunnelMemory()
        XCTAssertNil(FunnelEvents.noteFinish(succeeded: false, memory: &memory))
        XCTAssertFalse(memory.hasUsedFreeRecording)

        XCTAssertEqual(FunnelEvents.noteFinish(succeeded: true, memory: &memory), .firstRecordingCompleted)
        XCTAssertTrue(memory.hasUsedFreeRecording)
        XCTAssertNil(FunnelEvents.noteFinish(succeeded: true, memory: &memory))
        XCTAssertTrue(memory.hasUsedFreeRecording)
    }

    func testPaywallViewSendsOnEveryPaywallTap() {
        XCTAssertEqual(FunnelEvents.noteRecordTap(.showPaywall), .paywallViewed)
        XCTAssertEqual(FunnelEvents.noteRecordTap(.showPaywall), .paywallViewed)
        XCTAssertNil(FunnelEvents.noteRecordTap(.startCountdown))
        XCTAssertNil(FunnelEvents.noteRecordTap(.stopOrCancel))
        XCTAssertNil(FunnelEvents.noteRecordTap(.waitForEntitlement))
    }

    func testEntitlementRule() {
        XCTAssertEqual(RecordingEntitlement.resolve(hasUnlock: false, hasMonthly: false), .none)
        XCTAssertEqual(RecordingEntitlement.resolve(hasUnlock: false, hasMonthly: true), .monthly)
        XCTAssertEqual(RecordingEntitlement.resolve(hasUnlock: true, hasMonthly: false), .unlock)
        XCTAssertEqual(RecordingEntitlement.resolve(hasUnlock: true, hasMonthly: true), .both)
    }

    private func decision(
        recording: Bool,
        countdown: Bool,
        ready: Bool,
        unlocked: Bool,
        used: Bool
    ) -> RecordTap {
        RecordAccess.decision(
            isRecording: recording,
            isCountingDown: countdown,
            entitlementReady: ready,
            isUnlocked: unlocked,
            hasUsedFreeRecording: used
        )
    }

    private func opaquePixelCount(drawing view: ScriptOverlayView) -> Int {
        UIGraphicsBeginImageContextWithOptions(view.bounds.size, false, 1)
        view.draw(view.bounds)
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        guard let cgImage = image?.cgImage,
              let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            return 0
        }
        var count = 0
        let length = CFDataGetLength(data)
        var index = 3
        while index < length {
            if bytes[index] > 20 { count += 1 }
            index += 4
        }
        return count
    }

    private func until(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }
}

private final class LockedValue<Value> {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        storage = value
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }

    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}
