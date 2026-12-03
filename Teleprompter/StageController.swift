import UIKit

@MainActor
final class StageController: ObservableObject {
    @Published var isPlaying = false {
        didSet {
            if !isPlaying {
                stopClock()
            }
        }
    }
    private(set) var scroll: CGFloat = 0

    private(set) var painter: ScriptPainter?
    private var textHeight: CGFloat = 0
    private var speed: CGFloat = 130
    private var timer: Timer?
    private var lastTick: Date?
    weak var overlay: ScriptOverlayView?

    var isAtEnd: Bool {
        textHeight > 0 && scroll >= textHeight
    }

    func prepare(script: String, fontSize: CGFloat, speed: CGFloat) {
        self.speed = speed
        let overlayPainter = ScriptPainter(text: script, fontSize: fontSize)
        painter = overlayPainter
        textHeight = overlayPainter.textHeight
        overlay?.painter = overlayPainter
        setScroll(min(scroll, textHeight))
    }

    func setSpeed(_ speed: CGFloat) {
        self.speed = speed
    }

    func setScroll(_ value: CGFloat) {
        let clamped = min(max(0, value), textHeight)
        scroll = clamped
        overlay?.scroll = clamped
    }

    func resetIfAtEnd() {
        if isAtEnd {
            setScroll(0)
        }
    }

    func startClock() {
        guard isPlaying, timer == nil else { return }
        lastTick = Date()
        let newTimer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.handleClockTick(now: Date())
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    func stopClock() {
        timer?.invalidate()
        timer = nil
        lastTick = nil
    }

    private func handleClockTick(now: Date) {
        guard isPlaying else {
            stopClock()
            return
        }
        let previous = lastTick
        lastTick = now
        guard let previous else { return }
        let dt = now.timeIntervalSince(previous)
        guard ScrollClock.shouldAdvance(dt: dt) else { return }
        tick(dt: CGFloat(dt))
    }

    func tick(dt: CGFloat) {
        guard isPlaying else { return }
        let next = scroll + speed * dt
        if next >= textHeight {
            setScroll(textHeight)
            isPlaying = false
        } else {
            setScroll(next)
        }
    }

    func attach(_ overlay: ScriptOverlayView) {
        self.overlay = overlay
        overlay.painter = painter
        overlay.scroll = scroll
    }
}
