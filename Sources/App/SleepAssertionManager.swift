import Foundation
import IOKit.pwr_mgt

public protocol SleepAssertionManaging: AnyObject {
    var isAssertionActive: Bool { get }
    func acquireAssertion(preventLogout: Bool)
    func releaseAssertion()
}

public final class ProcessInfoSleepAssertionManager: SleepAssertionManaging {
    private var activityToken: NSObjectProtocol?
    private var userActivityAssertionID: IOPMAssertionID = 0
    private var heartbeatTimer: DispatchSourceTimer?
    private let heartbeatQueue = DispatchQueue(label: "com.stayon.heartbeat", qos: .utility)
    private let heartbeatInterval: TimeInterval
    private var heartbeats = 0
    private var currentPreventLogout: Bool = false
    private let lock = NSLock()

    /// - Parameter heartbeatInterval: how often user activity is declared while logout is prevented.
    public init(heartbeatInterval: TimeInterval = 30.0) {
        self.heartbeatInterval = heartbeatInterval
    }

    deinit {
        releaseAssertion()
    }

    public var isAssertionActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activityToken != nil
    }

    /// User activity declarations made so far, the first one included.
    public var heartbeatCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return heartbeats
    }

    public func acquireAssertion(preventLogout: Bool = true) {
        lock.lock()
        defer { lock.unlock() }
        guard activityToken == nil || currentPreventLogout != preventLogout else { return }
        // Not active, or the configuration changed: start over with the new one.
        internalReleaseAssertion()
        currentPreventLogout = preventLogout
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: Self.activityOptions(preventLogout: preventLogout),
            reason: "StayOn preventing idle sleep"
        )
        if preventLogout {
            internalStartHeartbeat()
        }
    }

    /// Preventing logout also keeps the display awake.
    static func activityOptions(preventLogout: Bool) -> ProcessInfo.ActivityOptions {
        return preventLogout ? [.idleSystemSleepDisabled, .idleDisplaySleepDisabled] : .idleSystemSleepDisabled
    }

    public func releaseAssertion() {
        lock.lock()
        internalReleaseAssertion()
        lock.unlock()
    }

    // Must be called with lock held
    private func internalReleaseAssertion() {
        internalStopHeartbeat()
        if userActivityAssertionID != 0 {
            IOPMAssertionRelease(userActivityAssertionID)
            userActivityAssertionID = 0
        }
        activityToken.map(ProcessInfo.processInfo.endActivity)
        activityToken = nil
    }

    // Must be called with lock held
    private func internalStartHeartbeat() {
        internalStopHeartbeat()
        internalDeclareUserActivity()

        let timer = DispatchSource.makeTimerSource(queue: heartbeatQueue)
        timer.schedule(deadline: .now() + heartbeatInterval, repeating: heartbeatInterval)
        timer.setEventHandler { [weak self, weak timer] in
            self?.performHeartbeat(from: timer)
        }
        timer.resume()
        heartbeatTimer = timer
    }

    // Must be called with lock held
    private func internalStopHeartbeat() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
    }

    /// A tick from a timer that has since been stopped or replaced is ignored.
    private func performHeartbeat(from timer: DispatchSourceTimer?) {
        lock.lock()
        defer { lock.unlock() }
        guard heartbeatTimer === timer else { return }
        internalDeclareUserActivity()
    }

    // Must be called with lock held
    private func internalDeclareUserActivity() {
        heartbeats += 1
        _ = IOPMAssertionDeclareUserActivity(
            "StayOn User Active Heartbeat" as CFString,
            kIOPMUserActiveLocal,
            &userActivityAssertionID
        )
    }
}


