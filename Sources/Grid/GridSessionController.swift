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
    var hasPending: Bool { pendingWindow != nil || pendingCandidate != nil }

    private var placementRequest = WindowRequest()
    private var dragLookupRequest = WindowRequest()
    /// 커밋된 창 배치(적용+검증)의 취소 토큰. `beginDrag`의 매 클릭 `cancel()`에는 살아남고,
    /// 새 그리드 무장·같은 창 재드래그·새 커밋 때만 교체/취소된다.
    private var activePlacement: WindowRequest?
    /// `activePlacement`가 옮기는 창. 다른 창을 드래그할 때는 그 배치를 끊지 않는다.
    private var activePlacementWindow: AXUIElement?
    private var activePlacementWindowID: CGWindowID?
    private var sessionGeneration = 0
    private var commitWhenReady = false
    private var checkingDrag = false
    private var latestDragPoint: CGPoint?
    private var targetWindow: AXUIElement?
    private var targetWindowID: CGWindowID?
    private var displayBounds: CGRect = .zero
    private var anchor = ScreenGeometry.Cell(col: 0, row: 0)
    private var current = ScreenGeometry.Cell(col: 0, row: 0)
    private var overlay: GridOverlayWindow?

    // 좌버튼을 뗄 때 한 번에 스냅할 목표. 그 전까지는 창을 건드리지 않아(드래그를 그대로 둬서)
    // 번쩍임 없이 마지막에 딱 한 번만 이동한다.
    private var pendingWindow: AXUIElement?
    private var pendingCandidate: AXWindowController.WindowCandidate?
    private var pendingFrame: CGRect?
    private var pendingUsableBounds: CGRect?

    private var watchdog: Timer?
    private let watchdogTimeout: TimeInterval = 15

    // MARK: 가장자리 절반 스냅 (일반 드래그) 상태
    /// WindowServer 메타데이터 전용 경량 큐(대상 앱 AX IPC 없음 → 클릭·텍스트 선택 시 지연/타임아웃 0).
    private let windowProbeQueue = DispatchQueue(label: "com.goldenrabbit.ohmygrid.window-probe", qos: .userInteractive)
    /// 마우스 다운 시점의 후보 창 메타데이터(`windowID`, `pid`, 초기 프레임).
    private var dragWindowCandidate: AXWindowController.WindowCandidate?
    /// 드래그가 확정된 뒤 비동기로 해석해 둔 AX 창 요소.
    private var dragCandidate: AXUIElement?
    /// 마우스 다운 지점(드래그 거리·테두리 리사이즈 판별 기준).
    private var dragStartPoint: CGPoint?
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
    /// 인접 모니터와 맞닿은 경계면에서 통과 드래그와 스냅 의도를 구분하는 짧은 홀드 타이머.
    private var sharedEdgeTimer: Timer?
    private var pendingSharedEdge: (displayID: CGDirectDisplayID, zone: ScreenGeometry.EdgeZone)?
    private let sharedEdgeDwellInterval: TimeInterval = 0.22
    /// 가장자리 밴드 폭(px)과 창 드래그 확정 최소 이동거리(px).
    private let edgeThreshold: CGFloat = 12
    private let dragConfirmDistance: CGFloat = 6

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

        // 드래그 시작 때 잡아 둔 후보 창이 있으면 빠르게 이동 중이어도 대상을 놓치지 않게 힌트로 넘긴다.
        let candidateHint = dragWindowCandidate
        let preResolvedWindow = dragConfirmed ? dragCandidate : nil

        // 가장자리 미리보기가 떠 있었다면 정리(그리드와 상호 배타).
        overlay?.orderOut(nil)
        hideEdgePreview()
        clearEdgeDrag()

        placementRequest.cancel()
        placementRequest = WindowRequest()
        activePlacement?.cancel()
        activePlacement = nil
        activePlacementWindow = nil
        activePlacementWindowID = nil
        sessionGeneration &+= 1
        let generation = sessionGeneration
        commitWhenReady = false
        targetWindow = nil
        targetWindowID = candidateHint?.windowID
        // 셀 계산은 메뉴바/Dock을 제외한 사용 영역 기준 → 스냅 창이 Dock·상단바와 안 겹침.
        displayBounds = ScreenGeometry.cgVisibleBounds(for: screen)
        pendingWindow = nil
        pendingCandidate = nil
        pendingFrame = nil
        pendingUsableBounds = nil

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
        win.gridView.startCompanion()    // 사용 영역 중앙에 앉아 커서를 바라본다(그리드 모드 전용).
        win.gridView.trackCompanion(cgPoint: point)
        overlay = win // Shown only after hit-testing, so our own overlay cannot become the target.

        isArmed = true
        startWatchdog()

        if let preResolvedWindow {
            targetWindow = preResolvedWindow
            win.fadeIn()
            return true
        }

        AXWindowController.shared.queryWindow(at: point, candidateHint: candidateHint,
                                              request: placementRequest) { [weak self] result in
            guard let self, self.sessionGeneration == generation, self.isArmed else { return }
            switch result {
            case .success(let snapshot):
                self.targetWindow = snapshot.element
                if self.commitWhenReady { self.commitPending() }
                else { self.overlay?.fadeIn() }
            case .failure(let error):
                self.cancel()
                if error != .cancelled { PermissionNotice.show(text: error.message) }
            }
        }
        return true
    }

    /// 무장 중 마우스 이동 시 호출 — 선택 셀 블록 갱신. (창은 건드리지 않음)
    func update(to point: CGPoint) {
        guard isArmed else { return }
        current = ScreenGeometry.cell(at: point,
                                      bounds: displayBounds,
                                      cols: Settings.shared.columns,
                                      rows: Settings.shared.rows)
        overlay?.gridView.selection = currentSelectionRect()
        overlay?.gridView.label = gridSelectionLabel()
        overlay?.gridView.trackCompanion(cgPoint: point)
        startWatchdog()   // 입력이 있으면 워치독 리셋
    }

    /// 우클릭-업 시 호출 — 그리드를 닫고 목표를 확정만 한다. 실제 창 이동은 좌버튼 해제 때.
    func lockSelection() {
        guard isArmed else { return }
        if let window = targetWindow {
            pendingWindow = window
            pendingCandidate = nil
            pendingUsableBounds = displayBounds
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
        let windowID = targetWindowID
        if isArmed { lockSelection() }
        guard let frame = pendingFrame, (pendingWindow != nil || pendingCandidate != nil) else { return }
        let window = pendingWindow
        let candidate = pendingCandidate
        let usable = pendingUsableBounds
        pendingWindow = nil
        pendingCandidate = nil
        pendingFrame = nil
        pendingUsableBounds = nil
        targetWindow = nil
        targetWindowID = nil
        commitWhenReady = false
        // 커밋된 배치는 전용 토큰으로 진행 — 다음 클릭(beginDrag→cancel)이 세대를 올려도 중단되지 않는다.
        // 이전에는 스냅 직후 아무 곳이나 클릭하면 크기 적용·검증이 끊겨 "스냅이 안 된" 것처럼 보였다.
        activePlacement?.cancel()
        let request = WindowRequest()
        activePlacement = request
        activePlacementWindow = window
        activePlacementWindowID = candidate?.windowID ?? windowID
        // Let the OS finish its drag before applying the final frame once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, !request.isCancelled else { return }
            if let window {
                self.applyCommittedFrame(frame, usable: usable, to: window, request: request)
            } else if let candidate {
                AXWindowController.shared.queryWindow(candidateHint: candidate, request: request) { [weak self] lookup in
                    guard let self, !request.isCancelled else { return }
                    switch lookup {
                    case .success(let snapshot):
                        if self.activePlacement === request { self.activePlacementWindow = snapshot.element }
                        self.applyCommittedFrame(frame, usable: usable, to: snapshot.element, request: request)
                    case .failure(.cancelled):
                        if self.activePlacement === request {
                            self.activePlacement = nil
                            self.activePlacementWindow = nil
                            self.activePlacementWindowID = nil
                        }
                    case .failure(let error):
                        if self.activePlacement === request {
                            self.activePlacement = nil
                            self.activePlacementWindow = nil
                            self.activePlacementWindowID = nil
                        }
                        PermissionNotice.show(text: error.message)
                    }
                }
            }
        }
    }

    private func applyCommittedFrame(_ frame: CGRect, usable: CGRect?, to window: AXUIElement, request: WindowRequest) {
        AXWindowController.shared.setFrame(frame, for: window, usableBounds: usable,
                                           allowConstrainedFit: true, request: request) { [weak self] result in
            if let self, self.activePlacement === request {
                self.activePlacement = nil
                self.activePlacementWindow = nil
                self.activePlacementWindowID = nil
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

    /// 취소 — 창 변경 없이 오버레이만 정리.
    func cancel() {
        placementRequest.cancel()
        placementRequest = WindowRequest()
        sessionGeneration &+= 1
        commitWhenReady = false
        teardownOverlay()
        clearEdgeDrag()
        targetWindow = nil
        targetWindowID = nil
        pendingWindow = nil
        pendingCandidate = nil
        pendingFrame = nil
        pendingUsableBounds = nil
        isArmed = false
    }

    // MARK: - 가장자리 절반 스냅

    /// leftMouseDown 시 호출 — 다운 지점을 기록하고 백그라운드에서 WindowServer 후보 메타데이터만 잡는다.
    /// 대상 앱 AX IPC는 창이 실제로 움직인 것이 확인될 때까지 호출하지 않으므로 순수 클릭·텍스트 선택에 영향이 없다.
    func beginDrag(at point: CGPoint) {
        cancel()
        sessionGeneration &+= 1
        clearEdgeDrag()
        // 매 좌클릭마다 불리는 콜백 경로 — IPC 없는 캐시 값만 사용.
        guard (Settings.shared.edgeSnapEnabled || Settings.shared.enabled),
              AccessibilityPermission.lastKnownGranted else { return }
        dragStartPoint = point
        dragToken &+= 1
        let token = dragToken
        windowProbeQueue.async { [weak self] in
            let candidate = AXWindowController.windowCandidate(at: point)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.dragToken == token, !self.isArmed else { return }
                    self.dragWindowCandidate = candidate
                    if let latest = self.latestDragPoint { self.updateEdgeDrag(to: latest) }
                }
            }
        }
    }

    /// leftMouseDragged(그리드 비무장 시) 호출 — 창 이동을 확정하고 가장자리 존 미리보기를 갱신한다.
    func updateEdgeDrag(to point: CGPoint) {
        guard !isArmed, Settings.shared.edgeSnapEnabled else { return }
        latestDragPoint = point
        guard let start = dragStartPoint, let candidate = dragWindowCandidate, !dragRejected else { return }

        // 1) 창이 실제로 움직였는지 WindowServer 프레임으로 먼저 확정(가장자리 도달 전에도 미리 확정해 둔다).
        if !dragConfirmed {
            guard !checkingDrag,
                  hypot(point.x - start.x, point.y - start.y) >= dragConfirmDistance else { return }
            checkingDrag = true
            let token = dragToken
            let pointerDistance = hypot(point.x - start.x, point.y - start.y)
            windowProbeQueue.async { [weak self] in
                let live = AXWindowController.liveWindowFrame(windowID: candidate.windowID)
                let tornOff: AXWindowController.WindowCandidate? = {
                    guard pointerDistance >= 32,
                          live == nil || ScreenGeometry.matches(live!, target: candidate.frame),
                          let current = AXWindowController.windowCandidate(at: point),
                          current.windowID != candidate.windowID else { return nil }
                    return current
                }()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.checkingDrag = false
                        guard self.dragToken == token, !self.isArmed else { return }
                        if let tornOff {
                            // 브라우저 탭을 끌어 새 창으로 분리한 경우 새 창을 추적 대상으로 교체한다.
                            self.dragWindowCandidate = tornOff
                            return
                        }
                        guard let liveFrame = live else { return }
                        let beingPlaced = (self.activePlacementWindowID != nil &&
                                           self.activePlacementWindowID == candidate.windowID)
                            || (self.activePlacementWindow != nil && self.dragCandidate != nil &&
                                CFEqual(self.activePlacementWindow, self.dragCandidate))
                        if !beingPlaced,
                           ScreenGeometry.isBorderResize(from: candidate.frame, to: liveFrame, startPoint: start) {
                            self.dragRejected = true
                            return
                        }
                        if ScreenGeometry.isWindowMove(from: candidate.frame, to: liveFrame,
                                                       minimumDistance: self.dragConfirmDistance, startPoint: start)
                            || (beingPlaced && hypot(liveFrame.minX - candidate.frame.minX,
                                                     liveFrame.minY - candidate.frame.minY) >= self.dragConfirmDistance) {
                            self.dragConfirmed = true
                            if beingPlaced {
                                self.activePlacement?.cancel()
                                self.activePlacement = nil
                                self.activePlacementWindow = nil
                                self.activePlacementWindowID = nil
                            }
                            self.resolveDraggedAXWindow(at: point, candidate: candidate, token: token)
                            if let latest = self.latestDragPoint { self.updateEdgeDrag(to: latest) }
                        }
                    }
                }
            }
            return
        }

        // 2) 디스플레이 및 가장자리 존 판정.
        let allDisplays = ScreenGeometry.allDisplays()
        guard let display = ScreenGeometry.displayContaining(cgPoint: point, among: allDisplays),
              let screen = ScreenGeometry.screen(for: display.id) else { return }

        guard let match = ScreenGeometry.edgeMatch(at: point, bounds: display.bounds, threshold: edgeThreshold,
                                                   neighbors: allDisplays.map(\.bounds)) else {
            cancelSharedEdgeDwell()
            if currentZone != nil { hideEdgePreview() }
            return
        }

        if !match.isShared {
            cancelSharedEdgeDwell()
            activateEdgeZone(match.zone, display: display, screen: screen)
            return
        }

        // 인접 모니터와 맞닿은 경계면: 이미 해당 경계 미리보기가 켜져 있으면 유지하고,
        // 처음 닿았을 때는 옆 모니터로 넘기는 통과 동작과 구분하기 위해 잠깐 멈췄을 때만 켠다.
        if currentZone == match.zone && edgeDisplayBounds == display.bounds {
            activateEdgeZone(match.zone, display: display, screen: screen)
            return
        }
        if currentZone != nil { hideEdgePreview() }
        scheduleSharedEdgeDwell(zone: match.zone, display: display, screen: screen)
    }

    private func resolveDraggedAXWindow(at point: CGPoint, candidate: AXWindowController.WindowCandidate, token: Int) {
        dragLookupRequest.cancel()
        let request = WindowRequest()
        dragLookupRequest = request
        AXWindowController.shared.queryWindow(at: point, candidateHint: candidate, request: request) { [weak self] result in
            guard let self, self.dragToken == token, !self.isArmed else { return }
            if case .success(let snapshot) = result {
                self.dragCandidate = snapshot.element
            }
        }
    }

    private func activateEdgeZone(_ zone: ScreenGeometry.EdgeZone,
                                  display: (id: CGDirectDisplayID, bounds: CGRect),
                                  screen: NSScreen) {
        edgeScreen = screen
        edgeDisplayBounds = display.bounds
        edgeUsable = ScreenGeometry.cgVisibleBounds(for: screen)
        let target = applyGaps(ScreenGeometry.rect(for: zone, usable: edgeUsable), within: edgeUsable)
        showEdgePreview(rect: target, zone: zone, screen: screen, displayBounds: display.bounds)
        currentZone = zone
    }

    private func scheduleSharedEdgeDwell(zone: ScreenGeometry.EdgeZone,
                                         display: (id: CGDirectDisplayID, bounds: CGRect),
                                         screen: NSScreen) {
        if let pending = pendingSharedEdge, pending.displayID == display.id, pending.zone == zone {
            return
        }
        cancelSharedEdgeDwell()
        pendingSharedEdge = (display.id, zone)
        let token = dragToken
        let timer = Timer(timeInterval: sharedEdgeDwellInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.dragToken == token, !self.isArmed,
                      self.dragConfirmed, !self.dragRejected,
                      let point = self.latestDragPoint else { return }
                self.pendingSharedEdge = nil
                self.sharedEdgeTimer = nil
                let allDisplays = ScreenGeometry.allDisplays()
                guard let curDisplay = ScreenGeometry.displayContaining(cgPoint: point, among: allDisplays),
                      curDisplay.id == display.id,
                      let curScreen = ScreenGeometry.screen(for: curDisplay.id),
                      let match = ScreenGeometry.edgeMatch(at: point, bounds: curDisplay.bounds,
                                                           threshold: self.edgeThreshold,
                                                           neighbors: allDisplays.map(\.bounds)),
                      match.zone == zone else { return }
                self.activateEdgeZone(zone, display: curDisplay, screen: curScreen)
            }
        }
        sharedEdgeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func cancelSharedEdgeDwell() {
        sharedEdgeTimer?.invalidate()
        sharedEdgeTimer = nil
        pendingSharedEdge = nil
    }

    /// leftMouseUp 시 호출 — 확정된 존이 있으면 pending 목표로 설정한다(실제 스냅은 `commitPending`).
    func endEdgeDrag() {
        if dragConfirmed, let zone = currentZone, (dragCandidate != nil || dragWindowCandidate != nil) {
            pendingWindow = dragCandidate
            pendingCandidate = dragCandidate == nil ? dragWindowCandidate : nil
            pendingUsableBounds = edgeUsable
            pendingFrame = applyGaps(ScreenGeometry.rect(for: zone, usable: edgeUsable), within: edgeUsable)
            targetWindowID = dragWindowCandidate?.windowID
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
        cancelSharedEdgeDwell()
        teardownOverlay()
        currentZone = nil
    }

    /// 엣지 드래그 추적 상태 초기화(미리보기 오버레이는 건드리지 않음 — 호출부에서 별도 정리).
    private func clearEdgeDrag() {
        dragToken &+= 1            // 진행 중인 비동기 캡처 무효화
        dragLookupRequest.cancel()
        dragLookupRequest = WindowRequest()
        cancelSharedEdgeDwell()
        checkingDrag = false
        latestDragPoint = nil
        dragWindowCandidate = nil
        dragCandidate = nil
        dragRejected = false
        dragStartPoint = nil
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
        watchdog?.invalidate()
        watchdog = nil
        overlay?.gridView.stopCompanion()   // 애니메이션 타이머를 먼저 내린다(오버레이가 사라진 뒤 돌면 안 됨).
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
