import Foundation

public enum StayOnDuration: TimeInterval, CaseIterable, Equatable {
    case fiveMinutes = 300
    case tenMinutes = 600
    case fifteenMinutes = 900
    case thirtyMinutes = 1800
    case fortyFiveMinutes = 2700
    case oneHour = 3600
    case twoHours = 7200
    case fourHours = 14400

    public var title: String {
        let minutes = Int(rawValue / 60)
        guard minutes >= 60 else { return "Activate for \(minutes) minutes" }
        let hours = minutes / 60
        return hours == 1 ? "Activate for 1 hour" : "Activate for \(hours) hours"
    }
}
