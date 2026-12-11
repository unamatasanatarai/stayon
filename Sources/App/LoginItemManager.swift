import Foundation
import ServiceManagement

public protocol LoginItemManaging: AnyObject {
    var isRegisteredAtLogin: Bool { get }
    func register() throws
    func unregister() throws
    /// Repairs an existing registration (e.g. after the app bundle moved).
    func refreshRegistration()
}

public extension LoginItemManaging {
    func refreshRegistration() {}
}

public final class SMAppServiceLoginItemManager: LoginItemManaging {
    private let fileManager: FileManager
    private let launchAgentURL: URL
    private let usesAppService: Bool

    /// - Parameters:
    ///   - launchAgentsDirectory: where the macOS 12 LaunchAgent lives (tests pass a temporary folder).
    ///   - usesAppService: register through SMAppService (macOS 13+) instead of a LaunchAgent.
    public init(
        fileManager: FileManager = .default,
        launchAgentsDirectory: URL? = nil,
        usesAppService: Bool = SMAppServiceLoginItemManager.isAppServiceAvailable
    ) {
        self.fileManager = fileManager
        let directory = launchAgentsDirectory
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        self.launchAgentURL = directory.appendingPathComponent("\(AppConfig.bundleIdentifier).plist")
        self.usesAppService = usesAppService
    }

    public static var isAppServiceAvailable: Bool {
        if #available(macOS 13.0, *) { return true }
        return false
    }

    public var isRegisteredAtLogin: Bool {
        // A LaunchAgent left over from running on macOS 12 still launches the app.
        return hasLaunchAgent || isAppServiceEnabled
    }

    public func register() throws {
        guard usesAppService, #available(macOS 13.0, *) else { return try writeLaunchAgent() }
        try registerAppService()
    }

    public func unregister() throws {
        if usesAppService, #available(macOS 13.0, *) {
            try unregisterAppService()
        }
        try removeLaunchAgent()
    }

    public func refreshRegistration() {
        guard !usesAppService, hasLaunchAgent else { return }
        do {
            try writeLaunchAgent()
        } catch {
            NSLog("Failed to refresh login LaunchAgent: %@", error.localizedDescription)
        }
    }

    // MARK: - macOS 13+

    private var isAppServiceEnabled: Bool {
        guard usesAppService, #available(macOS 13.0, *) else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    @available(macOS 13.0, *)
    private func registerAppService() throws {
        try SMAppService.mainApp.register()
        try removeLaunchAgent()
        // Registration is pending until the user allows it; send them there
        // rather than leaving the toggle silently unchecked.
        guard SMAppService.mainApp.status == .requiresApproval else { return }
        SMAppService.openSystemSettingsLoginItems()
    }

    @available(macOS 13.0, *)
    private func unregisterAppService() throws {
        guard SMAppService.mainApp.status != .notRegistered else { return }
        try SMAppService.mainApp.unregister()
    }

    // MARK: - macOS 12 fallback

    // SMLoginItemSetEnabled only works with an embedded helper bundle, so on
    // macOS 12 we install a per-user LaunchAgent that opens the app at login.
    private var hasLaunchAgent: Bool {
        fileManager.fileExists(atPath: launchAgentURL.path)
    }

    private func writeLaunchAgent() throws {
        let plist: [String: Any] = [
            "Label": AppConfig.bundleIdentifier,
            "ProgramArguments": ["/usr/bin/open", Bundle.main.bundlePath],
            "RunAtLoad": true,
            "ProcessType": "Interactive"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        guard (try? Data(contentsOf: launchAgentURL)) != data else { return }
        try fileManager.createDirectory(
            at: launchAgentURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: launchAgentURL, options: .atomic)
    }

    private func removeLaunchAgent() throws {
        guard hasLaunchAgent else { return }
        try fileManager.removeItem(at: launchAgentURL)
    }
}
