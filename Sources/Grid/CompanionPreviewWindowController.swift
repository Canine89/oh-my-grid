#if DEBUG
import AppKit

/// 디버그 빌드 전용: 그리드 모드(전역 입력 권한·이벤트 탭) 없이 중앙 캐릭터만 띄워 점검하는 창.
/// `OH_MY_GRID_COMPANION_PREVIEW=1` 로 실행한다. 창 안의 실제 커서를 따라가고,
/// `OH_MY_GRID_COMPANION_TOUR=1` 이면 합성 커서로 머리 둘레를 돌아 사람 손 없이도 확인할 수 있다.
@MainActor
final class CompanionPreviewWindowController: NSWindowController {
    static let shared = CompanionPreviewWindowController()

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Companion Preview"
        window.center()
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.contentView = CompanionPreviewView(frame: NSRect(x: 0, y: 0, width: 520, height: 400))
        super.init(window: window)
    }

    required init?(coder: NSCoder) { nil }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        (window?.contentView as? CompanionPreviewView)?.start(
            tour: ProcessInfo.processInfo.environment["OH_MY_GRID_COMPANION_TOUR"] == "1")
    }
}

@MainActor
private final class CompanionPreviewView: NSView {
    private let companion = CharacterCompanion()
    private var tourTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // 그리드 오버레이의 어두운 배경과 비슷하게
        layer?.backgroundColor = NSColor(calibratedWhite: 0.18, alpha: 1).cgColor
        layer?.addSublayer(companion.layer)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    func start(tour: Bool) {
        let center = CGPoint(x: bounds.midX.rounded(), y: bounds.midY.rounded())
        companion.start(center: center, contentsScale: window?.backingScaleFactor ?? 2)
        guard tour else { return }
        // 머리 둘레를 6초에 한 바퀴(반지름 180pt), 그다음 가로로 훑는다.
        let began = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = CACurrentMediaTime() - began
                let point: CGPoint
                if t < 6 {
                    let a = t / 6 * 2 * .pi
                    point = CGPoint(x: center.x + 180 * cos(a), y: center.y + 180 * sin(a))
                } else {
                    let k = (t - 6).truncatingRemainder(dividingBy: 4) / 4
                    point = CGPoint(x: center.x - 240 + 480 * (k < 0.5 ? k * 2 : 2 - k * 2), y: center.y + 15)
                }
                self.companion.track(cursor: point)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tourTimer = timer
    }

    override func mouseMoved(with event: NSEvent) {
        guard tourTimer == nil else { return }
        companion.track(cursor: convert(event.locationInWindow, from: nil))
    }
}
#endif
