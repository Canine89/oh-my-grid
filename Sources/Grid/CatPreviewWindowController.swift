import AppKit
import QuartzCore

/// 디버그 빌드에서 벡터 리그의 모든 상태와 공통 앵커를 한눈에 점검하는 화면.
@MainActor
final class CatPreviewWindowController: NSWindowController, NSWindowDelegate {
    static let shared = CatPreviewWindowController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 510),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Cat Motion Preview"
        window.center()
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.contentView = CatMotionPreviewView(frame: NSRect(x: 0, y: 0, width: 720, height: 510))
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) {
        nil
    }

    func show() {
        showWindow(nil)
        (window?.contentView as? CatMotionPreviewView)?.start()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        if ProcessInfo.processInfo.environment["OH_MY_GRID_CAT_PLAYBACK_CHECK"] == "1" {
            (window?.contentView as? CatMotionPreviewView)?.checkPlayback()
        }
        #endif
    }

    func windowWillClose(_ notification: Notification) {
        (window?.contentView as? CatMotionPreviewView)?.stop()
    }
}

/// Uses the actual overlay player, so the preview exercises the same transitions.
@MainActor
private final class CatMotionPreviewView: NSView {
    private let cat = CatCompanion()
    private var pointerArea: NSTrackingArea?
    private var checkingPlayback = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.16, alpha: 1).cgColor
        layer?.addSublayer(cat.layer)
    }

    required init?(coder: NSCoder) { nil }

    func start() {
        cat.start(center: CGPoint(x: bounds.midX, y: bounds.midY),
                  contentsScale: window?.backingScaleFactor ?? 2)
    }

    func stop() { cat.stop() }

    #if DEBUG
    func checkPlayback() {
        checkingPlayback = true
        Task { @MainActor in
            defer { checkingPlayback = false }
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            @MainActor func pointer(_ x: CGFloat, _ y: CGFloat) {
                cat.track(cursor: CGPoint(x: center.x + x, y: center.y + y))
            }
            func pause(_ seconds: Double) async {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
            let destinations = ["neutral"] + CatCompanion.Direction.allCases.map(\.rawValue)
            for clip in CatTransitionLibrary.clips.values {
                for sample in [clip.samples[2], clip.samples[5]] {
                    for destination in destinations {
                        let endpoint = CatTransitionLibrary.clips[destination == "neutral" ? "right_to_neutral" : "neutral_to_" + destination]!.samples.last!
                        guard let continuation = CatTransitionLibrary.continuation(from: sample, to: destination),
                              continuation.first!.image === sample.image,
                              continuation.last!.pose.distance(to: endpoint.pose) < 0.0001 else {
                            print("CAT CHECK FAIL: interrupted-pose continuity"); return
                        }
                    }
                }
            }
            pointer(220, 0)
            guard let first = cat.layer.animation(forKey: "cat.clip") as? CAKeyframeAnimation,
                  first.values?.count == 10,
                  abs(first.duration - CatCompanion.frameDurations(count: 10).reduce(0, +)) < 0.001 else {
                print("CAT CHECK FAIL: initial transition"); return
            }
            await pause(0.10)
            pointer(180, 180)
            pointer(-220, 0)
            guard let immediate = CatTransitionLibrary.settledImage(for: "left"),
                  let assigned = cat.layer.contents, assigned as AnyObject === immediate else {
                print("CAT CHECK FAIL: retarget waited for old clip"); return
            }
            await pause(0.75)
            guard let expected = CatTransitionLibrary.settledImage(for: "left"),
                  let shown = cat.layer.contents, shown as AnyObject === expected else {
                print("CAT CHECK FAIL: latest queued direction"); return
            }
            let priorEyes = cat.layer.sublayers?.first?.position
            pointer(-220, 65) // Still in the left head sector.
            await pause(0.1)
            guard cat.layer.animation(forKey: "cat.clip") == nil,
                  let eyeLayer = cat.layer.sublayers?.first, !eyeLayer.isHidden,
                  eyeLayer.position != priorEyes else {
                print("CAT CHECK FAIL: eyes did not track within the same head sector"); return
            }
            // Leave the pointer still: return to center, close eyes, then wake.
            await pause(4.0)
            guard cat.layer.animation(forKey: "cat.clip") == nil,
                  let sleeping = cat.layer.contents, sleeping as AnyObject !== expected else {
                print("CAT CHECK FAIL: idle sleep; animation=\(cat.layer.animationKeys() ?? []), contents=\(cat.layer.contents != nil)"); return
            }
            pointer(-220, 0)
            await pause(0.45)
            guard let awake = CatTransitionLibrary.clips["neutral_to_left"]?.images.last,
                  let current = cat.layer.contents, current as AnyObject === awake else {
                print("CAT CHECK FAIL: wake in same direction"); return
            }
            print("CAT CHECK PASS: immediate retarget, independent eyes within one sector, idle sleep, wake; visible=\(window?.isVisible == true)")
            start()
        }
    }
    #endif

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero,
                                 options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                 owner: self, userInfo: nil)
        pointerArea = area
        addTrackingArea(area)
    }

    override func mouseMoved(with event: NSEvent) {
        guard !checkingPlayback else { return }
        cat.track(cursor: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }
}

@MainActor
private final class CatPreviewView: NSView {
    private let states = [
        ("정면", "cat-center"), ("위", "cat-up"), ("아래", "cat-down"),
        ("오른쪽", "cat-right"), ("오른쪽 위", "cat-up-right"), ("오른쪽 아래", "cat-down-right"),
        ("졸림 1", "cat-doze0"), ("졸림 2", "cat-doze1"), ("잠듦", "cat-doze2"), ("화남", "cat-angry"),
    ]
    private var cats: [CatVectorSprite] = []
    private var labels: [CATextLayer] = []
    private var guides: [CAShapeLayer] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 1).cgColor
        buildCards()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard let root = layer else { return }
        let columns = 5
        let cardSize = CGSize(width: 124, height: 178)
        let startX = (bounds.width - CGFloat(columns) * cardSize.width) / 2
        let startY = bounds.height - 118

        for index in states.indices {
            let column = index % columns
            let row = index / columns
            let center = CGPoint(x: startX + CGFloat(column) * cardSize.width + cardSize.width / 2,
                                 y: startY - CGFloat(row) * 210)
            let guide = guides[index]
            guide.frame = CGRect(x: center.x - 52, y: center.y - 52, width: 104, height: 104)
            cats[index].layer.position = center
            let label = labels[index]
            label.frame = CGRect(x: center.x - 56, y: center.y - 88, width: 112, height: 18)
        }
        root.setNeedsDisplay()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let title = "Korean Shorthair · Vector Tracking Rig"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        title.draw(at: CGPoint(x: 32, y: bounds.height - 46), withAttributes: attrs)
        let subtitle = "십자선의 교차점 = 모든 표정·방향이 공유하는 고정 추적 앵커"
        subtitle.draw(at: CGPoint(x: 32, y: bounds.height - 70), withAttributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }

    private func buildCards() {
        guard let root = layer else { return }
        for (title, asset) in states {
            let guide = CAShapeLayer()
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 52)); path.addLine(to: CGPoint(x: 104, y: 52))
            path.move(to: CGPoint(x: 52, y: 0)); path.addLine(to: CGPoint(x: 52, y: 104))
            path.addEllipse(in: CGRect(x: 49, y: 49, width: 6, height: 6))
            guide.path = path
            guide.strokeColor = NSColor.systemTeal.withAlphaComponent(0.36).cgColor
            guide.fillColor = NSColor.systemTeal.withAlphaComponent(0.50).cgColor
            guide.lineWidth = 1
            root.addSublayer(guide)
            guides.append(guide)

            let cat = CatVectorSprite()
            cat.apply(assetName: asset)
            root.addSublayer(cat.layer)
            cats.append(cat)

            let label = CATextLayer()
            label.string = title
            label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            label.fontSize = 12
            label.alignmentMode = .center
            label.foregroundColor = NSColor.white.withAlphaComponent(0.84).cgColor
            label.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            root.addSublayer(label)
            labels.append(label)
        }
    }
}
