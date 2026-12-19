import Foundation

/// The bundle's numeric marketing version alone cannot distinguish a beta from a final release.
package struct AppVersion: Comparable, Sendable {
    let numbers: [Int]
    let beta: Int?

    package init?(_ tag: String) {
        guard tag.hasPrefix("v"), tag.utf8.count <= 48 else { return nil }
        let parts = String(tag.dropFirst()).components(separatedBy: "-beta.")
        func number(_ text: String) -> Int? {
            guard (1...9).contains(text.utf8.count), text == "0" || text.first != "0",
                text.utf8.allSatisfy({ (48...57).contains($0) })
            else { return nil }
            return Int(text)
        }
        let fields = parts[0].components(separatedBy: ".")
        guard fields.count == 3, parts.count <= 2 else { return nil }
        numbers = fields.compactMap(number)
        guard numbers.count == 3 else { return nil }
        if parts.count == 2 {
            guard let index = number(parts[1]), index > 0 else { return nil }
            beta = index
        } else {
            beta = nil
        }
    }
    package var isBeta: Bool { beta != nil }
    package var tag: String {
        "v" + numbers.map(String.init).joined(separator: ".") + (beta.map { "-beta.\($0)" } ?? "")
    }
    package static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.numbers != rhs.numbers { return lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }
        return (lhs.beta ?? Int.max) < (rhs.beta ?? Int.max)
    }
    package static func installed(in bundle: Bundle = .main) -> Self? {
        guard let tag = bundle.object(forInfoDictionaryKey: "GameLayersReleaseTag") as? String,
            let value = Self(tag),
            bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                == value.numbers.map(String.init).joined(separator: ".")
        else { return nil }
        return value
    }
    package static let releasesPage = "https://github.com/barrosgusta/game-layers/releases"
    package var page: URL? { URL(string: Self.releasesPage + "/tag/" + tag) }
}

package struct AppReleases: Sendable {
    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        struct Asset: Decodable {
            let name: String
            let state: String
            let size: Int
        }
    }
    private static let limit = 2 << 20
    private static let unavailable = Problem(
        "Couldn’t verify GitHub releases. Try again later or open the releases page.")
    private let versions: [AppVersion]
    package func newest(includeBetas: Bool) -> AppVersion? {
        versions.filter { includeBetas || !$0.isBeta }.max()
    }

    init(data: Data) throws {
        guard data.count <= Self.limit, let releases = try? JSONDecoder().decode([Release].self, from: data),
            releases.count <= 100
        else { throw Self.unavailable }
        versions = releases.compactMap { item in
            guard !item.draft, let version = AppVersion(item.tag_name), item.prerelease == version.isBeta,
                item.assets.contains(where: {
                    ["Game-Layers-macOS-arm64.dmg", "Game-Layers-macOS-arm64.zip"].contains($0.name)
                        && $0.state == "uploaded" && $0.size > 0
                })
            else { return nil }
            return version
        }
        guard !versions.isEmpty else { throw Self.unavailable }
    }

    /// No automatic checks, redirects, release HTML, download links or local metadata.
    package static func check() async throws -> Self {
        guard
            let url = URL(
                string: "https://api.github.com/repos/barrosgusta/game-layers/releases?per_page=100")
        else { throw unavailable }
        var request = URLRequest(url: url)
        request.setValue("Game-Layers", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let data = try await ReleaseFeed.read(request, limit: limit, unavailable: unavailable)
        return try Self(data: data)
    }
}

enum ReleaseFeed {
    static func read(_ request: URLRequest, limit: Int, unavailable: Problem) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == request.url,
            http.expectedContentLength <= limit
        else { throw unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw unavailable }
            data.append(byte)
        }
        return data
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
