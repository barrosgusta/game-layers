import Foundation

/// Compare dotted release numbers numerically. Never rank a beta or a vendor suffix as a stable release.
struct ReleaseNumber: Comparable, Sendable {
    let parts: [Int]
    init?(_ value: String?) {
        guard let value, value.utf8.count <= 48 else { return nil }
        let tokens = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...5).contains(tokens.count),
            tokens.allSatisfy({ (1...9).contains($0.count) && $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { return nil }
        parts = tokens.compactMap { Int($0) } + Array(repeating: 0, count: 5 - tokens.count)
    }
    static func requiresNewerSystem(_ minimum: String?) -> Bool {
        guard let minimum = ReleaseNumber(minimum) else { return false }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return ReleaseNumber("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)").map { $0 < minimum }
            ?? false
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}

package struct CrossOverRelease: Sendable, Equatable {
    package enum Status: String, Sendable {
        case update = "Newer release available"
        case rebuild = "Newer build available"
        case same = "Matches release number"
        case ahead = "Ahead of feed"
        case unknown = "Version uncertain"
    }
    package let version: String
    package let build: String
    package let minimum: String?

    package func status(version installed: String?, build local: String?) -> Status {
        guard let current = ReleaseNumber(installed), let latest = ReleaseNumber(version) else {
            return .unknown
        }
        if current < latest { return .update }
        if current > latest { return .ahead }
        guard let previous = ReleaseNumber(local), let offered = ReleaseNumber(build),
            previous.parts.prefix(3) == current.parts.prefix(3)
        else { return .unknown }
        if previous < offered { return .rebuild }
        return previous == offered ? .same : .ahead
    }

    package var requiresNewerSystem: Bool { ReleaseNumber.requiresNewerSystem(minimum) }

    private static let limit = 1 << 20
    private static let unavailable = Problem(
        "Couldn’t verify the CrossOver Mac feed. Try again later or review the release notes.")
    package static func check() async throws -> Self {
        guard let url = URL(string: "https://www.codeweavers.com/xml/versions/cxmac.xml") else {
            throw unavailable
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
            http.expectedContentLength <= limit
        else { throw unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw unavailable }
            data.append(byte)
        }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= limit, let xml = String(data: data, encoding: .utf8),
            !xml.contains("\0"), !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY")
        else { throw unavailable }
        let parser = XMLParser(data: data)
        let reader = MacFeed()
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), parser.parserError == nil, let latest = reader.latest else { throw unavailable }
        return latest
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

/// Read only the Mac feed's stable release metadata. Ignore release HTML and all download URLs.
private final class MacFeed: NSObject, XMLParserDelegate {
    var latest: CrossOverRelease?
    private var path = [String]()
    private var fields = [String: String]()
    private var minimum: String?
    private var text = ""
    private var skip = false
    private var mac = false
    private let item = ["rss", "channel", "item"]

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        guard path.count < 16 else {
            parser.abortParsing()
            return
        }
        text = ""
        if path == item {
            if name == "enclosure" {
                if !fields.isEmpty { skip = true }
                fields = attributes
            } else if name == "sparkle:channel" {
                skip = true
            }
        }
        path.append(name)
        if path == item {
            fields = [:]
            minimum = nil
            skip = false
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if text.utf8.count <= 128 { text += string }
    }

    func parser(
        _ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
        qualifiedName: String?
    ) {
        defer { path.removeLast() }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == ["rss", "channel", "title"] { mac = value == "CrossOver Mac Changelog" }
        if path == item + ["sparkle:minimumSystemVersion"] { minimum = value }
        guard path == item, mac, !skip,
            let version = fields["sparkle:shortVersionString"], let v = ReleaseNumber(version),
            let build = fields["sparkle:version"], let b = ReleaseNumber(build),
            b.parts.prefix(3) == v.parts.prefix(3)
        else { return }
        if let old = latest, let previous = ReleaseNumber(old.build), previous >= b { return }
        latest = CrossOverRelease(
            version: version, build: build, minimum: ReleaseNumber(minimum) == nil ? nil : minimum)
    }
}
