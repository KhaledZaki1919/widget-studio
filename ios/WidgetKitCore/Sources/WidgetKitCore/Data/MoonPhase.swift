import Foundation

/// ADR-034: the moon's phase from the date alone (mean synodic month from a known new moon,
/// accurate to about half a day), so no data source or permission is needed. Twin of
/// `MoonPhase` in Kotlin; the tests share their cases.
public struct MoonPhase: Sendable, Equatable {
    /// 2000-01-06 18:14 UTC, a new moon.
    static let reference = Date(timeIntervalSince1970: 947_182_440)
    static let synodicMonth = 29.530588853

    /// Days since the last new moon, 0 ..< 29.53.
    public let age: Double

    public init(date: Date) {
        let days = date.timeIntervalSince(Self.reference) / 86_400
        let cycles = days / Self.synodicMonth
        age = (cycles - cycles.rounded(.down)) * Self.synodicMonth
    }

    /// Lit share of the disc, 0…1.
    public var illumination: Double {
        (1 - cos(2 * Double.pi * age / Self.synodicMonth)) / 2
    }

    /// One of eight phases, 0 = new … 4 = full … 7 = waning crescent.
    public var index: Int {
        Int((age / Self.synodicMonth * 8 + 0.5).rounded(.down)) % 8
    }

    public var symbol: String {
        ["moonphase.new.moon", "moonphase.waxing.crescent", "moonphase.first.quarter", "moonphase.waxing.gibbous",
         "moonphase.full.moon", "moonphase.waning.gibbous", "moonphase.last.quarter", "moonphase.waning.crescent"][index]
    }

    public var name: LocalizedText {
        [
            LocalizedText.localized(en: "New moon", ar: "محاق"),
            .localized(en: "Waxing crescent", ar: "هلال متزايد"),
            .localized(en: "First quarter", ar: "تربيع أول"),
            .localized(en: "Waxing gibbous", ar: "أحدب متزايد"),
            .localized(en: "Full moon", ar: "بدر"),
            .localized(en: "Waning gibbous", ar: "أحدب متناقص"),
            .localized(en: "Last quarter", ar: "تربيع ثانٍ"),
            .localized(en: "Waning crescent", ar: "هلال متناقص"),
        ][index]
    }
}
