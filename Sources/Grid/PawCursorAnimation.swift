import Foundation

/// Motion starts one grip/release. Further mouse events never restart that cycle.
/// Sustained movement repeats it; after movement stops the current release finishes.
struct PawCursorAnimation {
    let durations: [TimeInterval]
    private(set) var startedAt: TimeInterval?
    private var lastMotionAt: TimeInterval = -.infinity

    init(durations: [TimeInterval]) {
        self.durations = durations
    }

    mutating func reset() {
        startedAt = nil
        lastMotionAt = -.infinity
    }

    mutating func frame(at time: TimeInterval, moved: Bool, reduceMotion: Bool) -> Int {
        guard !reduceMotion, durations.count > 1 else {
            reset()
            return 0
        }
        if moved {
            lastMotionAt = time
            if startedAt == nil { startedAt = time }
        }
        guard let start = startedAt else { return 0 }
        let elapsed = max(0, time - start)
        var boundary: TimeInterval = 0
        for (index, duration) in durations.enumerated() {
            boundary += duration
            if elapsed < boundary { return index }
        }
        // No backlog after a stalled timer, and no perpetual animation at rest.
        startedAt = time - lastMotionAt < 0.12 ? time : nil
        return 0
    }
}
