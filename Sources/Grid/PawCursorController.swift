import AppKit
import ImageIO

/// A click-through cursor overlay: the dragged app retains focus and mouse input.
/// NSCursor.set() alone would let that app replace our cursor during its drag.
@MainActor
final class PawCursorController {
    static let shared = PawCursorController()

    private let window: NSWindow?
    private var timer: Timer?
    private var didHideCursor = false
    private var lastPosition: CGPoint?
    private var lastMotionPosition: CGPoint?
    private var displayedFrame = 0
    private let frames: [CGImage]
    private var animation: PawCursorAnimation
    private var generation = 0
    /// 손쉬운 사용 → 포인터 크기 배율. 세션마다 읽어 발바닥도 같은 크기로 그린다.
    private var pointerScale: CGFloat = 1
    private static let baseSize: CGFloat = 32

    /// Initialized at app startup, keeping image decoding out of input callbacks.
    private init() {
        let clip = Self.loadFrames()
        frames = clip.images
        animation = PawCursorAnimation(durations: clip.durations)
        guard let image = frames.first else {
            window = nil
            return
        }
        let size = NSSize(width: 32, height: 32)
        let panel = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: .borderless, backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.actions = ["contents": NSNull()]
        view.layer?.magnificationFilter = .nearest
        // 1x 화면에서는 64px 프레임이 32pt 로 줄어든다. nearest 로 줄이면 1px 외곽선이 사라진다.
        view.layer?.minificationFilter = .linear
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        window = panel
    }

    func start() {
        guard timer == nil, let window else { return }
        // 세션 중 맨 앞 앱은 드래그 중인 다른 앱이다. 백그라운드 앱의 커서 숨김은 무시되므로
        // (성공을 돌려주면서도) 먼저 WindowServer 에 백그라운드 커서 제어를 요청한다.
        BackgroundCursorControl.setEnabled(true)
        // Hide exactly once per session; an unsuccessful hide keeps the normal cursor.
        guard CGDisplayHideCursor(CGMainDisplayID()) == .success else {
            BackgroundCursorControl.setEnabled(false)
            return
        }
        didHideCursor = true
        generation &+= 1
        let activeGeneration = generation
        animation.reset()
        pointerScale = Self.accessibilityPointerScale()
        let side = Self.baseSize * pointerScale
        window.setContentSize(NSSize(width: side, height: side))
        lastPosition = nil
        lastMotionPosition = NSEvent.mouseLocation
        updatePosition()
        window.orderFrontRegardless()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.didHideCursor, self.generation == activeGeneration else { return }
                self.updatePosition()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        // 좌클릭마다 불리는 경로(beginDrag → cancel)라 세션이 없으면 창 서버 호출을 하지 않는다.
        guard timer != nil || didHideCursor else { return }
        generation &+= 1
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
        lastPosition = nil
        lastMotionPosition = nil
        animation.reset()
        showFrame(0)
        if didHideCursor {
            CGDisplayShowCursor(CGMainDisplayID())
            didHideCursor = false
        }
        BackgroundCursorControl.setEnabled(false)
    }

    /// 시스템 설정 → 손쉬운 사용 → 디스플레이 → 포인터 크기(1~4배).
    private static func accessibilityPointerScale() -> CGFloat {
        let value = CFPreferencesCopyAppValue("mouseDriverCursorSize" as CFString,
                                              "com.apple.universalaccess" as CFString) as? Double ?? 1
        return value.isFinite ? CGFloat(min(4, max(1, value))) : 1
    }

    func updatePosition() {
        updatePosition(to: NSEvent.mouseLocation, at: ProcessInfo.processInfo.systemUptime)
    }

    /// Shared by live pointer polling and deterministic playback validation.
    func updatePosition(to point: CGPoint, at time: TimeInterval) {
        guard didHideCursor else { return }
        let previous = lastMotionPosition ?? point
        let moved = hypot(point.x - previous.x, point.y - previous.y) >= 1.5
        if moved { lastMotionPosition = point }
        showFrame(animation.frame(at: time, moved: moved,
                                  reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
        guard point != lastPosition else { return }
        lastPosition = point
        // Hotspot: between the two upper toes, at the visible top of the paw.
        // NSEvent and NSWindow both use global AppKit bottom-left coordinates.
        window?.setFrameOrigin(CGPoint(x: point.x - 16 * pointerScale, y: point.y - 30 * pointerScale))
    }

    private func showFrame(_ index: Int) {
        guard index != displayedFrame, frames.indices.contains(index) else { return }
        displayedFrame = index
        window?.contentView?.layer?.contents = frames[index]
    }

    private struct Manifest: Decodable {
        struct Entry: Decodable {
            struct Rect: Decodable { let x, y, w, h: Int }
            let frame: Rect
            let duration: Double
        }
        let frames: [Entry]
    }

    private static func decodedImage(named name: String) -> CGImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0,
            [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private static func loadFrames() -> (images: [CGImage], durations: [TimeInterval]) {
        if let atlas = decodedImage(named: "PawCursorMotion"),
           let url = Bundle.main.url(forResource: "PawCursorMotion", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
           !manifest.frames.isEmpty {
            var images: [CGImage] = []
            for entry in manifest.frames {
                let rect = entry.frame
                guard rect.w == 64, rect.h == 64, rect.x >= 0, rect.y >= 0,
                      rect.x + rect.w <= atlas.width, rect.y + rect.h <= atlas.height,
                      entry.duration.isFinite, entry.duration > 0,
                      let image = atlas.cropping(to: CGRect(x: rect.x, y: rect.y,
                                                           width: rect.w, height: rect.h)) else { break }
                images.append(image)
            }
            if images.count == manifest.frames.count {
                return (images, manifest.frames.map { $0.duration / 1000 })
            }
        }
        return (decodedImage(named: "PawCursor").map { [$0] } ?? [], [1])
    }
}

/// 백그라운드 앱도 커서를 숨길 수 있게 하는 WindowServer 연결 속성("SetsCursorInBackground").
/// 공개 API 가 없어 이미 로드된 심볼을 dlsym 으로만 찾는다 — 없으면 아무것도 하지 않고,
/// 그 경우 기존처럼 시스템 커서가 함께 보일 수 있다(동작은 유지).
private enum BackgroundCursorControl {
    private typealias ConnectionFunction = @convention(c) () -> Int32
    private typealias SetPropertyFunction = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    private static let functions: (connection: ConnectionFunction, setProperty: SetPropertyFunction)? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let connection = dlsym(handle, "_CGSDefaultConnection"),
              let setProperty = dlsym(handle, "CGSSetConnectionProperty") else { return nil }
        return (unsafeBitCast(connection, to: ConnectionFunction.self),
                unsafeBitCast(setProperty, to: SetPropertyFunction.self))
    }()

    static func setEnabled(_ enabled: Bool) {
        guard let functions else { return }
        let connection = functions.connection()
        let status = functions.setProperty(connection, connection, "SetsCursorInBackground" as CFString,
                                           enabled ? kCFBooleanTrue : kCFBooleanFalse)
        if status != 0 { glog("SetsCursorInBackground=\(enabled) 실패: \(status)") }
    }
}
