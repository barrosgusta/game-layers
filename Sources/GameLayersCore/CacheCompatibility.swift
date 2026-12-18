import CryptoKit
import Foundation
import Metal

package enum Compatibility: Hashable, Sendable {
    case match
    case unverified(String)
    case blocked(String)

    package var explanation: String {
        switch self {
        case .match: "GPU, macOS and graphics runtime match"
        case .unverified(let reason), .blocked(let reason): reason
        }
    }
    package var blocked: Bool { if case .blocked = self { true } else { false } }
    package var needsReview: Bool { if case .unverified = self { true } else { false } }
}

struct CacheEnvironment: Codable, Equatable, Sendable {
    var gpu: String?
    var runtime: String?

    static func current(_ game: Game) -> Self { resolve(game, framework: frameworkDigest()) }

    static func resolve(_ game: Game, framework: @autoclosure () -> String?) -> Self {
        let gpu = MTLCreateSystemDefaultDevice().map { device in
            let data = Data("\(device.name)-\(device.registryID)".utf8)
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        if game.renderer == .d9mt {
            let proxy = game.folder.appending(path: "d3d9.dll")
            let bridge = game.folder.appending(path: "d9mtmetal.dll")
            let hash = try? proxy.digest() + (bridge.exists ? "+" + bridge.digest() : "")
            return Self(gpu: gpu, runtime: hash)
        }
        // The bottle preference can't disambiguate a local proxy or competing frameworks.
        let proxy = ["d3d9.dll", "d3d11.dll", "d3d12.dll", "dxgi.dll"].contains {
            game.folder.appending(path: $0).file
        }
        return Self(gpu: gpu, runtime: proxy ? nil : framework())
    }
    static func frameworkDigest() -> String? {
        let roots = [URL(fileURLWithPath: "/Applications"), Settings.home.appending(path: "Applications")]
        let files = roots.flatMap(\.children).filter { $0.pathExtension == "app" }.map {
            $0.appending(
                path:
                    "Contents/SharedSupport/CrossOver/lib64/apple_gptk/external/D3DMetal.framework/Versions/A/D3DMetal"
            )
        }.filter(\.file)
        let builds = try? Set(files.map { try $0.digest() })
        return builds?.count == 1 ? builds?.first : nil
    }
}

extension CacheStore.Record {
    func compatibility(_ game: Game, current: CacheEnvironment) -> Compatibility {
        if build != game.build { return .blocked("The game build changed.") }
        if let system, system != ProcessInfo.processInfo.operatingSystemVersionString {
            return .blocked("The macOS build changed.")
        }
        if let layer, layer != game.renderer.rawValue { return .blocked("The graphics layer changed.") }
        if let executable, executable != game.executable?.path {
            return .blocked("The executable path changed.")
        }
        if let old = environment?.gpu, let gpu = current.gpu, old != gpu {
            return .blocked("The GPU changed.")
        }
        if let old = environment?.runtime, let runtime = current.runtime, old != runtime {
            return .blocked("The graphics runtime changed.")
        }
        guard let environment, sourceID != nil, system != nil, layer != nil, executable != nil else {
            return .unverified("Older backup · incomplete compatibility data")
        }
        guard current.gpu != nil, environment.gpu != nil else {
            return .unverified("GPU identity unavailable")
        }
        guard current.runtime != nil, environment.runtime != nil else {
            return .unverified("Graphics runtime could not be identified uniquely")
        }
        return .match
    }
}
