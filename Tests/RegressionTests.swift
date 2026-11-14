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
        // 그리드 중앙 캐릭터 수명주기.
        let gridView = GridOverlayView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        gridView.cgOrigin = CGPoint(x: -1200, y: 200)
        gridView.displayBounds = CGRect(x: -1160, y: 240, width: 720, height: 520)
        gridView.startCompanion()
        expect(gridView.companion.layer.position == CGPoint(x: 400, y: 300), "다른 화면 원점에서도 캐릭터는 그리드 사용 영역 중앙")
        expect(!gridView.companion.layer.isHidden, "그리드 진입 시 캐릭터 표시")
        gridView.stopCompanion()
        expect(gridView.companion.layer.isHidden, "그리드 종료 시 캐릭터 숨김")
        gridView.startCompanion()
        gridView.previewOnly = true
        expect(gridView.companion.layer.isHidden, "가장자리 미리보기로 바뀌면 캐릭터 종료")
        gridView.startCompanion()
        expect(gridView.companion.layer.isHidden, "가장자리 미리보기에는 캐릭터를 시작하지 않음")
        gridView.stopCompanion()

        // 캐릭터 시선: 눈은 항상 커서 쪽, 가까우면 머리는 정면.
        let rightward = CharacterCompanion.targets(pointer: CGPoint(x: 3, y: CharacterCompanion.Layout().eyeLevel.y))
        expect(rightward.eye.x > 0 && abs(rightward.eye.y) < rightward.eye.x * 0.01, "눈높이 오른쪽 커서 → 눈은 오른쪽으로만")
        let upward = CharacterCompanion.targets(pointer: CGPoint(x: 0.5, y: -2))
        expect(upward.eye.y < 0 && upward.head.y < 0, "위쪽 커서 → 눈·머리 모두 위(y 아래 좌표에서 음수)")
        expect(CharacterCompanion.choosePose(for: .zero, current: "center") == "center", "커서가 얼굴 위면 정면")
        let poseNames = ["left", "right", "up", "down", "up-left", "up-right", "down-left", "down-right"]
        let poseAngles = poseNames.map { name -> (name: String, angle: CGFloat) in
            let d = CharacterCompanion.direction(for: name)
            return (name, atan2(d.y, d.x))
        }
        for name in poseNames {
            expect(CharacterCompanion.choosePose(for: CharacterCompanion.direction(for: name), current: "center",
                                                  sideAngles: poseAngles) == name, "\(name) 커서는 같은 방향 포즈")
        }
        let frontEye = CharacterCompanion.Eye(position: CGPoint(x: 0.4, y: 0.5),
                                               size: CGSize(width: 0.08, height: 0.12), rotation: 0)
        let frontPose = CharacterCompanion.Pose(name: "center", node: .zero, left: frontEye, right: frontEye)
        let limitedPose = CharacterCompanion.Pose(name: "up-right", node: .zero,
            travel: (l: 0.02, r: 0.006, u: 0.003, d: 0.02), left: frontEye, right: frontEye)
        let limited = CharacterCompanion.eyeOffset(CGPoint(x: 0.018, y: -0.012), pose: limitedPose, front: frontPose)
        expect(limited.x > 0 && limited.y < 0 && limited.x <= 0.006 && limited.y >= -0.003,
               "두 눈은 커서 방향의 안전 영역 안에 머문다")
        expect(abs(limited.x / limited.y + 1.5) < 1e-8, "가동 범위가 달라도 대각선 시선 방향 보존")
        let blockedPose = CharacterCompanion.Pose(name: "right", node: .zero,
            travel: (l: 0.02, r: 0, u: 0.02, d: 0.02), left: frontEye, right: frontEye)
        expect(CharacterCompanion.eyeOffset(CGPoint(x: 0.02, y: 0), pose: blockedPose, front: frontPose) == .zero,
               "한쪽 눈이 얼굴 끝에 닿으면 두 눈 모두 더 밀리지 않는다")

        // 캐릭터 고르기: 기본값과 저장, 번들 리소스 목록.
        let characterDefaults = UserDefaults(suiteName: "oh-my-grid-character-test")!
        characterDefaults.removePersistentDomain(forName: "oh-my-grid-character-test")
        let characterSettings = Settings(defaults: characterDefaults)
        expect(characterSettings.companionCharacter == CharacterCompanion.defaultCharacter, "기본 캐릭터")
        characterSettings.companionCharacter = "sweater"
        expect(characterSettings.companionCharacter == "sweater", "고른 캐릭터 저장")
        let manifestData = try! Data(contentsOf: URL(fileURLWithPath: "Resources/CharacterGaze/Characters.json"))
        let order = (try! JSONSerialization.jsonObject(with: manifestData) as! [String: Any])["order"] as! [String]
        expect(order.first == CharacterCompanion.defaultCharacter && order.count >= 2, "캐릭터 목록 순서(기본 캐릭터가 처음)")
        for id in order {
            let dir = "Resources/CharacterGaze/Character-\(id)"
            expect(FileManager.default.fileExists(atPath: dir + ".json"), "\(id) 포즈 데이터")
            for part in ["Eye-left", "Eye-right", "Head-center", "Face-center", "Head-up-left", "Face-down-right"] {
                expect(FileManager.default.fileExists(atPath: "\(dir)-\(part).png"), "\(id) \(part) 이미지")
            }
        }

        // 탭이 꺼진 사이 up 을 놓쳤으면 새 down 이 그 버튼의 남은 소비 상태를 지운다.
        var stale = ConsumedMouseButtons()
        stale.recordDown(.left)
        stale.noteNewDown(.leftMouseDown)
        expect(!stale.shouldConsume(.leftMouseDragged) && !stale.shouldConsume(.leftMouseUp),
               "new click after a lost up reaches the app as a full pair")
        stale.recordDown(.right)
        stale.noteNewDown(.leftMouseDown)
        expect(stale.shouldConsume(.rightMouseUp), "other button's consumed pair survives")

        // 위·왼쪽 테두리 리사이즈는 origin 이 움직여도 창 이동이 아니다.
        let dragged = CGRect(x: 300, y: 300, width: 800, height: 600)
        expect(ScreenGeometry.isWindowMove(from: dragged, to: dragged.offsetBy(dx: 40, dy: -262), minimumDistance: 8),
               "title-bar drag is a move")
        expect(!ScreenGeometry.isWindowMove(from: dragged, to: CGRect(x: 300, y: 38, width: 800, height: 862), minimumDistance: 8),
               "top-border resize is not a move")
        expect(!ScreenGeometry.isWindowMove(from: dragged, to: CGRect(x: 0, y: 300, width: 1100, height: 600), minimumDistance: 8),
               "left-border resize is not a move")
        expect(!ScreenGeometry.isWindowMove(from: dragged, to: dragged.offsetBy(dx: 3, dy: 3), minimumDistance: 8),
               "tiny shift is not a move")
        expect(!ScreenGeometry.isWindowMove(from: dragged, to: CGRect(x: 250, y: 250, width: 850, height: 650), minimumDistance: 8),
               "top-left corner resize is not a move")
        expect(ScreenGeometry.isWindowMove(from: CGRect(x: 0, y: 25, width: 1512, height: 957),
                                           to: CGRect(x: 400, y: 60, width: 800, height: 600), minimumDistance: 8),
               "dragging a tiled window that macOS restores to its old size is a move")

        // 두 디스플레이가 맞닿은 가장자리는 옆 화면으로 가는 통로 — 스냅 존이 아니다.
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let external = CGRect(x: 1512, y: -458, width: 2560, height: 1440)
        let displays = [laptop, external]
        expect(ScreenGeometry.edgeZone(at: CGPoint(x: 1508, y: 500), bounds: laptop, threshold: 12, neighbors: displays) == nil,
               "shared right edge is not a snap zone")
        expect(ScreenGeometry.edgeZone(at: CGPoint(x: 1516, y: 500), bounds: external, threshold: 12, neighbors: displays) == nil,
               "shared left edge is not a snap zone")
        expect(ScreenGeometry.edgeZone(at: CGPoint(x: 1516, y: -300), bounds: external, threshold: 12, neighbors: displays) == .left,
               "left edge above the laptop still snaps")
        expect(ScreenGeometry.edgeZone(at: CGPoint(x: 4, y: 500), bounds: laptop, threshold: 12, neighbors: displays) == .left,
               "outer edge still snaps")
        expect(ScreenGeometry.edgeZone(at: CGPoint(x: 700, y: 4), bounds: laptop, threshold: 12, neighbors: displays) == .top,
               "top edge without a display above maximizes")
        let stacked = [laptop, CGRect(x: 0, y: -1080, width: 1920, height: 1080)]
        expect(ScreenGeometry.edgeZone(at: CGPoint(x: 700, y: 4), bounds: laptop, threshold: 12, neighbors: stacked) == nil,
               "top edge under a stacked display is a passage")
        expect(ScreenGeometry.edgeZone(at: CGPoint(x: 700, y: 4), bounds: laptop, threshold: 12) == .top,
               "single display keeps every edge")

        // 중심이 화면 밖인 창은 가장 많이 겹치는 디스플레이에 붙인다(NSScreen.main 이 아니라).
        let pair: [(id: CGDirectDisplayID, bounds: CGRect)] = [(1, laptop), (2, external)]
        expect(ScreenGeometry.display(forWindow: CGRect(x: 1600, y: 700, width: 1200, height: 900), among: pair)?.id == 2,
               "window hanging below the external stays on the external")
        expect(ScreenGeometry.display(forWindow: CGRect(x: 100, y: 100, width: 400, height: 300), among: pair)?.id == 1,
               "center display wins")
        expect(ScreenGeometry.display(forWindow: CGRect(x: 9000, y: 9000, width: 10, height: 10), among: pair) == nil,
               "window on no display falls back to the caller")

        // 글자 격자 단위로 크기를 맞추는 앱(터미널)은 한 칸 이내로 작아도 성공이다.
        let cellTarget = CGRect(x: 0, y: 25, width: 756, height: 957)
        expect(ScreenGeometry.matchesWithinSizeIncrements(CGRect(x: 0, y: 25, width: 749, height: 945), target: cellTarget),
               "terminal size increments accepted")
        expect(!ScreenGeometry.matchesWithinSizeIncrements(CGRect(x: 0, y: 25, width: 500, height: 945), target: cellTarget),
               "large shortfall is still constrained")
        expect(!ScreenGeometry.matchesWithinSizeIncrements(CGRect(x: 0, y: 25, width: 900, height: 957), target: cellTarget),
               "larger than target (minimum size) is still constrained")
        expect(!ScreenGeometry.matchesWithinSizeIncrements(CGRect(x: 60, y: 25, width: 749, height: 945), target: cellTarget),
               "wrong position is still constrained")

        // ⌥·⇧ 만 쓴 조합은 다른 앱의 문자 입력이라 전역 단축키로 쓸 수 없다.
        expect(!Hotkey(keyCode: 37, mods: [.option]).isValid, "⌥L (@ on German) rejected")
        expect(!Hotkey(keyCode: 14, mods: [.option, .shift]).isValid, "⌥⇧E rejected")
        expect(Hotkey(keyCode: 37, mods: [.control, .option]).isValid, "⌃⌥L accepted")
        expect(Hotkey(keyCode: 37, mods: [.command, .option]).isValid, "⌘⌥L accepted")
        expect(SnapAction.allCases.allSatisfy { $0.defaultHotkey.isValid } && Hotkey.default.isValid, "defaults stay valid")
        expect(!Hotkey.default.displayString.isEmpty, "shortcut label")
        defaults.set(try! JSONEncoder().encode(["leftHalf": Hotkey(keyCode: 37, mods: [.option])]), forKey: "snapHotkeys")
        let reloaded = Settings(defaults: defaults)
        expect(reloaded.snapHotkey(for: .leftHalf) == SnapAction.leftHalf.defaultHotkey, "stored option-only shortcut falls back")
        reloaded.snapHotkeys = [.leftHalf: Hotkey(keyCode: 37, mods: [.control, .command])]
        expect(reloaded.snapHotkey(for: .leftHalf) == Hotkey(keyCode: 37, mods: [.control, .command]), "cache refreshed on write")
        defaults.set(37, forKey: "gridHotkeyKeyCode")
        defaults.set(HotkeyModifiers.option.rawValue, forKey: "gridHotkeyMods")
        expect(reloaded.gridHotkey == .default, "stored option-only grid shortcut falls back")

        // 저장 전(무효) 프리셋 편집은 다른 설정 변경·앱 재활성화로 다시 읽어도 사라지지 않는다.
        let draft = [CustomPreset(name: "Draft", width: 20000, height: 600)]
        store.customPresets = draft
        store.reload(includeSystemStatus: false)
        expect(store.customPresets == draft, "invalid draft survives reload")
        store.hotkeyError = "old"
        store.languageDidChange()
        expect(store.hotkeyError.isEmpty && store.customPresets == draft, "language change clears stale errors only")
        store.customPresets = [CustomPreset(name: "Saved", width: 900, height: 600)]
        store.reload(includeSystemStatus: false)
        expect(store.customPresets.map(\.name) == ["Saved"], "valid list reloads from storage")

        // 가이드를 연 뒤 설정 창에서 바꾼 값을 "시작하기"가 되돌리지 않는다.
        settings.columns = 6
        settings.rows = 4
        settings.edgeSnapEnabled = true
        let onboarding = OnboardingModel(settings: settings)
        settings.columns = 8
        settings.rows = 5
        settings.edgeSnapEnabled = false
        expect(onboarding.applyFinishChoices(), "onboarding finishes")
        expect(settings.columns == 8 && settings.rows == 5 && !settings.edgeSnapEnabled,
               "untouched onboarding choices keep newer settings")
        let custom = OnboardingModel(settings: settings)
        expect(custom.showsCurrentGridOption && custom.gridPreset == nil, "custom grid offers Current")
        custom.gridPreset = .twoByTwo
        expect(custom.showsCurrentGridOption, "Current stays selectable after trying a preset")
        custom.edgeSnap = true
        expect(custom.applyFinishChoices(), "onboarding finishes with changes")
        expect(settings.columns == 2 && settings.rows == 2 && settings.edgeSnapEnabled, "explicit onboarding choices apply")

        // 개인정보 처리방침은 앱 안에서 보여 준다(소스 저장소는 비공개라 외부 링크는 404).
        let privacyText = try! String(contentsOfFile: "PRIVACY.md", encoding: .utf8)
        let privacy = PrivacyPolicyView.blocks(fromMarkdown: privacyText)
        expect(privacy.first.map { if case .title = $0 { true } else { false } } == true, "privacy title parsed")
        expect(privacy.contains(.rule) && privacy.contains { if case .bullet = $0 { true } else { false } },
               "privacy sections and bullets parsed")
        expect(!privacyText.contains("github.com/Canine89/oh-my-grid/"), "no links into the private repository")
        expect(!Brand.releaseNotesURL.absoluteString.contains("Canine89/oh-my-grid/"), "release notes use the public repository")

        // 듀얼 모니터 오른쪽/아래쪽 끝 경계(x == maxX, y == maxY) 및 맞닿은 경계면 판정.
        let leftStudio = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let rightStudio = CGRect(x: 2560, y: 0, width: 2560, height: 1440)
        let dualStudios: [(id: CGDirectDisplayID, bounds: CGRect)] = [(5, leftStudio), (2, rightStudio)]
        let dualBounds = dualStudios.map(\.bounds)
        expect(ScreenGeometry.displayContaining(cgPoint: CGPoint(x: 5120, y: 700), among: dualStudios)?.id == 2,
               "exact maxX boundary stays on rightmost display instead of falling back to main")
        expect(ScreenGeometry.displayContaining(cgPoint: CGPoint(x: 3800, y: 1440), among: dualStudios)?.id == 2,
               "exact maxY boundary stays on secondary display")
        expect(ScreenGeometry.displayContaining(cgPoint: CGPoint(x: 5122, y: 700), among: dualStudios)?.id == 2,
               "slight cursor overshoot resolves to nearest display")
        expect(ScreenGeometry.edgeMatch(at: CGPoint(x: 5120, y: 700), bounds: rightStudio, threshold: 12, neighbors: dualBounds)
               == .init(zone: .right, isShared: false),
               "outer right edge at exact maxX snaps immediately")
        expect(ScreenGeometry.edgeMatch(at: CGPoint(x: 2554, y: 700), bounds: leftStudio, threshold: 12, neighbors: dualBounds)
               == .init(zone: .right, isShared: true),
               "shared right edge on left monitor supports dwell snap")
        expect(ScreenGeometry.edgeMatch(at: CGPoint(x: 2566, y: 700), bounds: rightStudio, threshold: 12, neighbors: dualBounds)
               == .init(zone: .left, isShared: true),
               "shared left edge on right monitor supports dwell snap")
        expect(ScreenGeometry.edgeMatch(at: CGPoint(x: 2554, y: 4), bounds: leftStudio, threshold: 12, neighbors: dualBounds)
               == .init(zone: .top, isShared: false),
               "corner prefers immediate outer edge over shared edge")
        expect(ScreenGeometry.edgeMatch(at: CGPoint(x: 1508, y: 4), bounds: laptop, threshold: 12, neighbors: stacked)
               == .init(zone: .right, isShared: false),
               "corner under stacked display prefers outer vertical edge")

        // 오른쪽 절반에 타일돼 있던 창을 타이틀바 중앙에서 끌어 크기가 복원될 때 왼쪽 테두리 리사이즈로 오판하지 않는다.
        let rightTiled = CGRect(x: 1280, y: 30, width: 1280, height: 1410)
        let untiledAtRight = CGRect(x: 1660, y: 48, width: 900, height: 1000)
        expect(ScreenGeometry.isWindowMove(from: rightTiled, to: untiledAtRight, minimumDistance: 6,
                                           startPoint: CGPoint(x: 1900, y: 48)),
               "dragging a right-tiled window from its title bar is a move even if maxX stays at screen edge")
        expect(!ScreenGeometry.isWindowMove(from: rightTiled, to: CGRect(x: 1000, y: 30, width: 1560, height: 1410),
                                            minimumDistance: 6, startPoint: CGPoint(x: 1282, y: 500)),
               "dragging near left border is still rejected as border resize")

        // 앱 최소·최대 크기 제한 시 선택 영역 안 정렬 및 모니터 넘침 방지.
        let studioUsable = CGRect(x: 65, y: 30, width: 2495, height: 1410)
        let narrowRightCell = CGRect(x: 2144, y: 30, width: 416, height: 1410)
        let minWidthFitted = ScreenGeometry.fittedRect(for: CGSize(width: 520, height: 1410),
                                                       target: narrowRightCell, within: studioUsable)
        expect(minWidthFitted == CGRect(x: 2040, y: 30, width: 520, height: 1410),
               "min-width clamped window at right edge aligns flush to maxX without spilling onto next monitor")
        let narrowLeftCell = CGRect(x: 65, y: 30, width: 416, height: 1410)
        expect(ScreenGeometry.fittedRect(for: CGSize(width: 520, height: 1410),
                                         target: narrowLeftCell, within: studioUsable).minX == 65,
               "min-width clamped window at left edge stays flush to usable minX")
        let fixedPopup = CGSize(width: 480, height: 600)
        expect(ScreenGeometry.fittedRect(for: fixedPopup,
                                         target: CGRect(x: 1312, y: 30, width: 1248, height: 1410),
                                         within: studioUsable).maxX == 2560,
               "fixed-size window snapped to right half aligns flush right")
        expect(ScreenGeometry.fittedRect(for: fixedPopup, target: studioUsable, within: studioUsable)
               == CGRect(x: 1073, y: 435, width: 480, height: 600),
               "fixed-size window snapped to maximize centers cleanly")
        expect(ScreenGeometry.fittedRect(for: CGSize(width: 749, height: 945),
                                         target: cellTarget,
                                         within: CGRect(x: 0, y: 25, width: 1512, height: 957)).origin == cellTarget.origin,
               "terminal size-increment shortfall keeps top-left origin")

        // 드래그 중 실시간 WindowServer 프레임 대조 및 자기 자신 프로세스 제외.
        let movingCandidate = AXWindowController.WindowCandidate(windowID: 77, pid: 100, frame: bounds)
        let movedFrame = bounds.offsetBy(dx: 240, dy: 80)
        expect(AXWindowController.matchesCandidate(WindowSnapshot(element: element, frame: movedFrame.offsetBy(dx: 8, dy: -4), pid: 100),
                                                   candidate: movingCandidate, liveFrame: movedFrame, motionTolerance: 28),
               "moving window matches live WindowServer bounds during active drag")
        expect(!AXWindowController.matchesCandidate(WindowSnapshot(element: element, frame: CGRect(x: movedFrame.minX, y: movedFrame.minY, width: 600, height: 400), pid: 100),
                                                    candidate: movingCandidate, liveFrame: movedFrame, motionTolerance: 28),
               "different-sized window of same app is rejected even during drag")
        expect(AXWindowController.candidateWindow(in: [windowInfo(pid: getpid(), layer: 0), windowInfo(pid: 2, layer: 0)],
                                                  at: CGPoint(x: 100, y: 100))?.pid == 2,
               "own process windows are excluded from drag candidates")

        print("PASS: \(checks) regression checks (Release optimization)")
    }
}
