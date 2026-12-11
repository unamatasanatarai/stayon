import Cocoa

// CRAP-driven tests for: StatusBarIcon.swift, StatusBarController.swift, LoginItemManager.swift, SleepState.swift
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
            let manager = SMAppServiceLoginItemManager(launchAgentsDirectory: dir, usesAppService: false)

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
            let manager = SMAppServiceLoginItemManager(launchAgentsDirectory: dir, usesAppService: false)
            try manager.register()
            let plist = dir.appendingPathComponent("\(AppConfig.bundleIdentifier).plist")
            try Data("stale".utf8).write(to: plist)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)

            manager.refreshRegistration()

            try expect(manager.isRegisteredAtLogin)
        }
    }
}
