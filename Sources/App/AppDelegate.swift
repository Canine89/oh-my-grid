import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var permissionTimer: Timer?
    private var permissionWatchDeadline: Date?
    /// 거부/미허용 상태에서 무한정 폴링하지 않도록 상한(초).
    private let permissionWatchMaxDuration: TimeInterval = 300

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        #if DEBUG
        if ProcessInfo.processInfo.environment["OH_MY_GRID_CAT_PREVIEW_ONLY"] == "1" {
            CatCompanion.loadSpritesIfNeeded()
            CatPreviewWindowController.shared.show()
            return
        }
        #endif
        menuBar = MenuBarController()
        // Decode the cat atlas at startup, never in the input event callback.
        CatCompanion.loadSpritesIfNeeded()
        _ = PawCursorController.shared
        NotificationCenter.default.addObserver(forName: .appLanguageChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setupMainMenu() }
        }

        // 맨 앞 앱 추적 시작(예외 목록 판정용).
        ActiveAppMonitor.shared.start()

        // 권한 회수/재허용 감지 — 회수된 채 남은 능동 탭이 시스템 입력을 멈추지 않게 즉시 내린다.
        AccessibilityPermission.startMonitoringChanges()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePermissionWatchRequested),
            name: .accessibilityPermissionWatchRequested,
            object: nil
        )

        glog("Startup accessibilityTrusted=\(AccessibilityPermission.isGranted), gridEnabled=\(Settings.shared.enabled), keyboardEnabled=\(Settings.shared.keyboardSnapEnabled)")
        // 손쉬운 사용(접근성) 권한 확인 → 이벤트 탭 시작.
        // 권한이 없으면 최초 실행에서만 prompt를 띄우고, 허용되는 즉시 이벤트 탭
        // 설치를 재시도한다. 매 실행마다 prompt를 요청하면 macOS의 TCC 반영이 늦을
        // 때 같은 안내가 반복될 수 있다.
        if AccessibilityPermission.isGranted {
            if !MouseEventTap.shared.start() {
                // AXIsProcessTrusted는 true인데 탭 생성이 실패하는 TCC 반영 지연
                // (업데이트/재서명 직후)에서는 watcher가 성공할 때까지 재시도한다.
                glog("권한 허용 상태에서 이벤트 탭 설치 실패 → watcher로 재시도")
                startPermissionWatcher()
            }
        } else {
            let isFirstRequest = !AccessibilityPermission.hasRequestedBefore
            AccessibilityPermission.requestOnce()
            if !isFirstRequest {
                // 재실행인데 여전히 권한이 없으면 시스템 prompt는 다시 뜨지 않는다.
                // 메뉴바 앱이라 조용히 죽은 것처럼 보이지 않도록 복구 방법을 안내한다.
                PermissionNotice.showDenied()
            }
            startPermissionWatcher()
        }

        // Sparkle 자동 업데이트 기동.
        _ = UpdaterController.shared

        // 첫 실행(또는 아직 가이드를 끝내지 않음) → 온보딩. 메뉴바 전용 앱이라 이게 없으면
        // 사용자는 앱이 켜졌는지도, 어떻게 쓰는지도 알 수 없다.
        if !Settings.shared.onboardingCompleted {
            OnboardingWindowController.shared.show()
        }

        #if DEBUG
        if ProcessInfo.processInfo.environment["OH_MY_GRID_CAT_PREVIEW"] == "1" {
            CatPreviewWindowController.shared.show()
        }
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBar?.openPreferences()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        GridSessionController.shared.cancel()
        permissionTimer?.invalidate()
        MouseEventTap.shared.stop()
        ActiveAppMonitor.shared.stop()
    }

    @objc private func handlePermissionWatchRequested() {
        MainActor.assumeIsolated {
            // 권한이 있어도 탭 설치가 실패할 수 있다(TCC 반영 지연) → 실패 시에도 watcher로 재시도.
            if AccessibilityPermission.isGranted, MouseEventTap.shared.start() { return }
            startPermissionWatcher()
        }
    }

    private func startPermissionWatcher() {
        permissionTimer?.invalidate()
        permissionWatchDeadline = Date().addingTimeInterval(permissionWatchMaxDuration)
        // 탭 설치 시도(tapCreate)는 WindowServer→tccd 권한 검사를 유발한다. 업데이트 직후처럼
        // tccd가 새 번들의 서명을 검증하느라 느린 동안 매초 두드리면 권한 처리 자체를 더 늦추므로
        // 실패가 반복되면 간격을 늘린다(1s → 2s → 4s → 8s, 최대 8s).
        var installBackoffTicks = 1
        var ticksUntilInstall = 0
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else {
                    timer.invalidate()
                    return
                }
                if let deadline = self.permissionWatchDeadline, Date() >= deadline {
                    glog("권한 대기 watcher 타임아웃 — 폴링 중지(메뉴에서 다시 요청 가능)")
                    timer.invalidate()
                    self.permissionTimer = nil
                    self.permissionWatchDeadline = nil
                    return
                }
                guard AccessibilityPermission.isGranted else {
                    installBackoffTicks = 1
                    ticksUntilInstall = 0
                    return
                }
                guard ticksUntilInstall <= 0 else {
                    ticksUntilInstall -= 1
                    return
                }
                if MouseEventTap.shared.start() {
                    glog("손쉬운 사용 권한 허용 감지 → 이벤트 탭 시작")
                    timer.invalidate()
                    self.permissionTimer = nil
                    self.permissionWatchDeadline = nil
                    AccessibilityPermission.notifyStatusChanged()
                } else {
                    installBackoffTicks = min(installBackoffTicks * 2, 8)
                    ticksUntilInstall = installBackoffTicks - 1
                }
            }
        }
        permissionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// 표준 Edit 메뉴(⌘C 등)를 둔다.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: String(localized: "Quit \(Brand.name)"),
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: String(localized: "Edit"))
        editMenu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    // 메뉴바 앱이므로 마지막 윈도우가 닫혀도 종료하지 않는다.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
