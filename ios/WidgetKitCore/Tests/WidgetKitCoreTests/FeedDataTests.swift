import Foundation
import Testing
@testable import WidgetKitCore

/// Same cases as FeedsTest.kt (ADR-034).
struct FeedDataTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func jsonPath() {
        let json = Data(#"{"items":[{"price":42.5,"name":"A"},{"price":7}],"ok":true}"#.utf8)
        #expect(FeedData.parse(json, fragment: "items.0.price", now: now)?.value == "42.5")
        #expect(FeedData.parse(json, fragment: "items.1.price", now: now)?.value == "7")
        #expect(FeedData.parse(json, fragment: "items.0.name", now: now)?.value == "A")
        #expect(FeedData.parse(json, fragment: "ok", now: now)?.value == "true")
        #expect(FeedData.parse(json, fragment: "items.9.price", now: now)?.value == nil)
        #expect(FeedData.parse(Data("12".utf8), fragment: nil, now: now)?.value == "12")
    }

    @Test func csvCell() {
        let csv = Data("name,value\n\"Gold\",2350.1\nSilver,28\n".utf8)
        #expect(FeedData.parse(csv, fragment: "2,2", now: now)?.value == "2350.1")
        #expect(FeedData.parse(csv, fragment: "3,1", now: now)?.value == "Silver")
        #expect(FeedData.parse(csv, fragment: nil, now: now)?.value == "name")
    }

    @Test func rssAndAtomTitles() {
        let rss = Data("<rss><channel><title>Site</title><item><title><![CDATA[First &amp; best]]></title></item><item><title>Second</title></item></channel></rss>".utf8)
        let feed = FeedData.parse(rss, fragment: nil, now: now)
        #expect(feed?.titles == ["First & best", "Second"])
        #expect(feed?.value == "First & best")
        let atom = Data(#"<feed xmlns="http://www.w3.org/2005/Atom"><entry><title type="text">A</title></entry>"#.utf8)
            + Data(#"<entry><title>B</title></entry><entry><title>C</title></entry><entry><title>D</title></entry></feed>"#.utf8)
        #expect(FeedData.parse(atom, fragment: nil, now: now)?.titles == ["A", "B", "C"])
    }

    @Test func valuesAndBindings() throws {
        let values = FeedData.values(["https://x.test/a.json#p": FeedData.Feed(value: "3.5", titles: ["T1", "T2"], fetched: now)])
        #expect(values["feed.https://x.test/a.json#p.value"] == .number(3.5, display: "3.5"))
        #expect(values["feed.https://x.test/a.json#p.title2"] == .text("T2"))
        #expect(Bindings.Name("feed.src.value") == .feed("src", "value"))
        #expect(Bindings.Name("feed.src.other") == nil)
    }
}
