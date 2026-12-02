import CoreGraphics
import Foundation

enum ScriptScroll {
    /// Finger movement in view points, converted into the 1080-wide script coordinate space.
    /// Dragging up (a negative translation) moves the script forward.
    static func dragged(start: CGFloat, translationY: CGFloat, viewWidth: CGFloat) -> CGFloat {
        let scale = max(viewWidth, 1) / ScriptMetrics.canvasWidth
        return start - translationY / scale
    }
}

struct ScriptScrub {
    private(set) var anchor: CGFloat?

    var didDrag: Bool { anchor != nil }

    mutating func changed(scroll: CGFloat, translationY: CGFloat, viewWidth: CGFloat) -> CGFloat {
        if anchor == nil {
            anchor = scroll
        }
        return ScriptScroll.dragged(start: anchor ?? scroll, translationY: translationY, viewWidth: viewWidth)
    }

    mutating func reset() {
        anchor = nil
    }
}

enum ScrollClock {
    /// A frame delay advances the script. A hitch, a zero, or a clock jump does not.
    static func shouldAdvance(dt: TimeInterval) -> Bool {
        dt > 0 && dt < 0.25
    }
}
