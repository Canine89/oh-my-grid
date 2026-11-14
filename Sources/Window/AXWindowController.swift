import AppKit
@preconcurrency import ApplicationServices

/// Cancellation is read on the AX queue and written on the main thread.
final class WindowRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

struct WindowSnapshot {
    let element: AXUIElement
    let frame: CGRect
    let pid: pid_t
}

enum WindowFailure: Error, Equatable {
    case permission, noWindow, invalidGeometry, unsupported, unresponsive, constrained, unavailable, cancelled
    case fullScreen

    static func fromAX(_ error: AXError) -> Self {
        switch error {
        case .apiDisabled: return .permission
        case .cannotComplete: return .unresponsive
        case .attributeUnsupported, .actionUnsupported, .notImplemented: return .unsupported
        case .invalidUIElement, .noValue: return .noWindow
        default: return .unavailable
        }
    }

    var message: String {
        switch self {
        case .cancelled: return String(localized: "Window action cancelled.")
        case .permission: return String(localized: "Allow Accessibility access in System Settings, then try again.")
        case .noWindow: return String(localized: "No movable window was found. Choose a normal app window and try again.")
        case .invalidGeometry: return String(localized: "This size or grid selection is invalid. Check the size and gaps.")
        case .unsupported: return String(localized: "This window does not support moving or resizing.")
        case .unresponsive: return String(localized: "Couldn’t communicate with this app. It may be busy or window access may be restricted.")
        case .constrained: return String(localized: "The app limited the window’s size or position. The requested layout could not be applied.")
        case .unavailable: return String(localized: "Window access failed. Check Accessibility access and try a different window.")
        case .fullScreen: return String(localized: "This window is in full screen. Exit full screen to move or resize it.")
        }
    }
}

/// All cross-process AX calls run on one worker queue, never on the event-tap/UI run loop.
/// A short per-message timeout prevents an unresponsive target from blocking later requests indefinitely.
final class AXWindowController: @unchecked Sendable {
    static let shared = AXWindowController()
    private let queue = DispatchQueue(label: "com.goldenrabbit.ohmygrid.ax", qos: .userInitiated)
    private let timeout: Float = 0.5
    // Accessed only on `queue`; all reads in one lookup share a deadline and cancellation token.
    private var readRequest = WindowRequest()
    private var readDeadline: TimeInterval?
    private init() {}

    @MainActor
    func queryWindow(at point: CGPoint? = nil, candidateHint: WindowCandidate? = nil,
                     applicationPID: pid_t? = nil, request: WindowRequest = WindowRequest(),
                     completion: @escaping @MainActor (Result<WindowSnapshot, WindowFailure>) -> Void) {
        let pid = applicationPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async {
            self.readRequest = request
            self.readDeadline = ProcessInfo.processInfo.systemUptime + 2.5
            defer { self.readDeadline = nil }
            let result: Result<WindowSnapshot, WindowFailure>
            if request.isCancelled {
                result = .failure(.cancelled)
            } else if !AXIsProcessTrusted() {
                result = .failure(.permission)
            } else if let point {
                result = self.window(at: point, candidateHint: candidateHint)
            } else if let candidateHint {
                result = self.window(matching: candidateHint)
            } else if let pid {
                let app = AXUIElementCreateApplication(pid)
                self.prepare(app)
                switch self.readAttribute(app, kAXFocusedWindowAttribute) {
                case .success(let raw) where CFGetTypeID(raw) == AXUIElementGetTypeID():
                    result = self.snapshot(raw as! AXUIElement)
                case .success: result = .failure(.noWindow)
                case .failure(let error): result = .failure(error)
                }
            } else { result = .failure(.noWindow) }
            if case .failure(let error) = result, error != .cancelled { glog("Window lookup failed: \(error)") }
            DispatchQueue.main.async { completion(result) }
        }
    }

    @MainActor
    func inspect(_ window: AXUIElement, completion: @escaping @MainActor (Result<WindowSnapshot, WindowFailure>) -> Void) {
        queue.async {
            let result = self.snapshot(window)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private struct PlacementContext {
        let target: CGRect
        let usableBounds: CGRect?
        let allowConstrainedFit: Bool
        let movable: Bool
        let resizable: Bool
        let shrunkFirst: Bool
        let app: AXUIElement
        let restoreEnhancedUI: Bool
    }

    private enum InitialStep {
        case alreadyAtTarget(WindowSnapshot)
        case continuePlacement(PlacementContext)
    }

    @MainActor
    func setFrame(_ rect: CGRect, for window: AXUIElement,
                  usableBounds: CGRect? = nil, allowConstrainedFit: Bool = false,
                  request: WindowRequest = WindowRequest(),
                  completion: @escaping @MainActor (Result<WindowSnapshot, WindowFailure>) -> Void) {
        queue.async {
            if request.isCancelled {
                DispatchQueue.main.async { completion(.failure(.cancelled)) }
                return
            }
            switch self.apply(rect, to: window, usableBounds: usableBounds,
                              allowConstrainedFit: allowConstrainedFit, request: request) {
            case .failure(let error):
                DispatchQueue.main.async { completion(.failure(error)) }
            case .success(.alreadyAtTarget(let snapshot)):
                DispatchQueue.main.async { completion(.success(snapshot)) }
            case .success(.continuePlacement(let context)):
                self.finishPlacement(context, window: window, request: request, completion: completion)
            }
        }
    }

    private func completePlacement(_ result: Result<WindowSnapshot, WindowFailure>,
                                   context: PlacementContext,
                                   completion: @escaping @MainActor (Result<WindowSnapshot, WindowFailure>) -> Void) {
        if context.restoreEnhancedUI {
            prepare(context.app)
            _ = AXUIElementSetAttributeValue(context.app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        DispatchQueue.main.async { completion(result) }
    }

    private func apply(_ rect: CGRect, to window: AXUIElement, usableBounds: CGRect?,
                       allowConstrainedFit: Bool, request: WindowRequest) -> Result<InitialStep, WindowFailure> {
        guard ScreenGeometry.isValidWindowRect(rect) else { return .failure(.invalidGeometry) }
        guard AXIsProcessTrusted() else { return .failure(.permission) }
        prepare(window)
        let before: WindowSnapshot
        switch snapshot(window) {
        case .success(let snapshot): before = snapshot
        case .failure(let error): return .failure(error)
        }
        if ScreenGeometry.matches(before.frame, target: rect) { return .success(.alreadyAtTarget(before)) }
        // 전체 화면·최소화된 창은 쓰기를 받아 주고 무시한다 → 검증 끝에 엉뚱한 "크기 제한" 안내가 뜬다.
        if boolAttribute(window, "AXFullScreen") { return .failure(.fullScreen) }
        if boolAttribute(window, kAXMinimizedAttribute) { return .failure(.noWindow) }
        var movable: DarwinBoolean = false
        var resizable: DarwinBoolean = false
        let positionError = AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &movable)
        let sizeError = AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &resizable)
        guard positionError == .success else { return .failure(failure(positionError)) }
        guard sizeError == .success else { return .failure(failure(sizeError)) }
        let needsMove = abs(before.frame.minX - rect.minX) > 2 || abs(before.frame.minY - rect.minY) > 2
        let needsResize = abs(before.frame.width - rect.width) > 2 || abs(before.frame.height - rect.height) > 2
        if !(allowConstrainedFit && movable.boolValue && !resizable.boolValue) {
            guard (!needsMove || movable.boolValue), (!needsResize || resizable.boolValue) else {
                return .failure(.unsupported)
            }
        }
        guard !request.isCancelled else { return .failure(.cancelled) }

        // Chromium·Electron 등이 켜 두는 AXEnhancedUserInterface는 크기·위치 변경을 가로채거나 되돌릴 수 있다.
        let app = AXUIElementCreateApplication(before.pid)
        let restoreEnhancedUI = boolAttributeFast(app, "AXEnhancedUserInterface")
        if restoreEnhancedUI {
            prepare(app)
            _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }

        let shouldShrinkFirst = resizable.boolValue &&
            (rect.width < before.frame.width - 2 || rect.height < before.frame.height - 2)
        let context = PlacementContext(target: rect, usableBounds: usableBounds,
                                       allowConstrainedFit: allowConstrainedFit,
                                       movable: movable.boolValue, resizable: resizable.boolValue,
                                       shrunkFirst: shouldShrinkFirst,
                                       app: app, restoreEnhancedUI: restoreEnhancedUI)

        if !resizable.boolValue {
            let fitted = ScreenGeometry.fittedRect(for: before.frame.size, target: rect, within: usableBounds)
            if let error = setPosition(fitted.origin, on: window) {
                if restoreEnhancedUI { _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
                return .failure(error)
            }
            return .success(.continuePlacement(context))
        }

        if shouldShrinkFirst {
            // 큰 창을 작은 셀·보조 모니터로 옮길 때 먼저 줄여 두면 이동 순간 옆 모니터로 넘치지 않는다.
            let preSize = CGSize(width: min(before.frame.width, rect.width),
                                 height: min(before.frame.height, rect.height))
            if let error = setSize(preSize, on: window) {
                if restoreEnhancedUI { _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
                return .failure(error)
            }
        } else if movable.boolValue {
            if let error = setPosition(rect.origin, on: window) {
                if restoreEnhancedUI { _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
                return .failure(error)
            }
        }
        return .success(.continuePlacement(context))
    }

    /// 크기·위치 쓰기를 대상 앱 런루프 턴별로 분리한다.
    /// 한 턴에 연달아 보내면 마지막 위치 쓰기가 이전 크기를 되살리는 앱이 있다.
    private func finishPlacement(_ context: PlacementContext, window: AXUIElement, request: WindowRequest,
                                 completion: @escaping @MainActor (Result<WindowSnapshot, WindowFailure>) -> Void) {
        if !context.resizable {
            verifyPlacement(context, window: window, request: request, attempt: 0, completion: completion)
            return
        }
        queue.asyncAfter(deadline: .now() + 0.035) {
            guard !request.isCancelled else {
                self.completePlacement(.failure(.cancelled), context: context, completion: completion)
                return
            }
            let current: WindowSnapshot
            switch self.snapshot(window) {
            case .success(let snapshot): current = snapshot
            case .failure(let error):
                self.completePlacement(.failure(error), context: context, completion: completion)
                return
            }
            if context.shrunkFirst {
                if context.movable,
                   abs(current.frame.minX - context.target.minX) > 2 || abs(current.frame.minY - context.target.minY) > 2,
                   let error = self.setPosition(context.target.origin, on: window) {
                    self.completePlacement(.failure(error), context: context, completion: completion)
                    return
                }
            } else if abs(current.frame.width - context.target.width) > 2 || abs(current.frame.height - context.target.height) > 2 {
                if let error = self.setSize(context.target.size, on: window) {
                    self.completePlacement(.failure(error), context: context, completion: completion)
                    return
                }
            }
            self.queue.asyncAfter(deadline: .now() + 0.035) {
                guard !request.isCancelled else {
                    self.completePlacement(.failure(.cancelled), context: context, completion: completion)
                    return
                }
                if case .success(let latest) = self.snapshot(window) {
                    let sizeNeedsWrite = abs(latest.frame.width - context.target.width) > 2 ||
                                         abs(latest.frame.height - context.target.height) > 2
                    if context.shrunkFirst, sizeNeedsWrite {
                        if let error = self.setSize(context.target.size, on: window) {
                            self.completePlacement(.failure(error), context: context, completion: completion)
                            return
                        }
                    } else if context.movable {
                        let desiredOrigin = context.allowConstrainedFit
                            ? ScreenGeometry.fittedRect(for: latest.frame.size, target: context.target, within: context.usableBounds).origin
                            : context.target.origin
                        if abs(latest.frame.minX - desiredOrigin.x) > 2 || abs(latest.frame.minY - desiredOrigin.y) > 2,
                           let error = self.setPosition(desiredOrigin, on: window) {
                            self.completePlacement(.failure(error), context: context, completion: completion)
                            return
                        }
                    }
                }
                self.verifyPlacement(context, window: window, request: request, attempt: 0, completion: completion)
            }
        }
    }

    /// AppKit·Electron은 AX 쓰기 응답 뒤 비동기로 프레임을 확정하거나 드래그 종료 시점에 크기를 되돌릴 수 있다.
    /// 워커 큐에서 안정될 때까지 확인하고, 앱의 최소·최대 크기 제한이 있으면 선택 영역 안에 깔끔히 맞춰 배치한다.
    private func verifyPlacement(_ context: PlacementContext, window: AXUIElement, request: WindowRequest, attempt: Int,
                                 completion: @escaping @MainActor (Result<WindowSnapshot, WindowFailure>) -> Void) {
        queue.asyncAfter(deadline: .now() + 0.065) {
            guard !request.isCancelled else {
                self.completePlacement(.failure(.cancelled), context: context, completion: completion)
                return
            }
            switch self.snapshot(window) {
            case .success(let actual):
                if ScreenGeometry.matches(actual.frame, target: context.target) {
                    glog("Placement verified: \(rs(actual.frame))")
                    self.completePlacement(.success(actual), context: context, completion: completion)
                    return
                }
                if !context.resizable {
                    let fitted = ScreenGeometry.fittedRect(for: actual.frame.size, target: context.target, within: context.usableBounds)
                    if ScreenGeometry.matches(actual.frame, target: fitted) {
                        glog("Fixed-size window placed cleanly: \(rs(actual.frame))")
                        self.completePlacement(.success(actual), context: context, completion: completion)
                        return
                    }
                    if attempt < 4 {
                        if (attempt == 1 || attempt == 3), context.movable {
                            _ = self.setPosition(fitted.origin, on: window)
                        }
                        self.verifyPlacement(context, window: window, request: request, attempt: attempt + 1, completion: completion)
                    } else {
                        glog("Placement constrained (non-resizable): target=\(rs(fitted)), actual=\(rs(actual.frame))")
                        self.completePlacement(.failure(.constrained), context: context, completion: completion)
                    }
                    return
                }

                let sizeMatches = abs(actual.frame.width - context.target.width) <= 2 &&
                                  abs(actual.frame.height - context.target.height) <= 2

                if attempt >= 1, ScreenGeometry.matchesWithinSizeIncrements(actual.frame, target: context.target) {
                    glog("Placement settled to app size increments: \(rs(actual.frame))")
                    self.completePlacement(.success(actual), context: context, completion: completion)
                    return
                }

                if attempt >= 2, context.allowConstrainedFit, !sizeMatches {
                    let fitted = ScreenGeometry.fittedRect(for: actual.frame.size, target: context.target, within: context.usableBounds)
                    if ScreenGeometry.matches(actual.frame, target: fitted) {
                        glog("Placement fitted to app size constraints: \(rs(actual.frame))")
                        self.completePlacement(.success(actual), context: context, completion: completion)
                        return
                    }
                }

                if attempt < 5 {
                    if attempt == 1 {
                        // 드래그 종료 직후 OS가 이전 크기나 위치를 덮어쓴 경우 한 번 더 재적용한다.
                        if !sizeMatches {
                            _ = self.setSize(context.target.size, on: window)
                        } else if context.movable {
                            _ = self.setPosition(context.target.origin, on: window)
                        }
                    } else if attempt == 2 || attempt == 4 {
                        if sizeMatches, context.movable {
                            _ = self.setPosition(context.target.origin, on: window)
                        } else if context.allowConstrainedFit, context.movable {
                            let fitted = ScreenGeometry.fittedRect(for: actual.frame.size, target: context.target, within: context.usableBounds)
                            _ = self.setPosition(fitted.origin, on: window)
                        }
                    }
                    self.verifyPlacement(context, window: window, request: request, attempt: attempt + 1, completion: completion)
                } else if ScreenGeometry.matchesWithinSizeIncrements(actual.frame, target: context.target) {
                    glog("Placement settled to app size increments: \(rs(actual.frame))")
                    self.completePlacement(.success(actual), context: context, completion: completion)
                } else if context.allowConstrainedFit {
                    let fitted = ScreenGeometry.fittedRect(for: actual.frame.size, target: context.target, within: context.usableBounds)
                    if ScreenGeometry.matches(actual.frame, target: fitted) {
                        glog("Placement fitted to app size constraints: \(rs(actual.frame))")
                        self.completePlacement(.success(actual), context: context, completion: completion)
                    } else {
                        glog("Placement constrained: target=\(rs(context.target)), fitted=\(rs(fitted)), actual=\(rs(actual.frame))")
                        self.completePlacement(.failure(.constrained), context: context, completion: completion)
                    }
                } else {
                    glog("Placement constrained: target=\(rs(context.target)), actual=\(rs(actual.frame))")
                    self.completePlacement(.failure(.constrained), context: context, completion: completion)
                }
            case .failure(let error):
                self.completePlacement(.failure(error), context: context, completion: completion)
            }
        }
    }

    private func setPosition(_ origin: CGPoint, on window: AXUIElement) -> WindowFailure? {
        var point = origin
        guard let value = AXValueCreate(.cgPoint, &point) else { return .unavailable }
        let error = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        return error == .success ? nil : failure(error)
    }

    private func setSize(_ size: CGSize, on window: AXUIElement) -> WindowFailure? {
        var targetSize = size
        guard let value = AXValueCreate(.cgSize, &targetSize) else { return .unavailable }
        let error = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        return error == .success ? nil : failure(error)
    }

    struct WindowCandidate: Equatable {
        let windowID: CGWindowID
        let pid: pid_t
        let frame: CGRect

        init(windowID: CGWindowID = kCGNullWindowID, pid: pid_t, frame: CGRect) {
            self.windowID = windowID
            self.pid = pid
            self.frame = frame
        }
    }

    static func candidateWindow(in windows: [[String: Any]], at point: CGPoint,
                                excludingPID: pid_t = getpid()) -> WindowCandidate? {
        for info in windows {
            guard let owner = info[kCGWindowOwnerPID as String] as? NSNumber,
                  owner.int32Value != excludingPID,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let raw = info[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: raw as CFDictionary),
                  frame.contains(point) else { continue }
            let wid = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? kCGNullWindowID
            return WindowCandidate(windowID: wid, pid: owner.int32Value, frame: frame)
        }
        return nil
    }

    static func candidateOwnerPID(in windows: [[String: Any]], at point: CGPoint) -> pid_t? {
        candidateWindow(in: windows, at: point)?.pid
    }

    /// WindowServer 메타데이터만 조회(대상 앱 IPC 없음, ~0.5ms).
    static func windowCandidate(at point: CGPoint) -> WindowCandidate? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return candidateWindow(in: infos, at: point)
    }

    /// 특정 `CGWindowID`의 현재 화면 프레임을 즉시 조회(대상 앱 IPC 없음, ~0.15ms).
    static func liveWindowFrame(windowID: CGWindowID) -> CGRect? {
        guard windowID != kCGNullWindowID,
              let infos = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let info = infos.first,
              let raw = info[kCGWindowBounds as String] as? [String: Any],
              let frame = CGRect(dictionaryRepresentation: raw as CFDictionary),
              ScreenGeometry.isValidWindowRect(frame) else { return nil }
        return frame
    }

    static func matchesCandidate(_ window: WindowSnapshot, candidate: WindowCandidate,
                                 liveFrame: CGRect? = nil, motionTolerance: CGFloat = 2) -> Bool {
        guard window.pid == candidate.pid else { return false }
        let reference = liveFrame ?? candidate.frame
        guard ScreenGeometry.isValidWindowRect(window.frame), ScreenGeometry.isValidWindowRect(reference) else { return false }
        let sizeTolerance = max(2, min(motionTolerance, 6))
        return abs(window.frame.minX - reference.minX) <= motionTolerance &&
               abs(window.frame.minY - reference.minY) <= motionTolerance &&
               abs(window.frame.width - reference.width) <= sizeTolerance &&
               abs(window.frame.height - reference.height) <= sizeTolerance
    }

    private func resolveEffectiveCandidate(at point: CGPoint, hint: WindowCandidate?) -> WindowCandidate? {
        let atPoint = Self.windowCandidate(at: point)
        guard let hint else { return atPoint }
        let hintLive = Self.liveWindowFrame(windowID: hint.windowID)
        if let atPoint {
            if atPoint.windowID == hint.windowID && hint.windowID != kCGNullWindowID {
                return WindowCandidate(windowID: hint.windowID, pid: hint.pid, frame: hintLive ?? atPoint.frame)
            }
            // 원래 잡고 있던 창이 실제로 이동 중이면(커서가 타이틀바 밖으로 잠깐 나갔더라도) 그 창을 유지한다.
            // 반대로 원래 창이 제자리에 있고 커서 아래에 새 창이 생겼다면(브라우저 탭 분리 등) 새 창을 따른다.
            if let hintLive, !ScreenGeometry.matches(hintLive, target: hint.frame) {
                return WindowCandidate(windowID: hint.windowID, pid: hint.pid, frame: hintLive)
            }
            return atPoint
        }
        if let hintLive {
            return WindowCandidate(windowID: hint.windowID, pid: hint.pid, frame: hintLive)
        }
        return nil
    }

    private func window(matching candidate: WindowCandidate) -> Result<WindowSnapshot, WindowFailure> {
        let app = AXUIElementCreateApplication(candidate.pid)
        prepare(app)
        var lastFailure: WindowFailure = .noWindow

        // 1) 포커스 창 우선 확인: 드래그 중인 창의 대다수를 1회 조회로 즉시 찾는다(타이틀바 드래그 중 느린 hit-test 우회).
        if case .success(let raw) = readAttribute(app, kAXFocusedWindowAttribute),
           CFGetTypeID(raw) == AXUIElementGetTypeID() {
            switch snapshot(raw as! AXUIElement) {
            case .success(let snap):
                let live = Self.liveWindowFrame(windowID: candidate.windowID)
                if Self.matchesCandidate(snap, candidate: candidate, liveFrame: live,
                                         motionTolerance: live != nil ? 28 : 2) {
                    return .success(snap)
                }
            case .failure(let error):
                if error == .permission || error == .cancelled { return .failure(error) }
                lastFailure = error
            }
        }

        // 2) 같은 앱의 창 목록에서 실시간 WindowServer 프레임과 대조(비활성 창 드래그·창 크기 고정 클릭 대응).
        switch readAttribute(app, kAXWindowsAttribute) {
        case .failure(let error):
            if error == .permission || error == .cancelled { return .failure(error) }
            lastFailure = error
        case .success(let raw):
            if CFGetTypeID(raw) == CFArrayGetTypeID(), let windows = raw as? [AXUIElement] {
                for window in windows.prefix(32) {
                    guard !readRequest.isCancelled else { return .failure(.cancelled) }
                    if let deadline = readDeadline, ProcessInfo.processInfo.systemUptime >= deadline {
                        return .failure(.unresponsive)
                    }
                    switch snapshot(window) {
                    case .success(let snap):
                        let live = Self.liveWindowFrame(windowID: candidate.windowID)
                        if Self.matchesCandidate(snap, candidate: candidate, liveFrame: live,
                                                 motionTolerance: live != nil ? 28 : 2) {
                            return .success(snap)
                        }
                    case .failure(let error):
                        lastFailure = error
                    }
                }
            }
        }
        return .failure(lastFailure)
    }

    private func window(at point: CGPoint, candidateHint: WindowCandidate? = nil) -> Result<WindowSnapshot, WindowFailure> {
        guard point.x.isFinite, point.y.isFinite else { return .failure(.invalidGeometry) }
        let candidate = resolveEffectiveCandidate(at: point, hint: candidateHint)
        var lastFailure: WindowFailure = .noWindow

        if let candidate {
            switch window(matching: candidate) {
            case .success(let snapshot): return .success(snapshot)
            case .failure(let error):
                if error == .permission || error == .cancelled { return .failure(error) }
                lastFailure = error
            }
        }

        // Fallback: kAXWindows 목록에 안 잡히는 특수 앱 창에 한해 시스템 hit-test 시도.
        let system = AXUIElementCreateSystemWide()
        let hit: Result<AXUIElement, WindowFailure> = read { timeout in
            AXUIElementSetMessagingTimeout(system, min(timeout, 0.25))
            var element: AXUIElement?
            let error = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element)
            return (error, element)
        }
        if case .success(let element) = hit, let window = enclosingWindow(of: element) {
            switch snapshot(window) {
            case .success(let snapshot):
                if let candidate {
                    let live = Self.liveWindowFrame(windowID: candidate.windowID) ?? candidate.frame
                    if snapshot.pid == candidate.pid, live.insetBy(dx: -28, dy: -28).contains(point) || snapshot.frame.contains(point) {
                        return .success(snapshot)
                    }
                } else if snapshot.frame.contains(point), snapshot.pid != getpid() {
                    return .success(snapshot)
                }
            case .failure(let error): lastFailure = error
            }
        } else if case .failure(let error) = hit {
            if error == .permission || error == .cancelled { return .failure(error) }
            if candidate == nil { lastFailure = error }
        }
        return .failure(lastFailure)
    }

    private func prepare(_ element: AXUIElement) { AXUIElementSetMessagingTimeout(element, timeout) }

    /// 불리언 속성. 지원하지 않거나 읽기 실패면 false(배치를 막지 않는다).
    private func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool {
        guard case .success(let value) = readAttribute(element, attribute),
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
        return CFBooleanGetValue((value as! CFBoolean))
    }

    /// 재시도 없이 짧게 불리언 속성을 읽는다(`AXEnhancedUserInterface` 같은 선택적 속성용).
    private func boolAttributeFast(_ element: AXUIElement, _ attribute: String) -> Bool {
        AXUIElementSetMessagingTimeout(element, 0.15)
        defer { prepare(element) }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let raw = value, CFGetTypeID(raw) == CFBooleanGetTypeID() else { return false }
        return CFBooleanGetValue((raw as! CFBoolean))
    }

    private func failure(_ error: AXError) -> WindowFailure {
        glog("AX call failed: \(error.rawValue)")
        return WindowFailure.fromAX(error)
    }

    private func read<Value>(_ operation: (Float) -> (AXError, Value?)) -> Result<Value, WindowFailure> {
        AXReadPolicy.read(request: readDeadline == nil ? WindowRequest() : readRequest,
                          deadline: readDeadline ?? (ProcessInfo.processInfo.systemUptime + 1.5), operation: operation)
    }

    private func readAttribute(_ element: AXUIElement, _ attribute: String) -> Result<CFTypeRef, WindowFailure> {
        let result: Result<CFTypeRef, WindowFailure> = read { timeout in
            AXUIElementSetMessagingTimeout(element, timeout)
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            return (error, value)
        }
        if case .failure(let error) = result, error == .unresponsive || error == .permission {
            glog("AX read \(attribute) failed: \(error)")
        }
        return result
    }

    private func snapshot(_ window: AXUIElement) -> Result<WindowSnapshot, WindowFailure> {
        prepare(window)
        let position: CFTypeRef
        let size: CFTypeRef
        switch readAttribute(window, kAXPositionAttribute) {
        case .success(let value): position = value
        case .failure(let error): return .failure(error)
        }
        switch readAttribute(window, kAXSizeAttribute) {
        case .success(let value): size = value
        case .failure(let error): return .failure(error)
        }
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return .failure(.unsupported) }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &p),
              AXValueGetValue(size as! AXValue, .cgSize, &s) else { return .failure(.unsupported) }
        let frame = CGRect(origin: p, size: s)
        guard ScreenGeometry.isValidWindowRect(frame) else { return .failure(.invalidGeometry) }
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return .failure(.noWindow) }
        return .success(WindowSnapshot(element: window, frame: frame, pid: pid))
    }

    private func enclosingWindow(of element: AXUIElement) -> AXUIElement? {
        prepare(element)
        if let win = copyElement(element, kAXWindowAttribute), role(win) == kAXWindowRole as String { return win }
        var current: AXUIElement? = element
        for _ in 0..<12 {
            guard let el = current else { break }
            if role(el) == kAXWindowRole as String { return el }
            current = copyElement(el, kAXParentAttribute)
        }
        return nil
    }

    private func role(_ element: AXUIElement) -> String? {
        prepare(element)
        guard case .success(let value) = readAttribute(element, kAXRoleAttribute) else { return nil }
        return value as? String
    }

    private func copyElement(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        prepare(element)
        guard case .success(let raw) = readAttribute(element, attribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let result = raw as! AXUIElement
        prepare(result)
        return result
    }
}
