import Foundation

public enum SleepState: Equatable {
    case inactive
    case activeIndefinite
    case activeTimed(deadline: Date)

    public var isActive: Bool {
        switch self {
        case .inactive:
            return false
        case .activeIndefinite, .activeTimed:
            return true
        }
    }

    public func statusText(at date: Date = Date()) -> String {
        switch self {
        case .inactive:
            return "Inactive"
        case .activeIndefinite:
            return "Active"
        case .activeTimed(let deadline):
            return Self.timedStatusText(remaining: deadline.timeIntervalSince(date))
        }
    }

    private static func timedStatusText(remaining: TimeInterval) -> String {
        if remaining <= 0 {
            return "Inactive"
        }
        if remaining < 60 {
            return "Active \u{2014} Less than 1 minute left"
        }
        let minutes = Int(ceil(remaining / 60.0))
        return minutes == 1 ? "Active \u{2014} 1 minute left" : "Active \u{2014} \(minutes) minutes left"
    }
}
