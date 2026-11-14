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

    /// 가장자리 판정 결과. 인접 모니터와 맞닿은 경계면(`isShared == true`)은 통과 드래그와
    /// 구분하기 위해 짧은 홀드 뒤에 미리보기·스냅을 발동한다.
    struct EdgeMatch: Equatable {
        var zone: EdgeZone
        var isShared: Bool
    }

    /// `CGDirectDisplayID`에 해당하는 NSScreen.
    static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == displayID }
    }

    /// CG 전역(top-left) 점을 포함하는 디스플레이를 찾는다.
    /// 오른쪽·아래쪽 끝(`x == maxX`, `y == maxY`)은 반개구간 `CGRect.contains`에서 빠지므로
    /// 닫힌 경계와 최근접 디스플레이 순서로 판정해 옆 모니터가 주 화면으로 잘못 폴백되지 않게 한다.
    static func displayContaining(cgPoint point: CGPoint,
                                  among displays: [(id: CGDirectDisplayID, bounds: CGRect)])
        -> (id: CGDirectDisplayID, bounds: CGRect)? {
        guard point.x.isFinite, point.y.isFinite, !displays.isEmpty else { return nil }
        if let hit = displays.first(where: { $0.bounds.contains(point) }) { return hit }
        if let edgeHit = displays.first(where: {
            point.x >= $0.bounds.minX && point.x <= $0.bounds.maxX &&
            point.y >= $0.bounds.minY && point.y <= $0.bounds.maxY
        }) {
            return edgeHit
        }
        return displays.min { a, b in
            squaredDistance(from: point, to: a.bounds) < squaredDistance(from: point, to: b.bounds)
        }
    }

    static func displayContaining(cgPoint point: CGPoint) -> (id: CGDirectDisplayID, bounds: CGRect)? {
        displayContaining(cgPoint: point, among: allDisplays())
    }

    private static func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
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
    static func isWindowMove(from initial: CGRect, to current: CGRect, minimumDistance: CGFloat,
                             startPoint: CGPoint? = nil) -> Bool {
        guard !isBorderResize(from: initial, to: current, startPoint: startPoint) else { return false }
        return hypot(current.minX - initial.minX, current.minY - initial.minY) >= minimumDistance
    }

    /// 위·왼쪽 테두리(또는 그 모서리)로 크기를 바꾸는 중인지: 크기가 바뀌었고 **반대쪽 가장자리는 제자리**.
    /// 오른쪽·아래에 타일된 창을 타이틀바 중앙에서 끌 때 macOS가 이전 폭/높이를 복원하며 오른쪽·아래 끝이
    /// 유지되는 경우를 테두리 리사이즈로 오인하지 않도록, 드래그 시작점이 있으면 실제 테두리 근처인지 함께 본다.
    static func isBorderResize(from initial: CGRect, to current: CGRect, startPoint: CGPoint? = nil) -> Bool {
        let nearLeft = startPoint.map { abs($0.x - initial.minX) <= 20 } ?? true
        let nearTop = startPoint.map { abs($0.y - initial.minY) <= 14 } ?? true
        let leftBorder = nearLeft && abs(current.width - initial.width) > 2 && abs(current.maxX - initial.maxX) <= 2
        let topBorder = nearTop && abs(current.height - initial.height) > 2 && abs(current.maxY - initial.maxY) <= 2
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

    /// CG 전역(top-left) 점이 디스플레이 가장자리 밴드(`threshold` 폭) 안에 있으면 해당 존과
    /// 인접 모니터 공유 여부를 반환. 코너 중첩 시 바깥 가장자리를 공유 경계보다 우선하고,
    /// 같은 조건에서는 위/아래(수평 가장자리)를 좌/우보다 먼저 매칭한다.
    static func edgeMatch(at point: CGPoint, bounds: CGRect, threshold: CGFloat,
                          neighbors: [CGRect] = []) -> EdgeMatch? {
        guard bounds.insetBy(dx: -1, dy: -1).contains(point) else { return nil }
        func shared(_ zone: EdgeZone) -> Bool {
            neighbors.contains { n in
                guard n != bounds else { return false }
                switch zone {
                case .top:    return abs(n.maxY - bounds.minY) <= 1 && point.x >= n.minX && point.x <= n.maxX
                case .bottom: return abs(n.minY - bounds.maxY) <= 1 && point.x >= n.minX && point.x <= n.maxX
                case .left:   return abs(n.maxX - bounds.minX) <= 1 && point.y >= n.minY && point.y <= n.maxY
                case .right:  return abs(n.minX - bounds.maxX) <= 1 && point.y >= n.minY && point.y <= n.maxY
                }
            }
        }
        var candidates: [EdgeZone] = []
        if point.y <= bounds.minY + threshold { candidates.append(.top) }
        if point.y >= bounds.maxY - threshold { candidates.append(.bottom) }
        if point.x <= bounds.minX + threshold { candidates.append(.left) }
        if point.x >= bounds.maxX - threshold { candidates.append(.right) }
        if let outer = candidates.first(where: { !shared($0) }) {
            return EdgeMatch(zone: outer, isShared: false)
        }
        if let inner = candidates.first {
            return EdgeMatch(zone: inner, isShared: true)
        }
        return nil
    }

    /// 즉시 발동되는 바깥 가장자리 존만 반환(인접 모니터와 맞닿은 경계는 제외).
    static func edgeZone(at point: CGPoint, bounds: CGRect, threshold: CGFloat,
                         neighbors: [CGRect] = []) -> EdgeZone? {
        guard let match = edgeMatch(at: point, bounds: bounds, threshold: threshold, neighbors: neighbors),
              !match.isShared else { return nil }
        return match.zone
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

    /// 앱의 최소·최대 크기나 고정 크기 때문에 `actualSize`가 `target.size`와 달라졌을 때,
    /// 선택 영역의 화면 내 위치 비율(좌/상=0, 중앙=0.5, 우/하=1)에 맞춰 깔끔하게 정렬하고
    /// 사용 영역(`usable`) 밖이나 옆 모니터로 삐져나가지 않게 클램프한 사각형을 반환한다.
    static func fittedRect(for actualSize: CGSize, target: CGRect, within usable: CGRect? = nil,
                           incrementShortfall: CGFloat = 40) -> CGRect {
        let validUsable = usable.flatMap { isValidWindowRect($0) ? $0 : nil }
        let x = fittedAxis(actual: actualSize.width, targetMin: target.minX, targetLength: target.width,
                           usableMin: validUsable?.minX, usableLength: validUsable?.width,
                           incrementShortfall: incrementShortfall)
        let y = fittedAxis(actual: actualSize.height, targetMin: target.minY, targetLength: target.height,
                           usableMin: validUsable?.minY, usableLength: validUsable?.height,
                           incrementShortfall: incrementShortfall)
        return CGRect(origin: CGPoint(x: x, y: y), size: actualSize)
    }

    private static func fittedAxis(actual: CGFloat, targetMin: CGFloat, targetLength: CGFloat,
                                   usableMin: CGFloat?, usableLength: CGFloat?,
                                   incrementShortfall: CGFloat) -> CGFloat {
        let diff = actual - targetLength
        if abs(diff) <= 2 || (diff < 0 && -diff < incrementShortfall) {
            if let uMin = usableMin, let uLen = usableLength {
                return min(max(targetMin, uMin), max(uMin, uMin + uLen - actual))
            }
            return targetMin
        }
        let ratio: CGFloat
        if let uMin = usableMin, let uLen = usableLength, uLen > targetLength + 1 {
            ratio = min(max((targetMin - uMin) / (uLen - targetLength), 0), 1)
        } else {
            ratio = 0.5
        }
        var pos = (targetMin + (targetLength - actual) * ratio).rounded()
        if let uMin = usableMin, let uLen = usableLength {
            pos = min(max(pos, uMin), max(uMin, uMin + uLen - actual))
        }
        return pos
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
