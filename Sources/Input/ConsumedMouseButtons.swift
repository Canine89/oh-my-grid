import CoreGraphics

/// A consumed down must own its matching drag/up, regardless of later mode changes.
struct ConsumedMouseButtons {
    private var left = false
    private var right = false

    mutating func recordDown(_ button: CGMouseButton) {
        if button == .left { left = true }
        if button == .right { right = true }
    }

    /// A new down proves the previous up of that button was lost (tap disabled or reinstalled
    /// in between). Without this, the stale flag would swallow the new click's drag and up
    /// while its down reached the app, leaving that app with a stuck button.
    mutating func noteNewDown(_ type: CGEventType) {
        if type == .leftMouseDown { left = false }
        if type == .rightMouseDown { right = false }
    }

    mutating func shouldConsume(_ type: CGEventType) -> Bool {
        switch type {
        case .leftMouseUp:
            defer { left = false }
            return left
        case .rightMouseUp:
            defer { right = false }
            return right
        case .leftMouseDragged: return left
        case .rightMouseDragged: return right
        default: return false
        }
    }
}
