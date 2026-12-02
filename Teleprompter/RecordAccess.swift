enum RecordingCountdown {
    static let steps = [3, 2, 1]
    static let stepMilliseconds = 700
}

enum RecordTap: Equatable {
    case stopOrCancel
    case waitForEntitlement
    case startCountdown
    case showPaywall
}

enum RecordAccess {
    static func decision(
        isRecording: Bool,
        isCountingDown: Bool,
        entitlementReady: Bool,
        isUnlocked: Bool,
        hasUsedFreeRecording: Bool
    ) -> RecordTap {
        if isRecording || isCountingDown {
            return .stopOrCancel
        }
        if !entitlementReady {
            return .waitForEntitlement
        }
        if isUnlocked || !hasUsedFreeRecording {
            return .startCountdown
        }
        return .showPaywall
    }
}
