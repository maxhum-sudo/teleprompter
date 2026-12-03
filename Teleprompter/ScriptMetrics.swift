import CoreText
import UIKit

/// Scroll pace in points per second on the 1080-wide canvas, measured at a 120-point font.
enum ScriptPace {
    static let minimum = 160.0
    static let maximum = 760.0
    static let initial = 260.0
    static let referenceFont = 120.0

    /// Larger type moves more points per second so a pace stays the same number of lines.
    static func pointsPerSecond(pace: Double, fontSize: Double) -> CGFloat {
        CGFloat(pace * max(fontSize, 1) / referenceFont)
    }
}

enum ScriptMetrics {
    static let canvasWidth: CGFloat = 1080
    static let readingLineRatio: CGFloat = 0.22
    static let sideInsetRatio: CGFloat = 0.07

    static func canStart(_ script: String) -> Bool {
        !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static let sample = """
    Look into the lens and read this at a steady pace.

    The words sit near the top of the screen, close to the camera, so your eyes stay near the lens.

    Drag the script to jump ahead. Change the size and the speed until it is easy to read.

    When you record, the video is just you. These words stay on the screen so you can read them.
    """

    static func outputSize(for viewSize: CGSize) -> CGSize {
        guard viewSize.width > 1, viewSize.height > 1 else {
            return CGSize(width: canvasWidth, height: 1920)
        }
        var height = (canvasWidth * viewSize.height / viewSize.width).rounded()
        if Int(height) % 2 != 0 { height += 1 }
        return CGSize(width: canvasWidth, height: height)
    }
}

/// Immutable layout of the script in the 1080-wide video coordinate space.
final class ScriptPainter {
    let fontSize: CGFloat
    let textHeight: CGFloat
    private let frame: CTFrame

    init(text: String, fontSize: CGFloat) {
        let fontSize = max(24, fontSize)
        self.fontSize = fontSize
        let inset = ScriptMetrics.canvasWidth * ScriptMetrics.sideInsetRatio
        let columnWidth = ScriptMetrics.canvasWidth - inset * 2

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = fontSize * 0.28
        paragraph.lineBreakMode = .byWordWrapping

        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: UIColor.white,
            .paragraphStyle: paragraph
        ]
        let drawingText = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? " " : text
        let attributed = NSAttributedString(string: drawingText, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let range = CFRange(location: 0, length: attributed.length)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            range,
            nil,
            CGSize(width: columnWidth, height: .greatestFiniteMagnitude),
            nil
        )
        textHeight = max(ceil(suggested.height) + 8, fontSize)
        let path = CGPath(
            rect: CGRect(x: inset, y: 0, width: columnWidth, height: textHeight),
            transform: nil
        )
        frame = CTFramesetterCreateFrame(framesetter, range, path, nil)
    }

    /// Draws into a context whose origin is the bottom-left of the video frame, in video pixels.
    func draw(in context: CGContext, canvasHeight: CGFloat, scroll: CGFloat) {
        let readingLineFromTop = canvasHeight * ScriptMetrics.readingLineRatio
        let dy = canvasHeight - readingLineFromTop + scroll - textHeight
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: ScriptMetrics.canvasWidth, height: canvasHeight))
        context.textMatrix = .identity
        context.translateBy(x: 0, y: dy)
        context.setShadow(
            offset: .zero,
            blur: fontSize * 0.14,
            color: UIColor.black.withAlphaComponent(0.95).cgColor
        )
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}
