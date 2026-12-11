import Cocoa

// CRAP-driven tests for: StatusBarIcon.swift, StatusBarController.swift, LoginItemManager.swift, SleepState.swift,
// SleepAssertionManager.swift, StayOnModel.swift (DispatchTimerScheduler), PreferencesManager.swift, AppDelegate.swift

final class MockLoginAppService: LoginAppService {
    var isEnabled = false
    var isRegistered = false
    var requiresApproval = false
    var approvalSettingsOpened = 0

    func register() throws {
        isRegistered = true
        isEnabled = !requiresApproval
    }

    func unregister() throws {
        isRegistered = false
        isEnabled = false
    }

    func openApprovalSettings() {
        approvalSettingsOpened += 1
    }
}

/// A count shared with notification blocks, which may run on any thread.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

@MainActor
private func spinMainRunLoop(_ seconds: TimeInterval = 0.05) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

@MainActor
private func mockModel(prefs: MockPreferencesManager = MockPreferencesManager(),
                       login: MockLoginItemManager = MockLoginItemManager()) -> StayOnModel {
    return StayOnModel(assertionManager: MockSleepAssertionManager(), preferences: prefs,
                       loginItemManager: login, timerScheduler: MockTimerScheduler())
}
public enum CrapTests {
    @MainActor
    public static func run(testRunner: @MainActor (String, @MainActor () throws -> Void) -> Void) {
        testRunner("Status bar icons render, and each state draws differently") {
            func pixels(_ image: NSImage) -> Data {
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 36, pixelsHigh: 36, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                )!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                image.draw(in: NSRect(x: 0, y: 0, width: 36, height: 36))
                NSGraphicsContext.restoreGraphicsState()
                return Data(bytes: rep.bitmapData!, count: rep.bytesPerRow * rep.pixelsHigh)
            }
            for dark in [false, true] {
                let off = pixels(StatusBarIcon.image(isActive: false, isDark: dark))
                let onLogout = pixels(StatusBarIcon.image(isActive: true, allowsLogout: true, isDark: dark))
                let onNoLogout = pixels(StatusBarIcon.image(isActive: true, allowsLogout: false, isDark: dark))
                try expect(off != onLogout && onLogout != onNoLogout && off != onNoLogout,
                           "Off, on (logout allowed) and on (logout prevented) must look different")
            }
            let template = StatusBarIcon.image(isActive: true)
            try expect(template.isTemplate, "Without an explicit appearance the icon is a template image")
            try expect(pixels(StatusBarIcon.checkedCheckboxImage) != pixels(StatusBarIcon.uncheckedCheckboxImage))
        }

        testRunner("Right-click and control-click open the menu; a plain left click does not") {
            func mouse(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                   windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            try expect(!StatusBarController.opensContextMenu(nil))
            try expect(!StatusBarController.opensContextMenu(mouse(.leftMouseUp)))
            try expect(StatusBarController.opensContextMenu(mouse(.rightMouseUp)))
            try expect(StatusBarController.opensContextMenu(mouse(.leftMouseUp, .control)))
        }

        testRunner("Status bar left click rotates the state and the icon follows") {
            let prefs = MockPreferencesManager(preventLogout: true)
            let model = StayOnModel(assertionManager: MockSleepAssertionManager(), preferences: prefs,
                                    loginItemManager: MockLoginItemManager())
            let controller = StatusBarController(model: model)
            let button = controller.currentStatusItem!.button!

            controller.statusBarButtonClicked(button)
            try expect(model.state == .activeIndefinite && !prefs.preventLogout)
            controller.statusBarButtonClicked(button)
            try expect(model.state == .activeIndefinite && prefs.preventLogout)
            controller.statusBarButtonClicked(button)
            try expect(model.state == .inactive)
            try expect(button.image != nil)
            controller.teardown()
        }

        testRunner("System time change on the controller expires a passed timer") {
            let model = StayOnModel(assertionManager: MockSleepAssertionManager(),
                                    preferences: MockPreferencesManager(),
                                    loginItemManager: MockLoginItemManager(),
                                    timerScheduler: MockTimerScheduler())
            let controller = StatusBarController(model: model)
            model.activateTimed(seconds: 60, from: Date().addingTimeInterval(-120))

            controller.handleSystemTimeChange()

            try expect(model.state == .inactive)
            try expect(controller.statusMenuItem.title == "Inactive")
            controller.teardown()
        }

        testRunner("Timed status text covers every remaining-time range") {
            let now = Date()
            func text(_ seconds: TimeInterval) -> String {
                SleepState.activeTimed(deadline: now.addingTimeInterval(seconds)).statusText(at: now)
            }
            try expect(text(0) == "Inactive")
            try expect(text(30) == "Active \u{2014} Less than 1 minute left")
            try expect(text(60) == "Active \u{2014} 1 minute left")
            try expect(text(61) == "Active \u{2014} 2 minutes left")
        }

        testRunner("LaunchAgent login item registers, refreshes and unregisters (macOS 12 path)") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("stayon-tests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let plist = dir.appendingPathComponent("\(AppConfig.bundleIdentifier).plist")
            let manager = SMAppServiceLoginItemManager(launchAgentsDirectory: dir, appService: nil)

            try expect(!manager.isRegisteredAtLogin)
            manager.refreshRegistration()
            try expect(!manager.isRegisteredAtLogin, "Refresh must not create a registration")

            try manager.register()
            try expect(manager.isRegisteredAtLogin)
            try manager.register()
            try expect(manager.isRegisteredAtLogin, "Registering twice keeps the agent")

            try Data("stale".utf8).write(to: plist)
            manager.refreshRegistration()
            let refreshed = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
            try expect((refreshed as? [String: Any])?["Label"] as? String == AppConfig.bundleIdentifier,
                       "Refresh must rewrite a stale LaunchAgent")

            try manager.unregister()
            try expect(!manager.isRegisteredAtLogin)
            try manager.unregister()
            try expect(!manager.isRegisteredAtLogin, "Unregistering twice is harmless")
        }

        testRunner("LaunchAgent refresh logs instead of throwing when the folder is not writable") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("stayon-tests-\(UUID().uuidString)", isDirectory: true)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
                try? FileManager.default.removeItem(at: dir)
            }
            let manager = SMAppServiceLoginItemManager(launchAgentsDirectory: dir, appService: nil)
            try manager.register()
            let plist = dir.appendingPathComponent("\(AppConfig.bundleIdentifier).plist")
            try Data("stale".utf8).write(to: plist)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)

            manager.refreshRegistration()

            try expect(manager.isRegisteredAtLogin)
        }

        testRunner("Heartbeat declares user activity while logout is prevented, and stops on release") {
            let manager = ProcessInfoSleepAssertionManager(heartbeatInterval: 0.02)
            manager.acquireAssertion(preventLogout: false)
            try expect(manager.heartbeatCount == 0, "No heartbeat while logout is allowed")

            manager.acquireAssertion(preventLogout: true)
            try expect(manager.heartbeatCount == 1, "Activity is declared at once")
            Thread.sleep(forTimeInterval: 0.15)
            try expect(manager.heartbeatCount >= 3, "Activity is declared on every tick")

            manager.releaseAssertion()
            let stopped = manager.heartbeatCount
            Thread.sleep(forTimeInterval: 0.08)
            try expect(manager.heartbeatCount == stopped, "No heartbeat after release")
        }

        testRunner("Preventing logout keeps the display awake too") {
            let full = ProcessInfoSleepAssertionManager.activityOptions(preventLogout: true)
            let sleepOnly = ProcessInfoSleepAssertionManager.activityOptions(preventLogout: false)
            try expect(full.contains(.idleDisplaySleepDisabled) && full.contains(.idleSystemSleepDisabled))
            try expect(!sleepOnly.contains(.idleDisplaySleepDisabled) && sleepOnly.contains(.idleSystemSleepDisabled))
        }

        testRunner("DispatchTimerScheduler fires scheduled actions and skips cancelled ones") {
            let scheduler = DispatchTimerScheduler()
            var fired = false
            var cancelledFired = false
            _ = scheduler.schedule(after: 0.01) { fired = true }
            scheduler.cancel(scheduler.schedule(after: 0.01) { cancelledFired = true })
            scheduler.cancel(NSObject())

            spinMainRunLoop(0.1)

            try expect(fired)
            try expect(!cancelledFired)
        }

        testRunner("UserDefaults preferences default to preventing logout and persist changes") {
            let suite = "stayon-tests-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let prefs = UserDefaultsPreferencesManager(defaults: defaults)

            try expect(prefs.preventLogout && !prefs.activateOnLaunch)
            prefs.preventLogout = false
            prefs.activateOnLaunch = true
            let reloaded = UserDefaultsPreferencesManager(defaults: defaults)
            try expect(!reloaded.preventLogout && reloaded.activateOnLaunch)
        }

        testRunner("App service login item registers, asks for approval and replaces a LaunchAgent") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("stayon-tests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let legacy = SMAppServiceLoginItemManager(launchAgentsDirectory: dir, appService: nil)
            try legacy.register()

            let service = MockLoginAppService()
            let manager = SMAppServiceLoginItemManager(launchAgentsDirectory: dir, appService: service)
            try expect(manager.isRegisteredAtLogin, "A leftover LaunchAgent still counts")

            service.requiresApproval = true
            try manager.register()
            try expect(service.approvalSettingsOpened == 1, "Pending approval opens System Settings")
            try expect(!manager.isRegisteredAtLogin, "LaunchAgent removed; service waits for approval")

            service.requiresApproval = false
            try manager.register()
            try expect(manager.isRegisteredAtLogin && service.approvalSettingsOpened == 1)

            try legacy.register()
            manager.refreshRegistration()
            try manager.unregister()
            try expect(!manager.isRegisteredAtLogin, "Unregister removes the service and the LaunchAgent")
            try manager.unregister()
            try expect(!service.isRegistered)
        }

        testRunner("Menu refresh timer runs only while the menu is open") {
            let controller = StatusBarController(model: mockModel())
            controller.menuWillOpen(controller.currentMenu)
            try expect(controller.isMenuTimerRunning)
            controller.menuDidClose(controller.currentMenu)
            try expect(!controller.isMenuTimerRunning)
            controller.teardown()
        }

        testRunner("Menu items act on the model") {
            let prefs = MockPreferencesManager(activateOnLaunch: false, preventLogout: true)
            let login = MockLoginItemManager()
            let model = mockModel(prefs: prefs, login: login)
            let controller = StatusBarController(model: model)
            let menu = controller.currentMenu

            menu.performActionForItem(at: menu.index(of: controller.durationMenuItems[0]))
            try expect(isTimed(model.state))
            menu.performActionForItem(at: menu.index(of: controller.startAtLoginMenuItem))
            try expect(login.isRegisteredAtLogin && controller.startAtLoginMenuItem.state == .on)
            menu.performActionForItem(at: menu.index(of: controller.activateOnLaunchMenuItem))
            try expect(prefs.activateOnLaunch && controller.activateOnLaunchMenuItem.state == .on)
            menu.performActionForItem(at: menu.index(of: controller.preventLogoutMenuItem))
            try expect(!prefs.preventLogout && controller.preventLogoutMenuItem.state == .off)
            controller.teardown()
        }

        testRunner("Clock change and theme notifications refresh the controller") {
            let model = mockModel()
            let controller = StatusBarController(model: model)
            model.activateTimed(seconds: 60, from: Date().addingTimeInterval(-120))

            NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
            spinMainRunLoop()

            try expect(model.state == .inactive, "A clock change expires a passed timer")

            model.activateTimed(seconds: 60, from: Date().addingTimeInterval(-120))
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            spinMainRunLoop()

            try expect(model.state == .inactive, "Waking from sleep expires a passed timer")
            controller.teardown()
        }

        testRunner("A released controller stops observing without a teardown") {
            weak var released: StatusBarController?
            autoreleasepool {
                let controller = StatusBarController(model: mockModel())
                released = controller
            }
            try expect(released == nil)
        }

        testRunner("App delegate starts the status item on launch and releases everything on quit") {
            let model = mockModel(prefs: MockPreferencesManager(activateOnLaunch: true))
            let delegate = AppDelegate(model: model)

            delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
            try expect(delegate.statusBarController?.currentStatusItem != nil)
            try expect(model.state == .activeIndefinite, "Activate on Launch turns StayOn on")

            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            try expect(model.state == .inactive)
            try expect(delegate.statusBarController?.currentStatusItem == nil)
        }

        testRunner("Quit releases the assertion, removes the status item and ends the app") {
            let model = mockModel()
            var terminated = 0
            let controller = StatusBarController(model: model, terminate: { terminated += 1 })
            model.activateIndefinitely()

            controller.quitMenuItem.menu?.performActionForItem(at: controller.currentMenu.index(of: controller.quitMenuItem))

            try expect(model.state == .inactive)
            try expect(controller.currentStatusItem == nil)
            try expect(terminated == 1)
        }

        testRunner("Open menu refreshes its status line on every timer tick") {
            let model = mockModel()
            let controller = StatusBarController(model: model, menuRefreshInterval: 0.01)
            controller.menuWillOpen(controller.currentMenu)
            controller.statusMenuItem.title = "stale"

            spinMainRunLoop(0.1)

            try expect(controller.statusMenuItem.title == "Inactive")
            controller.menuDidClose(controller.currentMenu)
            controller.teardown()
        }

        testRunner("Right-click menu opens from the status item and closes cleanly") {
            let controller = StatusBarController(model: mockModel())
            let menu = controller.currentMenu
            let began = Counter()
            let ended = Counter()
            let center = NotificationCenter.default
            let beginToken = center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: menu, queue: nil) { _ in
                began.increment()
            }
            let endToken = center.addObserver(forName: NSMenu.didEndTrackingNotification, object: menu, queue: nil) { _ in
                ended.increment()
            }
            // Outside a running app the menu closes as soon as it opens; this closes it otherwise.
            let closer = Timer(timeInterval: 0.2, repeats: false) { _ in menu.cancelTracking() }
            RunLoop.main.add(closer, forMode: .common)

            controller.openContextMenu()
            closer.invalidate()
            center.removeObserver(beginToken)
            center.removeObserver(endToken)

            try expect(began.value == 1 && ended.value == 1, "The menu opened once and closed")
            try expect(!controller.isMenuTimerRunning, "Closing the menu stops the refresh timer")
            try expect(controller.currentStatusItem?.menu == nil, "Left click must not open the menu afterwards")
            controller.teardown()
        }

        testRunner("Appearance change redraws the status icon") {
            let controller = StatusBarController(model: mockModel())
            let button = controller.currentStatusItem!.button!
            let before = button.image
            let saved = NSApp.appearance

            NSApp.appearance = NSAppearance(named: .darkAqua)
            spinMainRunLoop()
            let changed = button.image !== before
            NSApp.appearance = saved
            controller.teardown()

            try expect(changed, "A new icon is drawn for the new appearance")
        }

        testRunner("State changes made off the main thread reach the status item") {
            let model = mockModel()
            let controller = StatusBarController(model: model)
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                model.activateIndefinitely()
                done.signal()
            }
            done.wait()
            spinMainRunLoop()

            try expect(controller.statusMenuItem.title == "Active")
            controller.teardown()
        }

        testRunner("The icon refuses to draw without a graphics context") {
            let image = StatusBarIcon.image(isActive: true, isDark: false)
            let rep = image.representations.first as? NSCustomImageRep
            try expect(rep?.drawingHandler?(NSRect(origin: .zero, size: StatusBarIcon.iconSize)) == false)
        }

        testRunner("macOS 13+ login service reports the status of this process") {
            // Read-only: registering would add the test binary to the user's login items.
            guard #available(macOS 13.0, *) else { return }
            let service = MainAppLoginService()
            try expect(!(service.isEnabled && service.requiresApproval), "A login item cannot be enabled and pending")
            _ = service.isRegistered
        }
    }
}
