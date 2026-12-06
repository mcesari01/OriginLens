import Foundation

public enum ByteFormatting {
    public static func string(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    public static func string(_ bytes: Int) -> String {
        string(Int64(bytes))
    }
}

public enum AgeFormatting {
    /// Whole days between two dates (never negative).
    public static func days(from date: Date, to now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(date) / 86_400))
    }

    /// "today", "yesterday", "12 days", "3 months", "2 years".
    public static func describe(from date: Date, to now: Date) -> String {
        let days = days(from: date, to: now)
        switch days {
        case 0: return L10n.string("age.today", "less than a day")
        case 1: return L10n.string("age.oneDay", "1 day")
        case 2..<60: return L10n.format("age.days", "%ld days", days)
        case 60..<730: return L10n.format("age.months", "%ld months", days / 30)
        default: return L10n.format("age.years", "%ld years", days / 365)
        }
    }
}

extension Date {
    /// Converts a stored `timeIntervalSinceReferenceDate` (0 = unknown) back to an optional date.
    public init?(storedInterval: Double) {
        guard storedInterval != 0 else { return nil }
        self = Date(timeIntervalSinceReferenceDate: storedInterval)
    }

    public var storedInterval: Double { timeIntervalSinceReferenceDate }
}
