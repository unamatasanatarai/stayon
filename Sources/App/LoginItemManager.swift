import Foundation
import ServiceManagement

public protocol LoginItemManaging: AnyObject {
    var isRegisteredAtLogin: Bool { get }
    func register() throws
    func unregister() throws
    /// Repairs an existing registration (e.g. after the app bundle moved).
    func refreshRegistration()
}

/// The macOS 13+ login item service, behind a protocol so tests can stand in for it.
public protocol LoginAppService {
    var isEnabled: Bool { get }
    var isRegistered: Bool { get }
    var requiresApproval: Bool { get }
    func register() throws
    func unregister() throws
    func openApprovalSettings()
}

@available(macOS 13.0, *)
public struct MainAppLoginService: LoginAppService {
    public init() {}
    public var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    public var isRegistered: Bool { SMAppService.mainApp.status != .notRegistered }
    public var requiresApproval: Bool { SMAppService.mainApp.status == .requiresApproval }
    public func register() throws { try SMAppService.mainApp.register() }
    public func unregister() throws { try SMAppService.mainApp.unregister() }
    public func openApprovalSettings() { SMAppService.openSystemSettingsLoginItems() }
}

public final class SMAppServiceLoginItemManager: LoginItemManaging {
    private let fileManager: FileManager
    private let launchAgentURL: URL
    private let appService: LoginAppService?

    /// - Parameters:
    ///   - launchAgentsDirectory: where the macOS 12 LaunchAgent lives (tests pass a temporary folder).
    ///   - appService: the macOS 13+ login item service; nil on macOS 12, which uses a LaunchAgent instead.
    public init(
        fileManager: FileManager = .default,
        launchAgentsDirectory: URL? = nil,
        appService: LoginAppService? = SMAppServiceLoginItemManager.systemAppService()
    ) {
        self.fileManager = fileManager
        let directory = launchAgentsDirectory
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        self.launchAgentURL = directory.appendingPathComponent("\(AppConfig.bundleIdentifier).plist")
        self.appService = appService
    }

    public static func systemAppService() -> LoginAppService? {
        guard #available(macOS 13.0, *) else { return nil }
        return MainAppLoginService()
    }

    public var isRegisteredAtLogin: Bool {
        // A LaunchAgent left over from running on macOS 12 still launches the app.
        return hasLaunchAgent || appService?.isEnabled == true
    }

    public func register() throws {
        guard let appService = appService else { return try writeLaunchAgent() }
        try appService.register()
        try removeLaunchAgent()
        // Registration is pending until the user allows it; send them there
        // rather than leaving the toggle silently unchecked.
        if appService.requiresApproval {
            appService.openApprovalSettings()
        }
    }

    public func unregister() throws {
        if appService?.isRegistered == true {
            try appService?.unregister()
        }
        try removeLaunchAgent()
    }

    public func refreshRegistration() {
        guard appService == nil, hasLaunchAgent else { return }
        do {
            try writeLaunchAgent()
        } catch {
            NSLog("Failed to refresh login LaunchAgent: %@", error.localizedDescription)
        }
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
