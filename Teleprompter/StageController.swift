import UIKit

@MainActor
final class StageController: ObservableObject {
    @Published var isPlaying = false
    @Published private(set) var scroll: CGFloat = 0

    private(set) var painter: ScriptPainter?
    private var textHeight: CGFloat = 0
    private var speed: CGFloat = 130
    weak var overlay: ScriptOverlayView?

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
