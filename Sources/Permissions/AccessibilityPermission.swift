import AppKit
import ApplicationServices

/// 손쉬운 사용(접근성) 권한은 entitlement가 아니라 사용자 동의로만 부여된다.
/// 다른 앱의 창을 이동/리사이즈(AX)하고 글로벌 마우스 이벤트 탭(CGEventTap)을 설치하려면 필수다.
enum AccessibilityPermission {
    private static let requestRecordedKey = "accessibilityPermissionRequestRecorded"
    /// TCC 요청(TCCAccessRequest)은 tccd 응답을 기다리는 동기 IPC다. 메인 스레드에서 부르면
    /// 이벤트 탭 콜백까지 멈춰 시스템 입력 전체가 잡히므로 전용 큐에서만 호출한다.
    private static let requestQueue = DispatchQueue(label: "com.goldenrabbit.ohmygrid.tcc", qos: .userInitiated)
    private static let cacheLock = NSLock()
    private static var cachedGranted = false

    /// 이미 허용되었는지 확인 (prompt 없음). tccd IPC를 수반하므로 입력 콜백에서는 `lastKnownGranted`를 쓴다.
    static var isGranted: Bool {
        let granted = AXIsProcessTrusted()
        cacheLock.lock()
        cachedGranted = granted
        cacheLock.unlock()
        if !granted {
            // 이 동기 조회가 회수를 먼저 관찰하면 캐시가 이미 false 라 `refreshAsync` 는 "변화 없음"으로
            // 끝난다. 그래도 남은 능동 탭은 반드시 내려야 하므로 실제 탭 상태 기준으로 정리를 예약한다.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { reconcile(granted: false, changed: false) }
            }
        }
        return granted
    }

    /// `isGranted`가 마지막으로 관찰한 값. IPC 없이 즉시 반환 — 이벤트 탭 콜백 등 지연이 허용되지 않는 경로 전용.
    /// 탭은 권한이 있어야 설치되므로 콜백이 도는 동안 이 값은 실제와 어긋나지 않는다.
    static var lastKnownGranted: Bool {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cachedGranted
    }

    /// 이전 실행에서 자동 prompt를 이미 요청했는지 (requestOnce가 다시 뜨지 않는 상태인지).
    static var hasRequestedBefore: Bool {
        UserDefaults.standard.bool(forKey: requestRecordedKey)
    }

    /// 시스템 권한 prompt를 띄운다. 백그라운드 큐에서 요청하고 결과는 메인 스레드로 돌려준다.
    /// 사용자가 결정하기 전이면 false가 전달될 수 있다.
    static func request(completion: (@MainActor (Bool) -> Void)? = nil) {
        requestQueue.async {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let options = [key: true] as CFDictionary
            let granted = AXIsProcessTrustedWithOptions(options)
            cacheLock.lock()
            cachedGranted = granted
            cacheLock.unlock()
            glog("Accessibility prompt requested; granted=\(granted)")
            guard let completion else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(granted) }
            }
        }
    }

    /// 자동 권한 요청은 최초 실행에서만 한다.
    ///
    /// macOS가 아직 TCC 변경을 반영하지 못했거나 사용자가 요청을 거절한 상태에서
    /// 매 실행마다 prompt 옵션을 넘기면 같은 안내가 계속 나타날 수 있다. 이후에는
    /// 메뉴와 설정 창의 명시적인 버튼으로 다시 열 수 있으므로 요청 여부를 저장한다.
    static func requestOnce() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: requestRecordedKey) == false else { return }

        // 시스템 창이 열린 뒤 앱이 종료되더라도 다음 실행에서 중복 요청하지 않도록
        // API 호출 전에 기록한다.
        defaults.set(true, forKey: requestRecordedKey)
        request()
    }

    /// 사용자가 메뉴/설정에서 복구할 때: 시스템 prompt를 다시 띄운 뒤 설정 패널을 연다.
    /// 앱이 손쉬운 사용 목록에 안 보이는 경우에도 prompt가 등록을 유도한다.
    /// prompt 요청은 메인 스레드를 막지 않도록 백그라운드에서 진행된다.
    @MainActor
    static func requestAndOpenSettings() {
        guard !isOpeningSettings else { return }
        if !isGranted { request() }
        openSystemSettings()
        NotificationCenter.default.post(name: .accessibilityPermissionWatchRequested, object: nil)
        notifyStatusChanged()
    }

    static let settingsBundleID = "com.apple.systempreferences"
    static let settingsPaneURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    @MainActor private static var isOpeningSettings = false

    /// Only dispatch the pane URL if System Settings is its registered handler.
    /// Otherwise launch the application directly, never the system's “choose an app” dialog.
    static func resolvedPaneURL(handler: URL?, application: URL) -> URL? {
        guard handler?.standardizedFileURL == application.standardizedFileURL else { return nil }
        return settingsPaneURL
    }

    @MainActor
    static func openSystemSettings() {
        guard !isOpeningSettings else { return }
        let workspace = NSWorkspace.shared
        guard let application = workspace.urlForApplication(withBundleIdentifier: settingsBundleID) else {
            showManualSettingsNotice()
            return
        }
        isOpeningSettings = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.promptsUserIfNeeded = false
        configuration.addsToRecentItems = false
        if let pane = resolvedPaneURL(handler: workspace.urlForApplication(toOpen: settingsPaneURL), application: application) {
            workspace.open([pane], withApplicationAt: application, configuration: configuration) { _, error in
                DispatchQueue.main.async {
                    if error != nil {
                        openSettingsApplication(application)
                    } else {
                        isOpeningSettings = false
                    }
                }
            }
        } else {
            openSettingsApplication(application)
        }
    }

    @MainActor
    private static func openSettingsApplication(_ application: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.promptsUserIfNeeded = false
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: application, configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                isOpeningSettings = false
                showManualSettingsNotice()
            }
        }
    }

    @MainActor
    private static func showManualSettingsNotice() {
        PermissionNotice.show(text: String(localized: "Open System Settings → Privacy & Security → Accessibility."))
    }

    static func notifyStatusChanged() {
        NotificationCenter.default.post(name: .accessibilityPermissionChanged, object: nil)
    }

    // MARK: 권한 변경(특히 회수) 감지

    /// TCC 접근성 목록이 바뀔 때 macOS가 보내는 분산 알림. 회수를 감지하는 표준 경로다.
    private static let tccChangedNote = Notification.Name("com.apple.accessibility.api")

    /// 앱 시작 시 1회 — 권한 회수/재허용을 감지한다.
    /// 회수된 채 능동 이벤트 탭을 켜 두면 WindowServer가 응답 없는 탭에 입력을 붙들어
    /// 시스템 입력 전체가 멈출 수 있으므로, 회수 즉시 탭을 내리는 것이 목적이다.
    @MainActor
    static func startMonitoringChanges() {
        DistributedNotificationCenter.default().addObserver(forName: tccChangedNote, object: nil, queue: nil) { _ in
            // 토글 직후 tccd가 안정될 시간을 약간 두고, IPC는 전용 큐에서.
            // 0.3초 시점에 아직 이전 값이 보일 수 있어 한 번 더 확인한다.
            refreshAsync(afterDelay: 0.3)
            refreshAsync(afterDelay: 1.5)
        }
    }

    /// 신뢰 상태를 백그라운드에서 다시 읽고, 바뀌었으면 메인에서 전환 처리를 한다.
    /// 이벤트 탭 콜백처럼 IPC가 금지된 곳에서도 안전하게 부를 수 있다.
    static func refreshAsync(afterDelay delay: TimeInterval = 0) {
        requestQueue.asyncAfter(deadline: .now() + delay) {
            let granted = AXIsProcessTrusted()
            cacheLock.lock()
            let changed = granted != cachedGranted
            cachedGranted = granted
            cacheLock.unlock()
            if changed { glog("접근성 권한 변경 감지 → granted=\(granted)") }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { reconcile(granted: granted, changed: changed) }
            }
        }
    }

    /// 신뢰 상태와 **실제 탭 상태**를 맞춘다. 캐시 값의 변화만 보면 다른 경로(메뉴 열기 등)가
    /// 캐시를 먼저 갱신했을 때 회수 처리를 놓친다.
    @MainActor
    private static func reconcile(granted: Bool, changed: Bool) {
        let tap = MouseEventTap.shared
        if granted {
            // 재허용 직후에는 TCC 반영 지연으로 탭 생성이 실패할 수 있다 → watcher 로 재시도.
            if !tap.isInstalled, !tap.start() {
                glog("권한 허용 상태에서 탭 설치 실패 → watcher로 재시도")
                NotificationCenter.default.post(name: .accessibilityPermissionWatchRequested, object: nil)
            }
        } else if tap.isInstalled {
            // 회수됨: 탭을 즉시 내리고 진행 중이던 모드를 모두 정리한다.
            glog("권한 회수 상태에서 남은 이벤트 탭 해제")
            tap.stop()
            GridSessionController.shared.cancel()
            WindowResizeController.shared.cancel()
            PermissionNotice.showDenied()
            // 재허용을 감지하면 watcher가 탭을 복구한다.
            NotificationCenter.default.post(name: .accessibilityPermissionWatchRequested, object: nil)
            notifyStatusChanged()
            return
        }
        if changed { notifyStatusChanged() }
    }
}

extension Notification.Name {
    /// 손쉬운 사용 권한 상태가 바뀌었거나 UI가 다시 확인해야 할 때.
    static let accessibilityPermissionChanged =
        Notification.Name("com.goldenrabbit.ohmygrid.accessibilityPermissionChanged")
    /// 사용자가 권한을 다시 요청함 → 허용 감지 watcher를 (재)시작해야 함.
    static let accessibilityPermissionWatchRequested =
        Notification.Name("com.goldenrabbit.ohmygrid.accessibilityPermissionWatchRequested")
}
