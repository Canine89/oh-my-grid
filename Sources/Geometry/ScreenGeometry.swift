import AppKit
import CoreGraphics

/// 좌표계 메모
/// - **CG 전역(top-left)**: 메인 디스플레이 좌상단이 원점, y 아래로 증가. `CGDisplayBounds`,
///   `CGEvent.location`, AX(`kAXPosition`/`kAXSize`)가 모두 이 공간을 쓴다 → 셀 계산을 여기서 한다.
/// - **AppKit 전역(bottom-left)**: 메인 디스플레이 좌하단이 원점, y 위로 증가. `NSScreen.frame`,
///   `NSWindow.setFrame`가 이 공간을 쓴다 → 오버레이 윈도우 배치에만 변환해 쓴다.
enum ScreenGeometry {
    /// 그리드 셀의 (열, 행) 인덱스. 0-based, 범위 클램프.
    struct Cell: Equatable {
        var col: Int
        var row: Int
    }

    /// 화면 가장자리 스냅 존. (코너 1/4 없음 — 위쪽은 최대화)
    enum EdgeZone: Equatable {
        case left, right, top, bottom
    }

    /// `CGDirectDisplayID`에 해당하는 NSScreen.
    static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == displayID }
    }

    /// CG 전역(top-left) 점을 포함하는 디스플레이를 찾는다.
    static func displayContaining(cgPoint point: CGPoint) -> (id: CGDirectDisplayID, bounds: CGRect)? {
        for screen in NSScreen.screens {
            let id = screen.displayID
            let bounds = CGDisplayBounds(id)
            if bounds.contains(point) { return (id, bounds) }
        }
        // 어느 화면에도 안 들어가면 메인으로 폴백.
        guard let main = NSScreen.main else { return nil }
        return (main.displayID, CGDisplayBounds(main.displayID))
    }

    /// 연결된 모든 디스플레이(CG 전역 bounds).
    static func allDisplays() -> [(id: CGDirectDisplayID, bounds: CGRect)] {
        NSScreen.screens.map { ($0.displayID, CGDisplayBounds($0.displayID)) }
    }

    /// 창이 속한 디스플레이: 중심을 포함하는 화면, 없으면 창과 가장 많이 겹치는 화면.
    /// 중심이 화면 밖(아래로 늘어진 창 등)일 때 `NSScreen.main`(활성 화면)으로 보내면
    /// 전혀 다른 모니터로 옮겨질 수 있다.
    static func display(forWindow frame: CGRect,
                        among displays: [(id: CGDirectDisplayID, bounds: CGRect)])
        -> (id: CGDirectDisplayID, bounds: CGRect)? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if let hit = displays.first(where: { $0.bounds.contains(center) }) { return hit }
        var best: (display: (id: CGDirectDisplayID, bounds: CGRect), area: CGFloat)?
        for display in displays {
            let overlap = display.bounds.intersection(frame)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (display, area) }
        }
        return best?.display
    }

    static func display(forWindow frame: CGRect) -> (id: CGDirectDisplayID, bounds: CGRect)? {
        display(forWindow: frame, among: allDisplays())
            ?? displayContaining(cgPoint: CGPoint(x: frame.midX, y: frame.midY))
    }

    /// 드래그 중인 창이 **이동**했는지. 위·왼쪽 테두리 리사이즈도 origin 을 움직이므로 제외한다
    /// (테두리 리사이즈가 가장자리 스냅으로 오인되지 않게).
    static func isWindowMove(from initial: CGRect, to current: CGRect, minimumDistance: CGFloat) -> Bool {
        guard !isBorderResize(from: initial, to: current) else { return false }
        return hypot(current.minX - initial.minX, current.minY - initial.minY) >= minimumDistance
    }

    /// 위·왼쪽 테두리(또는 그 모서리)로 크기를 바꾸는 중인지: 크기가 바뀌었고 **반대쪽 가장자리는 제자리**.
    /// 타일된 창을 끌면 macOS 가 원래 크기로 되돌리는데, 그때는 양쪽 가장자리가 함께 움직이므로 이동이다.
    static func isBorderResize(from initial: CGRect, to current: CGRect) -> Bool {
        let leftBorder = abs(current.width - initial.width) > 2 && abs(current.maxX - initial.maxX) <= 2
        let topBorder = abs(current.height - initial.height) > 2 && abs(current.maxY - initial.maxY) <= 2
        return leftBorder || topBorder
    }

    /// CG 전역(top-left) 점이 속한 셀 인덱스.
    static func cell(at point: CGPoint, bounds: CGRect, cols: Int, rows: Int) -> Cell {
        let cellW = bounds.width / CGFloat(cols)
        let cellH = bounds.height / CGFloat(rows)
        let col = Int((point.x - bounds.minX) / cellW)
        let row = Int((point.y - bounds.minY) / cellH)
        return Cell(col: clamp(col, 0, cols - 1), row: clamp(row, 0, rows - 1))
    }

    /// 두 셀(anchor~current)을 포함하는 셀 블록의 CG 전역(top-left) 사각형.
    static func unionRect(anchor: Cell, current: Cell, bounds: CGRect, cols: Int, rows: Int) -> CGRect {
        let cellW = bounds.width / CGFloat(cols)
        let cellH = bounds.height / CGFloat(rows)
        let minCol = min(anchor.col, current.col)
        let maxCol = max(anchor.col, current.col)
        let minRow = min(anchor.row, current.row)
        let maxRow = max(anchor.row, current.row)
        return CGRect(x: bounds.minX + CGFloat(minCol) * cellW,
                      y: bounds.minY + CGFloat(minRow) * cellH,
                      width: CGFloat(maxCol - minCol + 1) * cellW,
                      height: CGFloat(maxRow - minRow + 1) * cellH)
    }

    /// AppKit↔CG y 뒤집기 기준 높이. 두 좌표계 모두 **주 디스플레이**를 원점으로 공유하므로
    /// 기준은 항상 주 디스플레이 높이다(`screens[0]`은 origin (0,0)인 주 화면).
    /// 모든 화면의 maxY 최대값을 쓰면 보조 모니터가 주 화면 아래로 내려간 배치에서 그만큼 어긋난다.
    private static var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.maxY ?? 0
    }

    /// 메뉴바·Dock을 제외한 사용 영역을 CG 전역(top-left) 사각형으로 반환.
    /// `NSScreen.visibleFrame`(AppKit bottom-left)을 CG 전역으로 변환한다 → 스냅 창이 메뉴바 밑으로 안 들어감.
    static func cgVisibleBounds(for screen: NSScreen) -> CGRect {
        let vf = screen.visibleFrame
        // y 뒤집기: AppKit bottom-left → CG top-left.
        return CGRect(x: vf.minX,
                      y: primaryHeight - vf.maxY,
                      width: vf.width,
                      height: vf.height)
    }

    /// CG 전역(top-left) 점이 디스플레이 가장자리 밴드(`threshold` 폭) 안에 있으면 해당 존을 반환.
    /// 코너 중첩 시 위/아래(수평 가장자리)를 좌/우보다 먼저 매칭한다.
    /// 다른 디스플레이와 맞닿은 가장자리는 창을 옆 화면으로 옮기는 통로라 존으로 쓰지 않는다
    /// (`neighbors`는 다른 디스플레이들의 bounds).
    static func edgeZone(at point: CGPoint, bounds: CGRect, threshold: CGFloat,
                         neighbors: [CGRect] = []) -> EdgeZone? {
        func shared(_ zone: EdgeZone) -> Bool {
            neighbors.contains { n in
                guard n != bounds else { return false }
                switch zone {
                case .top:    return abs(n.maxY - bounds.minY) <= 1 && point.x >= n.minX && point.x < n.maxX
                case .bottom: return abs(n.minY - bounds.maxY) <= 1 && point.x >= n.minX && point.x < n.maxX
                case .left:   return abs(n.maxX - bounds.minX) <= 1 && point.y >= n.minY && point.y < n.maxY
                case .right:  return abs(n.minX - bounds.maxX) <= 1 && point.y >= n.minY && point.y < n.maxY
                }
            }
        }
        if point.y <= bounds.minY + threshold, !shared(.top) { return .top }
        if point.y >= bounds.maxY - threshold, !shared(.bottom) { return .bottom }
        if point.x <= bounds.minX + threshold, !shared(.left) { return .left }
        if point.x >= bounds.maxX - threshold, !shared(.right) { return .right }
        return nil
    }

    /// 존에 해당하는 목표 사각형(CG 전역 top-left). `usable`은 메뉴바/Dock 제외 사용 영역.
    static func rect(for zone: EdgeZone, usable: CGRect) -> CGRect {
        switch zone {
        case .left:
            return CGRect(x: usable.minX, y: usable.minY, width: usable.width / 2, height: usable.height)
        case .right:
            return CGRect(x: usable.midX, y: usable.minY, width: usable.width / 2, height: usable.height)
        case .bottom:
            return CGRect(x: usable.minX, y: usable.midY, width: usable.width, height: usable.height / 2)
        case .top:
            return usable   // 최대화
        }
    }

    /// 창 간격은 인접 창 사이의 전체 거리다. 화면 경계에는 바깥 여백만 적용한다.
    /// 작은 셀에서는 여백을 비례 축소해 항상 최소 1 point를 남긴다.
    static func applyGaps(_ rect: CGRect, within bounds: CGRect, outerMargin m: CGFloat, innerGap g: CGFloat) -> CGRect {
        guard isValidWindowRect(rect), isValidWindowRect(bounds) else { return .zero }
        let margin = bounded(m, maximum: 48)
        let gap = bounded(g, maximum: 32) / 2
        var left = abs(rect.minX - bounds.minX) < 1 ? margin : gap
        var right = abs(rect.maxX - bounds.maxX) < 1 ? margin : gap
        var top = abs(rect.minY - bounds.minY) < 1 ? margin : gap
        var bottom = abs(rect.maxY - bounds.maxY) < 1 ? margin : gap
        let xScale = min(1, max(0, rect.width - 1) / max(1, left + right))
        let yScale = min(1, max(0, rect.height - 1) / max(1, top + bottom))
        left *= xScale; right *= xScale
        top *= yScale; bottom *= yScale
        return CGRect(x: rect.minX + left, y: rect.minY + top,
                      width: max(1, rect.width - left - right),
                      height: max(1, rect.height - top - bottom))
    }

    static func bounded(_ value: CGFloat, maximum: CGFloat) -> CGFloat {
        value.isFinite ? min(max(0, value), maximum) : 0
    }

    static func isValidWindowRect(_ rect: CGRect) -> Bool {
        [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height].allSatisfy {
            $0.isFinite && abs($0) < 10_000_000
        } && rect.size.width >= 1 && rect.size.height >= 1
    }

    static func matches(_ actual: CGRect, target: CGRect, tolerance: CGFloat = 2) -> Bool {
        isValidWindowRect(actual) && isValidWindowRect(target) &&
        abs(actual.minX - target.minX) <= tolerance && abs(actual.minY - target.minY) <= tolerance &&
        abs(actual.width - target.width) <= tolerance && abs(actual.height - target.height) <= tolerance
    }

    /// 크기를 자기 단위(터미널의 글자 격자 등)로만 맞추는 창: 위치는 목표와 같고, 크기는 목표보다
    /// 크지 않으면서 부족분이 한 단위(`maxShortfall`) 미만이면 목표대로 배치된 것으로 본다.
    static func matchesWithinSizeIncrements(_ actual: CGRect, target: CGRect, tolerance: CGFloat = 2,
                                            maxShortfall: CGFloat = 40) -> Bool {
        guard isValidWindowRect(actual), isValidWindowRect(target),
              abs(actual.minX - target.minX) <= tolerance, abs(actual.minY - target.minY) <= tolerance else { return false }
        let dw = target.width - actual.width
        let dh = target.height - actual.height
        return dw >= -tolerance && dw < maxShortfall && dh >= -tolerance && dh < maxShortfall
    }

    /// CG 전역(top-left) 사각형 → AppKit 전역(bottom-left) 사각형. 오버레이 윈도우 배치용.
    static func appKitRect(fromCG rect: CGRect) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    private static func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int {
        max(lo, min(hi, v))
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
    }
}
