import Foundation

/// One instant read in one time zone (ADR-059). Days are whole numbers since 1970-01-01, so "yesterday" is a
/// subtraction: no month end, leap day or daylight-saving hour can shift it. Twin of `StateClock` in Kotlin.
public struct StateClock: Sendable, Equatable {
    /// Seconds since 1970.
    public let now: Double
    /// The local calendar day.
    public let today: Int
    let zone: TimeZone

    public init(_ date: Date, zone: TimeZone) {
        now = date.timeIntervalSince1970
        self.zone = zone
        today = Self.day(of: date, zone: zone)
    }

    static func day(of date: Date, zone: TimeZone) -> Int {
        Int(((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86_400).rounded(.down))
    }

    /// 0 = Sunday … 6 = Saturday.
    static func weekday(_ day: Int) -> Int { ((day + 4) % 7 + 7) % 7 }

    /// `yyyy-MM-dd`, the form days are saved in.
    static func text(_ day: Int) -> String {
        let (year, month, dayOfMonth) = civil(day)
        func pad(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(width - digits.count, 0)) + digits
        }
        return "\(pad(year, 4))-\(pad(month, 2))-\(pad(dayOfMonth, 2))"
    }

    static func number(_ text: String) -> Int? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let year = parts[1] <= 2 ? parts[0] - 1 : parts[0]
        let era = (year >= 0 ? year : year - 399) / 400
        let yearOfEra = year - era * 400
        let dayOfYear = (153 * (parts[1] + (parts[1] > 2 ? -3 : 9)) + 2) / 5 + parts[2] - 1
        return era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }

    /// (year, month, day of month) of a day number.
    static func civil(_ day: Int) -> (year: Int, month: Int, day: Int) {
        let shifted = day + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, dayOfYear - (153 * monthIndex + 2) / 5 + 1)
    }

    /// The first day of the period `day` is in; nil for values that never start again.
    static func periodStart(_ day: Int, of variable: StateVariable) -> Int? {
        switch variable.reset {
        case .never: return nil
        case .daily: return day
        case .weekly: return weekStart(day, variable.firstWeekday)
        case .monthly: return day - civil(day).day + 1
        case .custom:
            let length = max(variable.every ?? 1, 1)
            return Int((Double(day) / Double(length)).rounded(.down)) * length
        }
    }

    static func weekStart(_ day: Int, _ first: Int) -> Int { day - (weekday(day) - first + 7) % 7 }

    /// The instant a local day begins (01:00 on the days Cairo's clocks jump at midnight).
    func start(of day: Int) -> Double {
        let utc = Double(day) * 86_400
        // The offset right after midnight decides; one correction covers a change at midnight itself.
        var offset = Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: utc - Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: utc))))))
        if Self.day(of: Date(timeIntervalSince1970: utc - offset), zone: zone) < day { offset = Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: utc - offset))) }
        return utc - offset
    }
}
