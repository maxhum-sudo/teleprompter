import Foundation
import PostHog

enum FunnelEvent: String, Equatable {
    case firstRecordingStarted = "first_recording_started"
    case firstRecordingCompleted = "first_recording_completed"
    case paywallViewed = "paywall_viewed"
}

struct FunnelMemory: Equatable {
    var hasStartedRecording = false
    var hasUsedFreeRecording = false
}

enum FunnelEvents {
    /// `accepted` is true only after the camera has begun writing the file.
    static func noteStart(accepted: Bool, memory: inout FunnelMemory) -> FunnelEvent? {
        guard accepted, !memory.hasStartedRecording else { return nil }
        memory.hasStartedRecording = true
        return .firstRecordingStarted
    }

    /// A later finished recording keeps the free-recording flag and sends nothing.
    static func noteFinish(succeeded: Bool, memory: inout FunnelMemory) -> FunnelEvent? {
        guard succeeded, !memory.hasUsedFreeRecording else { return nil }
        memory.hasUsedFreeRecording = true
        return .firstRecordingCompleted
    }

    static func noteRecordTap(_ tap: RecordTap) -> FunnelEvent? {
        tap == .showPaywall ? .paywallViewed : nil
    }
}

protocol FunnelReporting {
    func report(_ event: FunnelEvent)
}

struct PostHogFunnelReporter: FunnelReporting {
    func report(_ event: FunnelEvent) {
        guard ProcessInfo.processInfo.environment["TELEPROMPTER_TESTS"] != "1" else { return }
        PostHogSDK.shared.capture(event.rawValue)
    }
}
