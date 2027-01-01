import Testing
@testable import WidgetKitCore

struct TimeWordsTests {
    /// What the system writes for the same countdown: iOS 27 first, then up to iOS 26, then texts that say nothing of days.
    @Test(arguments: [("2شهر 11 ي", "2شهر 11يوم"), ("3\u{00A0}ي 4 س", "3يوم 4 س"), ("١١\u{200F} ي", "١١يوم"), ("2شهر 11يوم", "2شهر 11يوم"),
                      ("5 يناير", "5 يناير"), ("2mo 11d", "2mo 11d"), ("--", "--")])
    func theArabicDayStaysAWord(_ text: String, _ shown: String) {
        #expect(TimeWords.wholeDays(text) == shown)
    }
}
