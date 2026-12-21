import Foundation

/// A calendar date with no time and no zone (specs.md section 4).
///
/// Stored as a count of days since 1970-01-01, so arithmetic never crosses a
/// daylight-saving boundary and a 00:30 check-off cannot land on the wrong day.
/// `Date` is converted once, on the way in.
public struct LocalDay: Hashable, Comparable, Codable, Sendable {
    public let number: Int

    public init(number: Int) {
        self.number = number
    }

    /// The local date of an instant, in the given zone.
    public init(_ date: Date, in timeZone: TimeZone = .current) {
        let parts = Self.calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    public init(year: Int, month: Int, day: Int) {
        let noon = DateComponents(year: year, month: month, day: day, hour: 12)
        let date = Self.calendar(Self.utc).date(from: noon)!
        number = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    public static func today(in timeZone: TimeZone = .current) -> LocalDay {
        LocalDay(Date(), in: timeZone)
    }

    /// 1 = Monday ... 7 = Sunday (D2). `Calendar.weekday` is 1 = Sunday and must
    /// not be used directly.
    public var isoWeekday: Int {
        // 1970-01-01 was a Thursday, ISO weekday 4.
        let shifted = (number + 3) % 7
        return (shifted < 0 ? shifted + 7 : shifted) + 1
    }

    public var startOfWeek: LocalDay { self - (isoWeekday - 1) }

    /// Year, month and day in the Gregorian calendar.
    public var components: DateComponents {
        let date = Date(timeIntervalSince1970: Double(number) * 86_400 + 43_200)
        return Self.calendar(Self.utc).dateComponents([.year, .month, .day], from: date)
    }

    /// Noon on this day, for formatting and date pickers. Noon because midnight
    /// does not exist on some daylight-saving days.
    public func date(in timeZone: TimeZone = .current) -> Date {
        var parts = components
        parts.hour = 12
        return Self.calendar(timeZone).date(from: parts)!
    }

    public static func < (a: LocalDay, b: LocalDay) -> Bool { a.number < b.number }
    public static func + (day: LocalDay, days: Int) -> LocalDay { LocalDay(number: day.number + days) }
    public static func - (day: LocalDay, days: Int) -> LocalDay { LocalDay(number: day.number - days) }
    public static func - (a: LocalDay, b: LocalDay) -> Int { a.number - b.number }

    private static let utc = TimeZone(secondsFromGMT: 0)!

    /// Always Gregorian: the device calendar may be Buddhist or Japanese, whose
    /// year numbers are different.
    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}
