import Foundation

/// Evaluated anti-clog reminder status derived from persisted app activity and CUPS completed jobs.
public struct AntiClogStatus: Sendable, Equatable {
    public let lastPrintDate: Date?
    public let daysSinceLastPrint: Int?
    public let intervalDays: Int
    public let reminderEnabled: Bool
    public let isOverdue: Bool
    public let sourceDescription: String

    public init(
        lastPrintDate: Date?,
        daysSinceLastPrint: Int?,
        intervalDays: Int,
        reminderEnabled: Bool,
        isOverdue: Bool,
        sourceDescription: String
    ) {
        self.lastPrintDate = lastPrintDate
        self.daysSinceLastPrint = daysSinceLastPrint
        self.intervalDays = intervalDays
        self.reminderEnabled = reminderEnabled
        self.isOverdue = isOverdue
        self.sourceDescription = sourceDescription
    }
}

/// Stores anti-clog reminder settings and last print timestamp in `UserDefaults`.
public final class MaintenanceScheduleStore: @unchecked Sendable {
    public static let allowedIntervals: [Int] = [3, 5, 7, 14]

    private enum Keys {
        static let enabled = "swiftepson.anticlog.enabled"
        static let intervalDays = "swiftepson.anticlog.intervalDays"
        static let lastPrintDate = "swiftepson.anticlog.lastPrintDate"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var reminderEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.enabled) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.enabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.enabled)
        }
    }

    public var reminderIntervalDays: Int {
        get {
            let stored = defaults.integer(forKey: Keys.intervalDays)
            return stored > 0 ? stored : 7
        }
        set {
            defaults.set(max(1, newValue), forKey: Keys.intervalDays)
        }
    }

    public var lastPrintDate: Date? {
        get {
            defaults.object(forKey: Keys.lastPrintDate) as? Date
        }
        set {
            defaults.set(newValue, forKey: Keys.lastPrintDate)
        }
    }

    public func recordPrintActivity(date: Date = Date()) {
        if let existing = lastPrintDate, existing > date {
            return
        }
        lastPrintDate = date
    }

    public func evaluateStatus(now: Date = Date(), completedJobDate: Date? = nil) -> AntiClogStatus {
        let localDate = lastPrintDate
        let latestDate: Date?
        let source: String

        switch (localDate, completedJobDate) {
        case let (l?, c?):
            if c >= l {
                latestDate = c
                source = "CUPS completed job history"
            } else {
                latestDate = l
                source = "SwiftEpson activity"
            }
        case let (l?, nil):
            latestDate = l
            source = "SwiftEpson activity"
        case let (nil, c?):
            latestDate = c
            source = "CUPS completed job history"
        case (nil, nil):
            latestDate = nil
            source = "No recorded print job yet"
        }

        let days: Int?
        if let latestDate {
            let seconds = max(0, now.timeIntervalSince(latestDate))
            days = Int(seconds / 86_400)
        } else {
            days = nil
        }

        let interval = reminderIntervalDays
        let enabled = reminderEnabled
        let overdue = enabled && (days.map { $0 >= interval } ?? false)

        return AntiClogStatus(
            lastPrintDate: latestDate,
            daysSinceLastPrint: days,
            intervalDays: interval,
            reminderEnabled: enabled,
            isOverdue: overdue,
            sourceDescription: source
        )
    }
}
