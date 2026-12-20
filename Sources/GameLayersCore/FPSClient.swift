import Darwin
import Foundation

package enum FPSClient: Sendable, Equatable {
    case steam, ea

    package var name: String { self == .steam ? "Steam" : "EA" }
    var filename: String { self == .steam ? "steam.exe" : "eadesktop.exe" }

    // Compare the actual mapped image, not the Windows process name or a menu shortcut.
    func matches(_ image: URL, game: Game) -> Bool {
        guard image.lastPathComponent.lowercased() == filename, image.file,
            image.canonical.path == image.path
        else { return false }
        let drive = game.bottle.root.canonical.appending(path: "drive_c")
        let parent = image.deletingLastPathComponent()
        if self == .steam {
            guard let steam = game.steam, parent.path == steam.canonical.path else { return false }
            return ["Steam", "Program Files/Steam", "Program Files (x86)/Steam"].contains {
                drive.appending(path: $0).path == parent.path
            }
        }
        // EA installs into either a fixed folder or a numbered update directory.
        let root = drive.appending(path: "Program Files/Electronic Arts/EA Desktop")
        guard parent.lastPathComponent == "EA Desktop" else { return false }
        let container = parent.deletingLastPathComponent()
        if container.path == root.path { return true }
        let version = container.lastPathComponent
        return container.deletingLastPathComponent().path == root.path
            && version.wholeMatch(of: /[0-9]+([.-][0-9]+)*/) != nil
    }
}

extension FPSBlocker {
    package var clients: [FPSClient] {
        switch self {
        case .steam: [.steam]
        case .ea: [.ea]
        case .bothClients: [.steam, .ea]
        default: []
        }
    }
}

/// Short-lived consent is bound to one process instance and one installation.
package struct FPSQuitTarget: Equatable, Identifiable, Sendable {
    package let client: FPSClient
    package let pid: Int32
    let started: UInt64
    let image: URL
    let gameID: String
    package var id: FPSClient { client }

    static func startTime(_ pid: Int32) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
            info.pbi_uid == getuid(), info.pbi_pid == pid, info.pbi_start_tvsec != 0
        else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    package var isCurrent: Bool { Self.startTime(pid) == started }

    // CrossOver also maps a native loader with the Windows executable's name.
    // Its hard links can change between scans. It never identifies a bottle.
    private static func isWineLoader(_ path: String) -> Bool {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        guard folder.lastPathComponent.wholeMatch(of: /winetemp-[0-9]+(-[0-9]+){3}/) != nil else {
            return false
        }
        // proc_pidinfo can report /private/var where confstr returns /var.
        return folder.deletingLastPathComponent().canonical.path
            == LaunchEnvironment.userDirectory?.canonical.path
    }

    static func resolve(
        game: Game, blocker: FPSBlocker, entries: [ProcessEntry], user: UInt32 = getuid(),
        mappings: (Int32) -> Set<String>? = LiveRenderer.paths,
        started: (Int32) -> UInt64? = startTime
    ) -> [Self] {
        guard game.isCrossOver, game.steamID != nil, game.present else { return [] }
        return blocker.clients.compactMap { client in
            var match: Self?
            for entry in entries where entry.uid == user && entry.name == client.filename {
                guard let stamp = started(entry.pid), let files = mappings(entry.pid),
                    started(entry.pid) == stamp
                else { return nil }
                let images = files.filter {
                    ($0 as NSString).lastPathComponent.lowercased() == client.filename
                        && !isWineLoader($0)
                }
                guard images.count == 1, let path = images.first else { return nil }
                let image = URL(fileURLWithPath: path)
                guard client.matches(image, game: game) else { continue }
                guard match == nil else { return nil }
                match = Self(client: client, pid: entry.pid, started: stamp, image: image, gameID: game.id)
            }
            return match
        }
    }
}
