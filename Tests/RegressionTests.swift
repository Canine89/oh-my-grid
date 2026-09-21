import AppKit
import ApplicationServices

@main
struct RegressionTests {
    @MainActor static func main() async {
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            guard condition() else { fatalError("Regression: \(message)") }
        }
        let settingsApp = URL(fileURLWithPath: "/System/Applications/System Settings.app")
        expect(AccessibilityPermission.resolvedPaneURL(handler: nil, application: settingsApp) == nil,
               "unknown URL handler falls back to the application")
        expect(AccessibilityPermission.resolvedPaneURL(handler: URL(fileURLWithPath: "/Applications/Other.app"), application: settingsApp) == nil,
               "a different URL handler cannot receive the settings request")
        expect(AccessibilityPermission.resolvedPaneURL(handler: settingsApp, application: settingsApp) == AccessibilityPermission.settingsPaneURL,
               "registered Settings handler receives the accessibility pane")
        // Input callbacks must never block on tccd; the cached value has to mirror the last live check.
        let liveGranted = AccessibilityPermission.isGranted
        expect(AccessibilityPermission.lastKnownGranted == liveGranted, "cached permission mirrors the live check")
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for origin in [CGPoint.zero, CGPoint(x: -1920, y: -1080)] {
            let screen = CGRect(origin: origin, size: bounds.size)
            for columns in 1...24 {
                for rows in 1...24 {
                    for cell in [ScreenGeometry.Cell(col: 0, row: 0), .init(col: columns - 1, row: rows - 1)] {
                        let rect = ScreenGeometry.unionRect(anchor: cell, current: cell, bounds: screen, cols: columns, rows: rows)
                        let target = ScreenGeometry.applyGaps(rect, within: screen, outerMargin: 48, innerGap: 32)
                        expect(ScreenGeometry.isValidWindowRect(target), "finite positive frame at \(columns)x\(rows)")
                        expect(target.minX >= rect.minX && target.maxX <= rect.maxX + 0.001 &&
                               target.minY >= rect.minY && target.maxY <= rect.maxY + 0.001, "gaps stay inside cell")
                        expect(!rs(target).contains("invalid"), "safe frame logging")
                    }
                }
            }
        }
        let left = ScreenGeometry.applyGaps(CGRect(x: 0, y: 0, width: 720, height: 900), within: bounds, outerMargin: 12, innerGap: 10)
        let right = ScreenGeometry.applyGaps(CGRect(x: 720, y: 0, width: 720, height: 900), within: bounds, outerMargin: 12, innerGap: 10)
        expect(right.minX - left.maxX == 10, "requested window gap equals actual gap")
        expect(left.minX == 12 && right.maxX == bounds.maxX - 12, "outer margin applied once")
        for invalid in [CGRect.null, .infinite, .zero, CGRect(x: 0, y: 0, width: -1, height: 100)] {
            expect(!ScreenGeometry.isValidWindowRect(invalid), "invalid frame rejected")
            expect(rs(invalid).contains("invalid"), "invalid logging never traps")
        }
        expect(ScreenGeometry.matches(bounds, target: bounds.offsetBy(dx: 1, dy: 1)), "rounding tolerance")
        expect(!ScreenGeometry.matches(bounds, target: CGRect(x: 0, y: 0, width: 800, height: 600)), "clamped size is not success")
        expect(!ScreenGeometry.matches(.null, target: .null), "invalid frames never match")
        expect(ScreenGeometry.rect(for: .top, usable: bounds) == bounds, "top edge maximizes")

        func windowInfo(pid: Int32, layer: Int, alpha: Double = 1) -> [String: Any] {
            [kCGWindowOwnerPID as String: NSNumber(value: pid),
             kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: bounds.dictionaryRepresentation]
        }
        expect(AXWindowController.candidateOwnerPID(in: [windowInfo(pid: 1, layer: 1000), windowInfo(pid: 2, layer: 0)],
                                                   at: CGPoint(x: 100, y: 100)) == 2,
               "utility overlays do not shadow normal windows")
        expect(AXWindowController.candidateOwnerPID(in: [windowInfo(pid: 1, layer: 0, alpha: 0), windowInfo(pid: 2, layer: 0)],
                                                   at: CGPoint(x: 100, y: 100)) == 2,
               "transparent windows are ignored")
        expect(AXWindowController.candidateOwnerPID(in: [windowInfo(pid: 2, layer: 0)],
                                                   at: CGPoint(x: -100, y: -100)) == nil,
               "unrelated windows are not selected")

        var attempts = 0
        var timeouts: [Float] = []
        let recovered: Result<Int, WindowFailure> = AXReadPolicy.read(request: WindowRequest(), deadline: 10, now: { 0 }) { timeout in
            attempts += 1; timeouts.append(timeout)
            return attempts == 1 ? (.cannotComplete, nil) : (.success, 42)
        }
        expect((try? recovered.get()) == 42 && attempts == 2, "transient communication failure recovers")
        expect(timeouts == [0.5, 1.0], "retry uses a longer response timeout")
        attempts = 0
        let failed: Result<Int, WindowFailure> = AXReadPolicy.read(request: WindowRequest(), deadline: 10, now: { 0 }) { _ in
            attempts += 1; return (.cannotComplete, nil)
        }
        expect(attempts == 2 && failed == .failure(.unresponsive), "persistent communication failure is bounded")
        attempts = 0
        let denied: Result<Int, WindowFailure> = AXReadPolicy.read(request: WindowRequest(), deadline: 10, now: { 0 }) { _ in
            attempts += 1; return (.apiDisabled, nil)
        }
        expect(attempts == 1 && denied == .failure(.permission), "permission errors are not retried")
        let cancelledRead = WindowRequest(); cancelledRead.cancel()
        attempts = 0
        let cancelledReadResult: Result<Int, WindowFailure> = AXReadPolicy.read(request: cancelledRead, deadline: 10, now: { 0 }) { _ in
            attempts += 1; return (.success, 42)
        }
        expect(attempts == 0 && cancelledReadResult == .failure(.cancelled), "cancelled reads never call AX")
        var clock: TimeInterval = 0
        attempts = 0
        let expired: Result<Int, WindowFailure> = AXReadPolicy.read(request: WindowRequest(), deadline: 0.2, now: { clock }) { timeout in
            expect(timeout <= 0.2, "remaining deadline caps timeout")
            clock = 0.3; attempts += 1; return (.cannotComplete, nil)
        }
        expect(attempts == 1 && expired == .failure(.unresponsive), "expired lookup skips retry")
        attempts = 0
        let missing: Result<Int, WindowFailure> = AXReadPolicy.read(request: WindowRequest(), deadline: 10, now: { 0 }) { _ in
            attempts += 1; return (.noValue, nil)
        }
        expect(attempts == 1 && missing == .failure(.noWindow), "missing attributes are not retried")
        let interruptedRead = WindowRequest()
        let interrupted: Result<Int, WindowFailure> = AXReadPolicy.read(request: interruptedRead, deadline: 10, now: { 0 }) { _ in
            interruptedRead.cancel(); return (.success, 42)
        }
        expect(interrupted == .failure(.cancelled), "late read success cannot revive a cancelled lookup")
        let element = AXUIElementCreateApplication(getpid())
        let candidate = AXWindowController.WindowCandidate(pid: 100, frame: bounds)
        expect(!AXWindowController.matchesCandidate(WindowSnapshot(element: element, frame: bounds, pid: 200), candidate: candidate),
               "fallback never selects another application's window")
        expect(!AXWindowController.matchesCandidate(WindowSnapshot(element: element, frame: bounds.offsetBy(dx: 50, dy: 0), pid: 100), candidate: candidate),
               "fallback never selects an overlapping but different window")
        expect(AXWindowController.matchesCandidate(WindowSnapshot(element: element, frame: bounds, pid: 100), candidate: candidate),
               "fallback identifies the expected window by owner and bounds")

        var buttons = ConsumedMouseButtons()
        buttons.recordDown(.left)
        expect(buttons.shouldConsume(.leftMouseDragged), "resize drag consumed after mode ends")
        expect(buttons.shouldConsume(.leftMouseUp), "resize up consumed after mode ends")
        expect(!buttons.shouldConsume(.leftMouseUp), "next ordinary up passes")
        buttons.recordDown(.right)
        expect(!buttons.shouldConsume(.leftMouseUp), "unrelated button passes")
        expect(buttons.shouldConsume(.rightMouseUp), "right up consumed across app switch")
        expect(!buttons.shouldConsume(.rightMouseUp), "right pair cleared")

        let suite = "com.goldenrabbit.ohmygrid.regression.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        settings.outerMargin = .infinity
        settings.innerGap = -20
        expect(settings.outerMargin == 0 && settings.innerGap == 0, "non-finite/negative stored gaps sanitized")
        settings.outerMargin = 500
        settings.innerGap = 500
        expect(settings.outerMargin == 48 && settings.innerGap == 32, "stored gaps bounded")
        let valid = CustomPreset(name: "Good", width: 640, height: 480)
        let bad = CustomPreset(name: "Bad", width: -1, height: Int.max)
        settings.customPresets = [valid, bad]
        expect(settings.customPresets == [valid], "invalid sizes not persisted")
        defaults.set(try! JSONEncoder().encode([bad, valid]), forKey: "customResizePresets")
        expect(settings.customPresets == [valid], "old invalid presets are filtered")
        expect(!CustomPreset(name: "Zero", width: 0, height: 900).isValid, "zero size rejected")
        expect(CustomPreset(name: "Max", width: 16384, height: 16384).isValid, "documented max accepted")
        let store = SettingsStore(settings: settings)
        let originalGrid = store.hotkey
        store.setGridHotkey(SnapAction.allCases[0].defaultHotkey)
        expect(store.hotkey == originalGrid && !store.hotkeyError.isEmpty, "grid-to-snap conflict rejected")
        store.setSnapHotkey(originalGrid, for: SnapAction.allCases[0])
        expect(!store.snapHotkeyError.isEmpty, "snap-to-grid conflict rejected")
        store.customPresets = [bad]
        expect(settings.customPresets == [valid], "invalid edit preserves last saved settings")
        store.customPresets = [CustomPreset(name: "Fixed", width: 800, height: 600)]
        expect(settings.customPresets == store.customPresets, "valid corrected draft is saved")

        // Invalid geometry must be rejected before any permission/AX operation.
        let result = await withCheckedContinuation { continuation in
            AXWindowController.shared.setFrame(.null, for: AXUIElementCreateApplication(getpid())) {
                continuation.resume(returning: $0)
            }
        }
        if case .failure(.invalidGeometry) = result { checks += 1 }
        else { fatalError("Invalid frame reached AX") }
        let cancelled = WindowRequest()
        cancelled.cancel()
        let cancelledResult = await withCheckedContinuation { continuation in
            AXWindowController.shared.setFrame(bounds, for: AXUIElementCreateApplication(getpid()), request: cancelled) {
                continuation.resume(returning: $0)
            }
        }
        if case .failure(.cancelled) = cancelledResult { checks += 1 }
        else { fatalError("Cancelled work reached AX") }
        // 고양이 방향 매핑. 회귀 테스트 바이너리에는 에셋 번들이 없으므로
        // 에셋 로드와 분리된 순수 함수만 검증한다.
        let far = CatCompanion.headRadius * 6
        func look(_ dx: CGFloat, _ dy: CGFloat) -> CatCompanion.Direction? {
            CatCompanion.direction(dx: dx, dy: dy, distance: (dx * dx + dy * dy).squareRoot())
        }
        // 커서 방향과 고양이가 보는 방향이 일치해야 한다. 어긋나면 반대를 쳐다본다.
        expect(look(far, 0) == .right, "오른쪽 → right")
        expect(look(-far, 0) == .left, "왼쪽 → left")
        expect(look(0, far) == .up, "위 → up")
        expect(look(0, -far) == .down, "아래 → down")
        expect(look(far, far) == .upRight, "오른위 → upRight")
        expect(look(-far, far) == .upLeft, "왼위 → upLeft")
        expect(look(far, -far) == .downRight, "오른아래 → downRight")
        expect(look(-far, -far) == .downLeft, "왼아래 → downLeft")
        expect(look(1, 1) == nil, "데드존 안이면 중립")
        expect(CatCompanion.direction(dx: 0, dy: 0, distance: 0) == nil, "같은 지점이면 중립")

        // 섹터 ↔ 방향이 8개로 꽉 차고 서로 겹치지 않는다.
        let sectors = CatCompanion.Direction.allCases.compactMap(CatCompanion.sector(of:))
        expect(Set(sectors) == Set(0..<CatCompanion.sectorCount), "8섹터가 빠짐없이 대응")
        for i in 0..<CatCompanion.sectorCount {
            expect(CatCompanion.sector(of: .forSector(i)) == i, "섹터 \(i) 왕복이 일치")
        }

        // 섹터 경계 근처에서 결과가 떨리지 않아야 한다.
        for sector in 0..<CatCompanion.sectorCount {
            let mid = Double(sector) * 360.0 / Double(CatCompanion.sectorCount)
            let expected = CatCompanion.Direction.forSector(sector)
            for delta in [-21.0, -10.0, 0.0, 10.0, 21.0] {
                let r = (mid + delta) * .pi / 180
                expect(look(cos(r) * far, sin(r) * far) == expected,
                       "섹터 \(sector) 안 \(delta)° 에서 방향이 바뀜")
            }
        }

        // 히스테리시스: 섹터 경계에 커서를 두고 떨어도 포즈가 튀면 안 된다.
        // (없을 때 ±0.6° 떨림 20스텝에 7번 전환됐다.)
        func lookFrom(_ deg: Double, _ current: CatCompanion.Direction?) -> CatCompanion.Direction? {
            let r = deg * .pi / 180
            return CatCompanion.direction(dx: cos(r) * far, dy: sin(r) * far,
                                          distance: far, current: current)
        }
        var flips = 0
        var held: CatCompanion.Direction? = .right
        for i in 0..<40 {
            let next = lookFrom(22.5 + 0.6 * sin(Double(i)), held)
            if next != held { flips += 1 }
            held = next
        }
        expect(flips <= 1, "경계 떨림에 포즈가 \(flips)번 튐 — 히스테리시스가 죽었다")
        expect(lookFrom(22.5 + CatCompanion.sectorHysteresis + 6, .right) == .upRight,
               "히스테리시스를 넘으면 전환")
        expect(lookFrom(90, .right) == .up, "멀리 떨어진 방향은 즉시 전환")
        expect(CatCompanion.sectorHysteresis < 360.0 / Double(CatCompanion.sectorCount) / 2,
               "히스테리시스가 반쪽 섹터보다 좁아야 함")

        // Every ordered pair, including neutral, has its own direct transition.
        let poses: [CatCompanion.Direction?] = [nil] + CatCompanion.Direction.allCases.map { Optional($0) }
        var routes: Set<String> = []
        for from in poses {
            for to in poses where from != to {
                routes.insert(CatCompanion.transitionName(from: from, to: to))
            }
        }
        expect(routes.count == 72, "9개 자세 사이 72개 직접 전환")
        expect(CatCompanion.transitionName(from: .right, to: .upRight) == "right_to_up-right",
               "이웃 전환은 현재 방향에서 직접 시작")
        expect(CatCompanion.transitionName(from: .left, to: .right) == "left_to_right",
               "반대편 전환도 출발 자세를 보존")
        expect(CatCompanion.transitionName(from: .right, to: nil) == "right_to_neutral",
               "잠들기 전 중립으로 돌아오는 전환")
        expect(CatCompanion.transitionName(from: nil, to: .right) == "neutral_to_right",
               "중립에서 시선 시작")

        let timings = CatCompanion.frameDurations(count: 10)
        expect(timings.count == 9 && timings.allSatisfy { $0 > 0 }, "모든 프레임 간격이 유효")
        expect(timings[0] <= 1.0 / 60, "시선의 첫 변화는 한 화면 갱신 이내")
        expect(timings.last! > timings[0], "머리의 안정 구간은 첫 시선보다 여유롭게")
        expect(timings.reduce(0, +) < 0.18, "시선 전환이 이전 버전보다 느려지지 않음")
        expect(CatCompanion.frameDurations(count: 1).isEmpty, "정지 자세는 전환 간격 없음")
        let straightGaze = CatCompanion.gaze(dx: 220, dy: 0)
        let tiltedGaze = CatCompanion.gaze(dx: 220, dy: 65)
        expect(straightGaze != tiltedGaze && tiltedGaze.y < 0, "같은 머리 방향에서도 눈은 위쪽 커서를 따라감")
        let pose = CatTransitionLibrary.Pose(head: CGPoint(x: 4, y: 0), gaze: CGPoint(x: 4, y: 0))
        expect(pose.eyeOffset(toward: straightGaze) != pose.eyeOffset(toward: tiltedGaze), "독립 눈 레이어 위치가 실제로 달라짐")
        let eyeOffset = pose.eyeOffset(toward: tiltedGaze)
        expect(eyeOffset.x.truncatingRemainder(dividingBy: 2) == 0 && eyeOffset.y.truncatingRemainder(dividingBy: 2) == 0,
               "눈의 움직임도 2px 도트 격자를 유지")

        // 짜증은 얼굴 한가운데를 밟았을 때만.
        let gridView = GridOverlayView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        gridView.cgOrigin = CGPoint(x: -1200, y: 200)
        gridView.displayBounds = CGRect(x: -1160, y: 240, width: 720, height: 520)
        gridView.startCat()
        expect(gridView.cat.layer.position == CGPoint(x: 400, y: 300), "다른 화면 원점에서도 고양이는 그리드 사용 영역 중앙")
        expect(!gridView.cat.layer.isHidden, "그리드 진입 시 고양이 표시")
        gridView.stopCat()
        expect(gridView.cat.layer.isHidden, "그리드 종료 시 고양이 숨김")
        gridView.startCat()
        gridView.previewOnly = true
        expect(gridView.cat.layer.isHidden, "가장자리 미리보기로 바뀌면 고양이 종료")
        gridView.startCat()
        expect(gridView.cat.layer.isHidden, "가장자리 미리보기에는 고양이를 시작하지 않음")

        expect(CatCompanion.annoyRadius < CatCompanion.annoyReleaseRadius, "짜증 진입이 해제보다 좁아야 함")
        expect(CatCompanion.annoyReleaseRadius <= CatCompanion.headRadius, "해제 반경이 머리를 넘지 않음")
        expect(CatCompanion.centerDeadZone < CatCompanion.annoyRadius, "데드존이 짜증 반경보다 좁아야 함")

        print("PASS: \(checks) regression checks (Release optimization)")
    }
}
