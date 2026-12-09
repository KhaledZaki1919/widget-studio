import Foundation
import Testing
@testable import WidgetKitCore

/// Same cases as MoonPhaseTest.kt (ADR-034).
struct MoonPhaseTests {
    static func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso) ?? .distantPast
    }

    @Test func knownPhases() {
        // Full moon 2024-01-25 17:54 UTC; new moon 2024-02-09 22:59 UTC; first quarter 2024-02-16 15:01 UTC.
        #expect(MoonPhase(date: Self.date("2024-01-25T18:00:00Z")).index == 4)
        #expect(MoonPhase(date: Self.date("2024-01-25T18:00:00Z")).illumination > 0.97)
        #expect(MoonPhase(date: Self.date("2024-02-09T23:00:00Z")).index == 0)
        #expect(MoonPhase(date: Self.date("2024-02-09T23:00:00Z")).illumination < 0.03)
        #expect(MoonPhase(date: Self.date("2024-02-16T15:00:00Z")).index == 2)
        #expect(MoonPhase(date: Self.date("2024-02-16T15:00:00Z")).symbol == "moonphase.first.quarter")
    }

    @Test func ageStaysInTheMonth() {
        for offset in stride(from: 0.0, to: 400 * 86_400, by: 86_400 * 3.7) {
            let age = MoonPhase(date: MoonPhase.reference.addingTimeInterval(offset)).age
            #expect(age >= 0 && age < MoonPhase.synodicMonth)
        }
        #expect(MoonPhase(date: MoonPhase.reference.addingTimeInterval(-86_400)).age > 28)
    }
}
