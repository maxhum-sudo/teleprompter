import UIKit

final class ScriptOverlayView: UIView {
    var painter: ScriptPainter? {
        didSet {
            if painter !== oldValue {
                setNeedsDisplay()
            }
        }
    }

    var scroll: CGFloat = 0 {
        didSet {
            if scroll != oldValue {
                setNeedsDisplay()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        contentScaleFactor = window?.screen.scale ?? traitCollection.displayScale
    }

    override func draw(_ rect: CGRect) {
        guard bounds.width > 1, bounds.height > 1, let context = UIGraphicsGetCurrentContext() else { return }

        let guideY = bounds.height * ScriptMetrics.readingLineRatio
        context.saveGState()
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.55).cgColor)
        context.setLineWidth(1)
        let margin = bounds.width * ScriptMetrics.sideInsetRatio
        context.move(to: CGPoint(x: margin, y: guideY))
        context.addLine(to: CGPoint(x: bounds.width - margin, y: guideY))
        context.strokePath()
        context.restoreGState()

        guard let painter else { return }
        let scale = bounds.width / ScriptMetrics.canvasWidth
        let canvasHeight = bounds.height / scale
        context.saveGState()
        // UIKit's context is top-left. Flip and scale into video pixels, bottom-left origin.
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: scale, y: -scale)
        painter.draw(in: context, canvasHeight: canvasHeight, scroll: scroll)
        context.restoreGState()
    }
}
