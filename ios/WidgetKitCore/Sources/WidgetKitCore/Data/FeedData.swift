import Foundation

/// ADR-034: custom data for `{{feed.<urlField>.<part>}}`. The user puts a URL in a url field; the
/// widget fetches it (at most every 15 minutes) and reads:
/// - JSON: the value at the path after `#` (`https://x.com/data.json#items.0.price`), dots
///   between keys and array indexes; without a path, the whole body if it's a plain value;
/// - CSV: the cell at `#row,column` (1-based, default 1,1);
/// - RSS or Atom: the newest three item titles (`title`, `title2`, `title3`; `value` = the first).
/// Only the URL the user typed is contacted; nothing is sent. Twin of `Feeds` in Kotlin.
public enum FeedData {
    public static let cacheName = "feeds"
    public static let maxAge: TimeInterval = SourcePolicy.fresh("market", else: 15 * 60)
    /// How long the last answer is shown when a new one can't be had (offline): with its age, instead of "--" (ADR-068).
    public static let usableAge: TimeInterval = SourcePolicy.keep("market", else: 86400)

    public struct Feed: Codable, Sendable, Equatable {
        public var value: String?
        public var titles: [String]
        public var fetched: Date

        public init(value: String?, titles: [String], fetched: Date) {
            self.value = value
            self.titles = titles
            self.fetched = fetched
        }
    }

    /// The URLs a spec reads: the values of url fields used by feed bindings.
    public static func urls(in spec: WidgetSpec, fieldValues: [String: LocalizedText] = [:]) -> [String] {
        var keys = Set<String>()
        for raw in DataRequirements.bindingNames(in: spec) {
            if case .feed(let key, _)? = Bindings.Name(raw) { keys.insert(key) }
        }
        return spec.fields.filter { keys.contains($0.key) && $0.type == .url }.compactMap { field in
            let value = (fieldValues[field.key] ?? field.default)?.resolved(language: "en").trimmingCharacters(in: .whitespaces)
            return value.flatMap { $0.lowercased().hasPrefix("https://") || $0.lowercased().hasPrefix("http://") ? $0 : nil }
        }
    }

    /// Feeds for `urls`, fetching what is missing or older than `maxAge`. An older one stays until a new one comes, at most
    /// `usableAge`; `fetched` says how old each is.
    public static func refresh(_ urls: [String], asked: Bool = false, cache: DataCache, now: Date = .now, session: URLSession = .shared) async -> [String: Feed] {
        await Downloads.refresh(urls, name: cacheName, fresh: maxAge, keep: usableAge, by: \.fetched, asked: asked, cache: cache, now: now) {
            await fetch($0, now: now, session: session)
        }
    }

    /// Only what is stored: for a widget that must answer a tap at once.
    public static func stored(_ urls: [String], cache: DataCache, now: Date = .now) -> [String: Feed] {
        (cache.read([String: Feed].self, cacheName) ?? [:]).filter { urls.contains($0.key) && (0..<usableAge).contains(now.timeIntervalSince($0.value.fetched)) }
    }

    static func fetch(_ raw: String, now: Date, session: URLSession) async -> Feed? {
        let parts = raw.split(separator: "#", maxSplits: 1).map(String.init)
        guard let first = parts.first, let url = URL(string: first) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("WidgetStudio", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await session.data(for: request) else { return nil }
        return parse(data, fragment: parts.count > 1 ? parts[1] : nil, now: now)
    }

    /// One response → a feed. Pure, for the tests.
    public static func parse(_ data: Data, fragment: String?, now: Date) -> Feed? {
        guard let text = String(data: data.prefix(512 * 1024), encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<") {
            let titles = xmlTitles(trimmed)
            return Feed(value: titles.first, titles: titles, fetched: now)
        }
        if let json = try? JSONDecoder().decode(JSONValue.self, from: Data(trimmed.utf8)) {
            return Feed(value: jsonValue(json, path: fragment ?? ""), titles: [], fetched: now)
        }
        return Feed(value: csvCell(trimmed, fragment: fragment), titles: [], fetched: now)
    }

    static func jsonValue(_ root: JSONValue, path: String) -> String? {
        var node: JSONValue? = root
        for key in path.split(separator: ".").map(String.init) where !key.isEmpty {
            switch node {
            case .object(let object)?: node = object[key]
            case .array(let array)?: node = Int(key).flatMap { array.indices.contains($0) ? array[$0] : nil }
            default: node = nil
            }
        }
        switch node {
        case .string(let string)?: return string
        case .number(let number)?: return number.rounded() == number && abs(number) < 1e15 ? String(Int(number)) : String(number)
        case .int(let number)?: return String(number)
        case .bool(let bool)?: return bool ? "true" : "false"
        default: return nil
        }
    }

    static func csvCell(_ text: String, fragment: String?) -> String? {
        let numbers = (fragment ?? "1,1").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let row = max((numbers.first ?? 1) - 1, 0)
        let column = max((numbers.count > 1 ? numbers[1] : 1) - 1, 0)
        let lines = text.split(whereSeparator: \.isNewline)
        guard lines.indices.contains(row) else { return nil }
        let cells = lines[row].split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return cells.indices.contains(column) ? cells[column] : nil
    }

    /// The first three `<item>` (RSS) or `<entry>` (Atom) titles.
    static func xmlTitles(_ xml: String) -> [String] {
        var titles: [String] = []
        var rest = Substring(xml)
        while titles.count < 3, let item = rest.range(of: "<item") ?? rest.range(of: "<entry") {
            rest = rest[item.upperBound...]
            guard let open = rest.range(of: "<title"), let start = rest[open.upperBound...].range(of: ">"),
                  let close = rest[start.upperBound...].range(of: "</title>") else { break }
            var title = String(rest[start.upperBound..<close.lowerBound])
            title = title.replacingOccurrences(of: "<![CDATA[", with: "").replacingOccurrences(of: "]]>", with: "")
            for (entity, character) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'")] {
                title = title.replacingOccurrences(of: entity, with: character)
            }
            titles.append(title.trimmingCharacters(in: .whitespacesAndNewlines))
            rest = rest[close.upperBound...]
        }
        return titles
    }

    /// `feed.<url>.<part>` for every feed.
    public static func values(_ feeds: [String: Feed]) -> [String: BindingResolver.Value] {
        var live: [String: BindingResolver.Value] = [:]
        for (url, feed) in feeds {
            if let value = feed.value {
                live["feed.\(url).value"] = Double(value).map { .number($0, display: value) } ?? .text(value)
            }
            for (index, title) in feed.titles.prefix(3).enumerated() {
                live["feed.\(url).title" + (index == 0 ? "" : String(index + 1))] = .text(title)
            }
        }
        return live
    }
}
