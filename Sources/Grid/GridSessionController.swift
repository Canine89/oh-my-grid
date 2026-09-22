import AppKit
import ApplicationServices

/// 그리드 스냅 세션의 수명주기를 관리한다:
/// 무장(arm) → 셀 추적(update) → 커밋(commit, 창 스냅) → 정리.
/// 입력 게이팅/소비는 `MouseEventTap`이 담당하고, 여기서는 상태와 시각/창 조작만 다룬다.
@MainActor
final class GridSessionController {
    static let shared = GridSessionController()
    private init() {
        // 세션 도중 모니터 연결·해제·해상도 변경 → 계산해 둔 영역이 옛 배치 기준이 된다. 잘못된
        // 사각형으로 스냅하지 않도록 진행 중인 그리드·가장자리 미리보기·확정 대기를 모두 취소한다.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let session = GridSessionController.shared
                guard session.isArmed || session.hasPending || session.overlay != nil
                        || session.dragStartPoint != nil else { return }
                glog("화면 구성 변경 → 진행 중인 스냅 세션 취소")
                session.cancel()
            }
        }
    }

    private(set) var isArmed = false
    /// 우클릭-업으로 선택이 잠긴 뒤(좌버튼 해제 대기 중)면 true.
    var hasPending: Bool { pendingWindow != nil }

    private var placementRequest = WindowRequest()
    /// 커밋된 창 배치(적용+검증)의 취소 토큰. `beginDrag`의 매 클릭 `cancel()`에는 살아남고,
    /// 새 그리드 무장·같은 창 재드래그·새 커밋 때만 교체/취소된다.
    private var activePlacement: WindowRequest?
    /// `activePlacement`가 옮기는 창. 다른 창을 드래그할 때는 그 배치를 끊지 않는다.
    private var activePlacementWindow: AXUIElement?
    private var sessionGeneration = 0
    private var commitWhenReady = false
    private var checkingDrag = false
    private var latestDragPoint: CGPoint?
    private var targetWindow: AXUIElement?
    private var displayBounds: CGRect = .zero
    private var anchor = ScreenGeometry.Cell(col: 0, row: 0)
    private var current = ScreenGeometry.Cell(col: 0, row: 0)
    private var overlay: GridOverlayWindow?

    // 좌버튼을 뗄 때 한 번에 스냅할 목표. 그 전까지는 창을 건드리지 않아(드래그를 그대로 둬서)
    // 번쩍임 없이 마지막에 딱 한 번만 이동한다.
    private var pendingWindow: AXUIElement?
    private var pendingFrame: CGRect?

    private var watchdog: Timer?
    private let watchdogTimeout: TimeInterval = 15

    // MARK: 가장자리 절반 스냅 (일반 드래그) 상태
    /// 드래그 중인 후보 창. 비용이 큰 AX 조회를 클릭마다 하지 않으려고 **첫 드래그 시점에 비동기**로 캡처.
    private var dragCandidate: AXUIElement?
    /// 후보 창의 초기 프레임(CG 전역). 가장자리 진입 시 이동/리사이즈 판별에 사용.
    private var dragInitialFrame: CGRect?
    /// 마우스 다운 지점(후보 창 조회 위치). 드래그가 시작될 때까지 AX는 건드리지 않는다.
    private var dragStartPoint: CGPoint?
    /// 이번 드래그에서 후보 창을 아직 캡처하지 않았으면 true(첫 드래그 이벤트에서 1회 캡처).
    private var needsCandidate = false
    /// 비동기 캡처 무효화 토큰(클릭이 빠르게 반복되거나 취소될 때 stale 결과 방지).
    private var dragToken = 0
    /// 후보 창이 실제로 이동해 "창 드래그"로 확정되었는지(텍스트 선택/리사이즈 오작동 방지).
    private var dragConfirmed = false
    /// 이번 드래그가 창 테두리 리사이즈로 판명됨 → 이 드래그에서는 가장자리 스냅을 하지 않는다.
    private var dragRejected = false
    /// 미리보기가 떠 있는 존. nil이면 가장자리 밖.
    private var currentZone: ScreenGeometry.EdgeZone?
    /// 현재 존의 사용 영역(메뉴바/Dock 제외, CG 전역)과 디스플레이.
    private var edgeUsable: CGRect = .zero
    private var edgeScreen: NSScreen?
    private var edgeDisplayBounds: CGRect = .zero
    /// 가장자리 밴드 폭(px)과 창 드래그 확정 최소 이동거리(px).
    private let edgeThreshold: CGFloat = 12
    private let dragConfirmDistance: CGFloat = 8

    /// 좌드래그 도중 우클릭 시점에 호출. 성공 시 true(이벤트 탭이 우클릭을 소비).
    /// 창은 **이동시키지 않고** 그리드만 띄운다(드래그는 OS가 계속 처리 → 창은 커서를 따라감).
    @discardableResult
    func arm(at point: CGPoint) -> Bool {
        guard !isArmed else { return false }
        guard Settings.shared.enabled else { glog("arm 실패: 그리드 비활성"); return false }
        // 탭 콜백 경로 — tccd IPC 없이 캐시된 권한 값만 본다(콜백이 막히면 시스템 입력이 멈춘다).
        guard AccessibilityPermission.lastKnownGranted else {
            glog("arm 실패: 접근성 권한 없음")
            PermissionNotice.showDenied()
            return false
        }
        guard let display = ScreenGeometry.displayContaining(cgPoint: point),
              let screen = ScreenGeometry.screen(for: display.id) else {
            glog("arm 실패: 디스플레이 못 찾음 @\(Int(point.x)),\(Int(point.y))")
            return false
        }
        glog("arm 성공 display=\(display.id) bounds=\(rs(display.bounds))")

        // 가장자리 미리보기가 떠 있었다면 정리(그리드와 상호 배타).
        overlay?.orderOut(nil)
        hideEdgePreview()
        clearEdgeDrag()

        placementRequest.cancel()
        placementRequest = WindowRequest()
        activePlacement?.cancel()
        activePlacement = nil
        activePlacementWindow = nil
        sessionGeneration &+= 1
        let generation = sessionGeneration
        commitWhenReady = false
        targetWindow = nil
        // 셀 계산은 메뉴바/Dock을 제외한 사용 영역 기준 → 스냅 창이 Dock·상단바와 안 겹침.
        displayBounds = ScreenGeometry.cgVisibleBounds(for: screen)
        pendingWindow = nil
        pendingFrame = nil

        let cols = Settings.shared.columns
        let rows = Settings.shared.rows
        anchor = ScreenGeometry.cell(at: point, bounds: displayBounds, cols: cols, rows: rows)
        current = anchor

        let win = GridOverlayWindow(screen: screen)
        // 오버레이 뷰는 화면 전체(screen.frame)를 덮으므로 매핑 원점은 디스플레이 전체 원점,
        // 그리드는 displayBounds(사용 영역) 안에만 그려진다.
        win.gridView.cgOrigin = display.bounds.origin
        win.gridView.displayBounds = displayBounds
        win.gridView.columns = cols
        win.gridView.rows = rows
        win.gridView.rebuildGrid()
        win.gridView.selection = currentSelectionRect()
        win.gridView.label = gridSelectionLabel()
        win.gridView.startCat()          // 사용 영역 중앙에 앉아 커서를 바라본다(그리드 모드 전용).
        win.gridView.trackCat(cgPoint: point)
        overlay = win // Shown only after hit-testing, so our own overlay cannot become the target.

        isArmed = true
        startWatchdog()
        AXWindowController.shared.queryWindow(at: point, request: placementRequest) { [weak self] result in
            guard let self, self.sessionGeneration == generation, self.isArmed else { return }
            switch result {
            case .success(let snapshot):
                self.targetWindow = snapshot.element
                if self.commitWhenReady { self.commitPending() }
                else {
                    self.overlay?.fadeIn()
                    PawCursorController.shared.start()
                }
            case .failure(let error):
                self.cancel()
                PermissionNotice.show(text: error.message)
            }
        }
        return true
    }

    /// 무장 중 마우스 이동 시 호출 — 선택 셀 블록 갱신. (창은 건드리지 않음)
    func update(to point: CGPoint) {
        guard isArmed else { return }
        PawCursorController.shared.updatePosition()
        current = ScreenGeometry.cell(at: point,
                                      bounds: displayBounds,
                                      cols: Settings.shared.columns,
                                      rows: Settings.shared.rows)
        overlay?.gridView.selection = currentSelectionRect()
        overlay?.gridView.label = gridSelectionLabel()
        overlay?.gridView.trackCat(cgPoint: point)
        startWatchdog()   // 입력이 있으면 워치독 리셋
    }

    /// 우클릭-업 시 호출 — 그리드를 닫고 목표를 확정만 한다. 실제 창 이동은 좌버튼 해제 때.
    func lockSelection() {
        guard isArmed else { return }
        if let window = targetWindow {
            pendingWindow = window
            pendingFrame = applyGaps(currentSelectionRect())
            glog("lockSelection 목표=\(rs(pendingFrame!))")
        }
        teardownOverlay()
        isArmed = false
    }

    /// 좌버튼 해제 시 호출 — 확정된 목표로 창을 **한 번** 스냅한다.
    /// 이 시점엔 창이 이미 커서 위치(드래그 끝)에 있어 OS의 마우스업 재배치가 사실상 무효라,
    /// 우리의 스냅만 보인다 → 번쩍임 없음. (지연 1회는 OS 처리 직후를 확실히 덮기 위함)
    func commitPending() {
        if isArmed && targetWindow == nil {
            commitWhenReady = true
            return
        }
        if isArmed { lockSelection() }
        guard let window = pendingWindow, let frame = pendingFrame else { return }
        pendingWindow = nil
        pendingFrame = nil
        targetWindow = nil
        commitWhenReady = false
        // 커밋된 배치는 전용 토큰으로 진행 — 다음 클릭(beginDrag→cancel)이 세대를 올려도 중단되지 않는다.
        // 이전에는 스냅 직후 아무 곳이나 클릭하면 크기 적용·검증이 끊겨 "스냅이 안 된" 것처럼 보였다.
        activePlacement?.cancel()
        let request = WindowRequest()
        activePlacement = request
        activePlacementWindow = window
        // Let the OS finish its drag before applying the final frame once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, !request.isCancelled else { return }
            AXWindowController.shared.setFrame(frame, for: window, request: request) { [weak self] result in
                if let self, self.activePlacement === request {
                    self.activePlacement = nil
                    self.activePlacementWindow = nil
                }
                switch result {
                case .success(let actual):
                    NotificationCenter.default.post(name: .gridSnapCommitted, object: nil,
                                                    userInfo: ["pid": actual.pid])
                    glog("grid snap applied: \(rs(actual.frame))")
                case .failure(.cancelled): break
                case .failure(let error): PermissionNotice.show(text: error.message)
                }
            }
        }
    }

    /// 취소 — 창 변경 없이 오버레이만 정리.
    func cancel() {
        placementRequest.cancel()
        placementRequest = WindowRequest()
        sessionGeneration &+= 1
        commitWhenReady = false
        teardownOverlay()
        clearEdgeDrag()
        targetWindow = nil
        pendingWindow = nil
        pendingFrame = nil
        isArmed = false
    }

    // MARK: - 가장자리 절반 스냅

    /// leftMouseDown 시 호출 — 다운 지점만 기록한다(AX 조회 없음 → 클릭 전달 지연 없음).
    /// 실제 후보 창 조회는 첫 드래그 이벤트에서 비동기로 1회만 한다(순수 클릭은 AX를 전혀 안 함).
    func beginDrag(at point: CGPoint) {
        cancel()
        sessionGeneration &+= 1
        clearEdgeDrag()
        // 매 좌클릭마다 불리는 콜백 경로 — IPC 없는 캐시 값만 사용.
        guard Settings.shared.edgeSnapEnabled, AccessibilityPermission.lastKnownGranted else { return }
        dragStartPoint = point
        needsCandidate = true
    }

    /// 첫 드래그 이벤트에서 후보 창/초기 origin을 **비동기로** 캡처한다.
    /// 이벤트 탭 콜백을 막지 않도록 main 큐로 넘긴다 → 다른 앱 입력이 지연되지 않는다.
    private func captureCandidateAsync() {
        guard let start = dragStartPoint else { return }
        dragToken &+= 1
        let token = dragToken
        AXWindowController.shared.queryWindow(at: start) { [weak self] result in
            guard let self, self.dragToken == token else { return }
            guard case .success(let snapshot) = result else { return }
            self.dragCandidate = snapshot.element
            self.dragInitialFrame = snapshot.frame
            if let point = self.latestDragPoint { self.updateEdgeDrag(to: point) }
        }
    }

    /// leftMouseDragged(그리드 비무장 시) 호출 — 가장자리 존을 판정하고 미리보기를 갱신한다.
    func updateEdgeDrag(to point: CGPoint) {
        guard !isArmed, Settings.shared.edgeSnapEnabled else { return }
        latestDragPoint = point
        // 첫 드래그에서만 후보 창을 비동기 캡처(순수 클릭이었다면 여기 도달 안 함 → AX 없음).
        if needsCandidate {
            needsCandidate = false
            captureCandidateAsync()
        }
        guard dragCandidate != nil, !dragRejected else { return }   // 캡처 전이면 다음 이벤트에서 처리
        guard let display = ScreenGeometry.displayContaining(cgPoint: point),
              let screen = ScreenGeometry.screen(for: display.id) else { return }

        let zone = ScreenGeometry.edgeZone(at: point, bounds: display.bounds, threshold: edgeThreshold,
                                           neighbors: ScreenGeometry.allDisplays().map(\.bounds))
        guard let zone else {
            if currentZone != nil { hideEdgePreview() }
            return
        }

        // 실제 창 드래그인지 확정(초기 origin 대비 이동). 아직이면 미리보기 보류.
        if !dragConfirmed {
            guard !checkingDrag, let initial = dragInitialFrame, let candidate = dragCandidate else { return }
            checkingDrag = true
            let token = dragToken
            AXWindowController.shared.inspect(candidate) { [weak self] result in
                guard let self else { return }
                // 토큰이 바뀌었어도(새 드래그 시작) 반드시 리셋 — 남으면 이후 모든 엣지 스냅이 막힌다.
                self.checkingDrag = false
                guard self.dragToken == token else { return }
                guard case .success(let snapshot) = result else { return }
                // 스냅 배치가 아직 진행 중인 창은 크기가 바뀌는 중이라 리사이즈 판정을 하지 않는다.
                let beingPlaced = self.activePlacementWindow.map { CFEqual($0, candidate) } ?? false
                if !beingPlaced, ScreenGeometry.isBorderResize(from: initial, to: snapshot.frame) {
                    // 위·왼쪽 테두리 리사이즈도 origin 이 움직인다 — 창 이동이 아니다.
                    self.dragRejected = true
                    return
                }
                if ScreenGeometry.isWindowMove(from: initial, to: snapshot.frame,
                                               minimumDistance: self.dragConfirmDistance)
                    || (beingPlaced && hypot(snapshot.frame.minX - initial.minX,
                                             snapshot.frame.minY - initial.minY) >= self.dragConfirmDistance) {
                    self.dragConfirmed = true
                    // 사용자가 **같은 창**을 다시 잡았다 → 진행 중이던 배치 검증이 드래그와 싸우지 않게 중단.
                    if beingPlaced {
                        self.activePlacement?.cancel()
                        self.activePlacement = nil
                        self.activePlacementWindow = nil
                    }
                    if let point = self.latestDragPoint { self.updateEdgeDrag(to: point) }
                }
            }
            return
        }

        edgeScreen = screen
        edgeDisplayBounds = display.bounds
        edgeUsable = ScreenGeometry.cgVisibleBounds(for: screen)
        let target = applyGaps(ScreenGeometry.rect(for: zone, usable: edgeUsable), within: edgeUsable)
        showEdgePreview(rect: target, zone: zone, screen: screen, displayBounds: display.bounds)
        currentZone = zone
    }

    /// leftMouseUp 시 호출 — 확정된 존이 있으면 pending 목표로 설정한다(실제 스냅은 `commitPending`).
    func endEdgeDrag() {
        if dragConfirmed, let zone = currentZone, let window = dragCandidate {
            pendingWindow = window
            pendingFrame = applyGaps(ScreenGeometry.rect(for: zone, usable: edgeUsable), within: edgeUsable)
            glog("엣지 스냅 목표 zone=\(zone) frame=\(rs(pendingFrame!))")
            hideEdgePreview()
        }
        clearEdgeDrag()
    }

    private func showEdgePreview(rect: CGRect, zone: ScreenGeometry.EdgeZone, screen: NSScreen, displayBounds: CGRect) {
        // 디스플레이가 바뀌었으면(원점 불일치) 기존 오버레이를 버리고 새로 만든다.
        if let win = overlay, win.gridView.cgOrigin != displayBounds.origin { teardownOverlay() }
        if overlay == nil {
            let win = GridOverlayWindow(screen: screen)
            win.gridView.previewOnly = true
            win.gridView.cgOrigin = displayBounds.origin
            win.gridView.displayBounds = displayBounds
            win.gridView.rebuildGrid()
            win.fadeIn()
            overlay = win
        }
        overlay?.gridView.selection = rect
        overlay?.gridView.label = edgeLabel(zone: zone, size: rect.size)
    }

    private func hideEdgePreview() {
        teardownOverlay()
        currentZone = nil
    }

    /// 엣지 드래그 추적 상태 초기화(미리보기 오버레이는 건드리지 않음 — 호출부에서 별도 정리).
    private func clearEdgeDrag() {
        dragToken &+= 1            // 진행 중인 비동기 캡처 무효화
        checkingDrag = false
        latestDragPoint = nil
        dragCandidate = nil
        dragInitialFrame = nil
        dragRejected = false
        dragStartPoint = nil
        needsCandidate = false
        dragConfirmed = false
        currentZone = nil
        edgeScreen = nil
        edgeUsable = .zero
        edgeDisplayBounds = .zero
    }

    // MARK: - 내부

    private func currentSelectionRect() -> CGRect {
        ScreenGeometry.unionRect(anchor: anchor, current: current,
                                 bounds: displayBounds,
                                 cols: Settings.shared.columns,
                                 rows: Settings.shared.rows)
    }

    /// 그리드 모드 라벨: "3 × 2 · 1280 × 720" (셀 수 · 실제 스냅될 창 크기, 여백 반영).
    private func gridSelectionLabel() -> String {
        let cells = (w: abs(current.col - anchor.col) + 1, h: abs(current.row - anchor.row) + 1)
        let size = applyGaps(currentSelectionRect()).size
        return "\(cells.w) × \(cells.h)  ·  \(Int(size.width)) × \(Int(size.height))"
    }

    /// 가장자리 스냅 미리보기 라벨: "왼쪽 절반 · 1280 × 1415".
    private func edgeLabel(zone: ScreenGeometry.EdgeZone, size: CGSize) -> String {
        let name: String
        switch zone {
        case .left: name = String(localized: "Left Half")
        case .right: name = String(localized: "Right Half")
        case .bottom: name = String(localized: "Bottom Half")
        case .top: name = String(localized: "Maximize")
        }
        return "\(name)  ·  \(Int(size.width)) × \(Int(size.height))"
    }

    /// 바깥 여백/안쪽 간격 적용. (그리드 셀은 displayBounds 기준)
    private func applyGaps(_ rect: CGRect) -> CGRect {
        applyGaps(rect, within: displayBounds)
    }

    /// 바깥 여백/안쪽 간격 적용(공통 규칙은 `ScreenGeometry.applyGaps`).
    private func applyGaps(_ rect: CGRect, within bounds: CGRect) -> CGRect {
        ScreenGeometry.applyGaps(rect, within: bounds,
                                 outerMargin: Settings.shared.outerMargin,
                                 innerGap: Settings.shared.innerGap)
    }

    private func teardownOverlay() {
        PawCursorController.shared.stop()
        watchdog?.invalidate()
        watchdog = nil
        overlay?.gridView.stopCat()   // 졸음 타이머를 먼저 내린다(오버레이가 사라진 뒤 돌면 안 됨).
        overlay?.fadeOut()   // 완료 후 스스로 orderOut — 참조는 지금 놓아도 된다.
        overlay = nil
        displayBounds = .zero
        targetWindow = nil
    }

    private func startWatchdog() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: watchdogTimeout, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                NSLog("Grid session watchdog fired — auto-cancelling to avoid lockout")
                self?.cancel()
            }
        }
    }
}

extension Notification.Name {
    /// 그리드/가장자리 스냅이 창에 확정 적용될 때(userInfo["pid"] = 대상 창의 프로세스). 온보딩 연습 판정용.
    static let gridSnapCommitted = Notification.Name("com.goldenrabbit.ohmygrid.snapCommitted")
}
