import Cocoa

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public private(set) var statusBarController: StatusBarController?
    public let model: StayOnModel

    public init(model: StayOnModel = StayOnModel()) {
        self.model = model
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusBarController = StatusBarController(model: model)
        model.handleLaunch()
        NSLog("%@ started successfully.", AppConfig.appName)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        model.handleQuit()
        statusBarController?.teardown()
    }
}
