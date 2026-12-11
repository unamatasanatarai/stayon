import Cocoa

@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate {
    public let model: StayOnModel
    private var statusItem: NSStatusItem?
    private var contextMenu: NSMenu!
    private var menuUpdateTimer: Timer?

    // Menu items
    public private(set) var statusMenuItem: NSMenuItem!
    public private(set) var durationMenuItems: [NSMenuItem] = []
    public private(set) var startAtLoginMenuItem: NSMenuItem!
    public private(set) var activateOnLaunchMenuItem: NSMenuItem!
    public private(set) var preventLogoutMenuItem: NSMenuItem!
    public private(set) var quitMenuItem: NSMenuItem!

    private var appearanceObservation: NSKeyValueObservation?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private let menuRefreshInterval: TimeInterval
    private let terminate: @MainActor () -> Void

    /// - Parameters:
    ///   - menuRefreshInterval: how often the open menu refreshes its status line.
    ///   - terminate: ends the app after Quit (tests pass a stand-in).
    public init(
        model: StayOnModel = StayOnModel(),
        menuRefreshInterval: TimeInterval = 1.0,
        terminate: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }
    ) {
        self.model = model
        self.menuRefreshInterval = menuRefreshInterval
        self.terminate = terminate
        super.init()

        setupStatusItem()
        setupContextMenu()
        setupAppearanceAndSystemObservers()

        model.onStateChange = { [weak self] _ in
            if Thread.isMainThread {
                self?.updateIcon()
                self?.refreshStatusMenuItem()
            } else {
                DispatchQueue.main.async {
                    self?.updateIcon()
                    self?.refreshStatusMenuItem()
                }
            }
        }

        updateIcon()
    }

    // The status item leaves the menu bar when it is released; the KVO observation
    // invalidates itself when released.
    deinit {
        menuUpdateTimer?.invalidate()
        observers.forEach { $0.center.removeObserver($0.token) }
    }

    public func teardown() {
        stopMenuTimer()
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        observers.forEach { $0.center.removeObserver($0.token) }
        observers.removeAll()
        statusItem.map(NSStatusBar.system.removeStatusItem)
        statusItem = nil
    }

    public var currentMenu: NSMenu {
        return contextMenu
    }

    public var currentStatusItem: NSStatusItem? {
        return statusItem
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        guard let button = item.button else { return }

        button.target = self
        button.action = #selector(statusBarButtonClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "\(AppConfig.appName): \(model.statusText())"
        button.setAccessibilityElement(true)
        button.setAccessibilityLabel(AppConfig.appName)
        button.setAccessibilityValue(model.statusText())
    }

    private func setupContextMenu() {
        contextMenu = NSMenu()
        contextMenu.delegate = self
        contextMenu.autoenablesItems = false

        // 1. Dynamic status item (informational only per spec Section 4.1)
        statusMenuItem = NSMenuItem(
            title: model.statusText(),
            action: nil,
            keyEquivalent: ""
        )
        statusMenuItem.target = nil
        statusMenuItem.isEnabled = false
        contextMenu.addItem(statusMenuItem)

        contextMenu.addItem(NSMenuItem.separator())

        // 2. Duration shortcuts
        durationMenuItems = StayOnDuration.allCases.map { duration in
            let item = NSMenuItem(
                title: duration.title,
                action: #selector(durationSelected(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = Int(duration.rawValue)
            return item
        }
        for item in durationMenuItems {
            contextMenu.addItem(item)
        }

        contextMenu.addItem(NSMenuItem.separator())

        // 3. Start at Login
        startAtLoginMenuItem = NSMenuItem(
            title: "Start at Login",
            action: #selector(toggleStartAtLoginAction(_:)),
            keyEquivalent: ""
        )
        startAtLoginMenuItem.target = self
        startAtLoginMenuItem.onStateImage = StatusBarIcon.checkedCheckboxImage
        startAtLoginMenuItem.offStateImage = StatusBarIcon.uncheckedCheckboxImage
        contextMenu.addItem(startAtLoginMenuItem)

        // 4. Activate on Launch
        activateOnLaunchMenuItem = NSMenuItem(
            title: "Activate on Launch",
            action: #selector(toggleActivateOnLaunchAction(_:)),
            keyEquivalent: ""
        )
        activateOnLaunchMenuItem.target = self
        activateOnLaunchMenuItem.onStateImage = StatusBarIcon.checkedCheckboxImage
        activateOnLaunchMenuItem.offStateImage = StatusBarIcon.uncheckedCheckboxImage
        contextMenu.addItem(activateOnLaunchMenuItem)

        // 5. Prevent Logout
        preventLogoutMenuItem = NSMenuItem(
            title: "Prevent Logout",
            action: #selector(togglePreventLogoutAction(_:)),
            keyEquivalent: ""
        )
        preventLogoutMenuItem.target = self
        preventLogoutMenuItem.onStateImage = StatusBarIcon.checkedCheckboxImage
        preventLogoutMenuItem.offStateImage = StatusBarIcon.uncheckedCheckboxImage
        contextMenu.addItem(preventLogoutMenuItem)

        contextMenu.addItem(NSMenuItem.separator())

        // 6. Quit
        quitMenuItem = NSMenuItem(
            title: "Quit \(AppConfig.appName)",
            action: #selector(quitAction(_:)),
            keyEquivalent: "q"
        )
        quitMenuItem.keyEquivalentModifierMask = [.command]
        quitMenuItem.target = self
        contextMenu.addItem(quitMenuItem)

        updateMenuContent()
    }

    private func setupAppearanceAndSystemObservers() {
        // Follows the system Light/Dark switch, as NSApp has no appearance of its own.
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in
                self?.updateIcon()
            }
        }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) {
            $0.handleSystemTimeChange()
        }
        observe(NotificationCenter.default, NSNotification.Name.NSSystemClockDidChange) {
            $0.handleSystemTimeChange()
        }
    }

    private func observe(
        _ center: NotificationCenter,
        _ name: NSNotification.Name,
        handler: @escaping @MainActor (StatusBarController) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                handler(self)
            }
        }
        observers.append((center, token))
    }

    public func handleSystemTimeChange() {
        model.handleSystemTimeChange()
        updateIcon()
        updateMenuContent()
    }

    public func updateIcon() {
        guard let button = statusItem?.button else { return }
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        button.image = StatusBarIcon.image(
            isActive: model.state.isActive,
            allowsLogout: !model.isPreventLogoutEnabled,
            isDark: isDark
        )
        button.toolTip = "\(AppConfig.appName): \(model.statusText())"
        button.setAccessibilityValue(model.statusText())
    }

    public func updateMenuContent() {
        refreshStatusMenuItem()
        startAtLoginMenuItem.state = .checked(model.isStartAtLoginEnabled)
        activateOnLaunchMenuItem.state = .checked(model.isActivateOnLaunchEnabled)
        preventLogoutMenuItem.state = .checked(model.isPreventLogoutEnabled)
    }

    public func refreshStatusMenuItem() {
        statusMenuItem.title = model.statusText()
        if let button = statusItem?.button {
            button.toolTip = "\(AppConfig.appName): \(model.statusText())"
            button.setAccessibilityValue(model.statusText())
        }
    }

    @objc public func statusBarButtonClicked(_ sender: NSStatusBarButton) {
        if Self.opensContextMenu(NSApp.currentEvent) {
            openContextMenu()
        } else {
            model.toggleLeftClick()
        }
    }

    /// Right-click or control-click opens the menu; a plain left click rotates the state.
    public static func opensContextMenu(_ event: NSEvent?) -> Bool {
        return event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
    }

    public func openContextMenu() {
        updateMenuContent()
        statusItem?.menu = contextMenu
        statusItem?.button?.performClick(nil)
    }

    // MARK: - NSMenuDelegate

    public func menuWillOpen(_ menu: NSMenu) {
        updateMenuContent()
        startMenuTimer()
    }

    public func menuDidClose(_ menu: NSMenu) {
        stopMenuTimer()
        statusItem?.menu = nil
    }

    private func startMenuTimer() {
        stopMenuTimer()
        // .common includes the event-tracking mode the open menu runs in.
        let timer = Timer(timeInterval: menuRefreshInterval, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                self?.refreshStatusMenuItem()
            }
        }
        RunLoop.current.add(timer, forMode: .common)
        menuUpdateTimer = timer
    }

    /// Whether the open menu is refreshing its status line.
    public var isMenuTimerRunning: Bool {
        return menuUpdateTimer != nil
    }

    private func stopMenuTimer() {
        menuUpdateTimer?.invalidate()
        menuUpdateTimer = nil
    }

    // MARK: - Menu Actions

    @objc private func durationSelected(_ sender: NSMenuItem) {
        let seconds = TimeInterval(sender.tag)
        model.activateTimed(seconds: seconds)
    }

    @objc private func toggleStartAtLoginAction(_ sender: NSMenuItem) {
        let willEnable = (sender.state != .on)
        _ = model.setStartAtLogin(willEnable)
        updateMenuContent()
    }

    @objc private func toggleActivateOnLaunchAction(_ sender: NSMenuItem) {
        let willEnable = (sender.state != .on)
        model.setActivateOnLaunch(willEnable)
        updateMenuContent()
    }

    @objc private func togglePreventLogoutAction(_ sender: NSMenuItem) {
        let willEnable = (sender.state != .on)
        model.setPreventLogout(willEnable)
        updateMenuContent()
        updateIcon()
    }

    @objc private func quitAction(_ sender: NSMenuItem) {
        model.handleQuit()
        teardown()
        terminate()
    }
}

extension NSControl.StateValue {
    static func checked(_ isOn: Bool) -> NSControl.StateValue {
        return isOn ? .on : .off
    }
}
