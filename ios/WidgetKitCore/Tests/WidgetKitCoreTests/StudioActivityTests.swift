import Foundation
import Testing
@testable import WidgetKitCore

struct StudioActivityTests {
    @Test func timerEndsAfterItsMinutes() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let state = StudioActivityState.timer(minutes: 25, title: "Focus", now: now)
        #expect(state.end == now.addingTimeInterval(1500))
        #expect(state.progress(at: now) == 0)
        #expect(abs(state.progress(at: now.addingTimeInterval(750)) - 0.5) < 0.0001)
        #expect(state.progress(at: now.addingTimeInterval(9999)) == 1)
        #expect(state.staleDate == now.addingTimeInterval(1560))
    }

    @Test func stopwatchCountsUpWithoutProgress() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let state = StudioActivityState(kind: .stopwatch, title: "", start: now, end: nil)
        #expect(state.progress(at: now.addingTimeInterval(60)) == 0)
        #expect(state.interval.upperBound == now.addingTimeInterval(86400))
        #expect(state.staleDate == nil)
    }

    @Test func endBeforeStartStillMakesAValidInterval() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let state = StudioActivityState(kind: .countdown, title: "", start: now, end: now.addingTimeInterval(-10))
        #expect(state.interval.lowerBound == state.interval.upperBound)
        #expect(state.progress(at: now) == 0)
    }
}
