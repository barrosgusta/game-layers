import Foundation

/// The app bundle identifies a launch target. It does not identify a graphics API or a runtime.
package struct MacGame: Equatable, Sendable {
    static var roots: [URL] {
        [URL(fileURLWithPath: "/Applications"), Settings.home.appending(path: "Applications")]
            .flatMap { [$0, $0.appending(path: "Games")] }
    }

    package let bundle: URL
    let executable: URL?
    let signature: String
    package let version: String?
    package let isMNG: Bool
    package let revision: String?
    package let workFolderAvailable: Bool?
    package let automatic: Bool
    var id: String { "mac/" + fingerprint([bundle.path]) }

    static func inspect(_ url: URL, automatic: Bool) -> Self? {
        let app = url.canonical
        let plist = app.appending(path: "Contents/Info.plist")
        guard url.isFileURL, app.pathExtension.lowercased() == "app", app.directory,
            plist.canonical.path == plist.path, plist.file,
            let metadata = RuntimeCatalog.read(plist, limit: 512 << 10),
            let info = try? PropertyListSerialization.propertyList(from: metadata, format: nil)
                as? [String: Any],
            info["CFBundlePackageType"] as? String == "APPL",
            let identifier = info["CFBundleIdentifier"] as? String, identifier.component,
            !identifier.lowercased().hasPrefix("com.codeweavers."),
            identifier.lowercased() != "io.github.barrosgusta.gamelayers",
            identifier.lowercased() != "org.macnativegames.launcher",
            info["CXHelperAppBottleName"] == nil, info["CrossOverHelperCommand"] == nil,
            let binary = info["CFBundleExecutable"] as? String, binary.component
        else { return nil }
        let category = info["LSApplicationCategoryType"] as? String ?? ""
        let mng =
            identifier.lowercased().hasPrefix("org.macnativegames.")
            && info["MNGWorkFolder"] is String
        guard
            !automatic || mng || category == "public.app-category.games"
                || (category.hasPrefix("public.app-category.") && category.hasSuffix("-games"))
        else { return nil }
        let exe = app.appending(path: "Contents/MacOS").appending(path: binary)
        guard exe.canonical.path == exe.path, exe.file,
            FileManager.default.isExecutableFile(atPath: exe.path),
            let attributes = try? FileManager.default.attributesOfItem(atPath: exe.path),
            let inode = attributes[.systemFileNumber] as? NSNumber,
            let size = attributes[.size] as? NSNumber, size.intValue > 0,
            let modified = attributes[.modificationDate] as? Date
        else { return nil }
        let signature = fingerprint([
            metadata.base64EncodedString(), inode.stringValue, size.stringValue,
            String(modified.timeIntervalSinceReferenceDate),
        ])
        var work: Bool?
        var revision: String?
        if mng, let path = info["MNGWorkFolder"] as? String {
            work =
                path.hasPrefix("/") && !path.contains("\0") && URL(fileURLWithPath: path).canonical.directory
            if let value = info["MNGSourceCommit"] as? String, (7...40).contains(value.count),
                value.allSatisfy(\.isHexDigit)
            {
                revision = String(value.prefix(12))
            }
        }
        let version = info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String
        return Self(
            bundle: app, executable: exe, signature: signature,
            version: DiagnosticReport.version(version) ?? DiagnosticReport.number(version),
            isMNG: mng, revision: revision, workFolderAvailable: work, automatic: automatic)
    }

    static func discover(settings: Settings, roots: [URL], running: Set<String>) -> [Game] {
        var found = [String: MacGame]()
        if settings.discoverMacGames != false {
            for root in roots {
                for url in root.children where url.pathExtension.lowercased() == "app" {
                    if let item = inspect(url, automatic: true),
                        settings.hiddenApplications?.contains(item.id) != true
                    {
                        found[item.id] = item
                    }
                }
            }
        }
        for path in settings.applications ?? [] {
            let app = URL(fileURLWithPath: path)
            // Do not follow a replacement link at a previously saved destination.
            let item =
                (app.canonical.path == path ? inspect(app, automatic: false) : nil)
                ?? Self(
                    bundle: app, executable: nil, signature: "", version: nil, isMNG: false,
                    revision: nil, workFolderAvailable: nil, automatic: false)
            found[item.id] = item
        }
        return found.values.map { app in
            Game(
                id: app.id, title: app.bundle.deletingPathExtension().lastPathComponent,
                bottle: Bottle(external: app.bundle, kind: .application), steamID: nil, steam: nil,
                build: app.version ?? "", folder: app.bundle, executable: app.executable,
                present: app.executable != nil,
                running: app.executable.map { running.contains($0.path) } ?? false,
                renderer: .other, evidence: "macOS application bundle", display: "", application: app)
        }
    }
}

extension Settings {
    package mutating func addApplication(_ url: URL) throws -> String {
        guard let item = MacGame.inspect(url, automatic: false) else {
            throw Problem(
                "Choose a macOS game app with a valid executable. Link CrossOver shortcuts in Manage Game.")
        }
        try require(applications?.contains(item.bundle.path) != true, "This app is already linked.")
        applications = (applications ?? []) + [item.bundle.path]
        hiddenApplications?.removeAll { $0 == item.id }
        return item.id
    }

    package mutating func addPrefix(_ url: URL) throws {
        let root = url.canonical
        try require(
            url.isFileURL && Bottle.validPrefix(root),
            "Choose a Wine prefix with drive_c, system.reg and user.reg. Use the Bottles folder for CrossOver."
        )
        try require(
            root.deletingLastPathComponent().path != bottleRoot.canonical.path,
            "This prefix is already included in the Bottles folder. Refresh the library.")
        try require(winePrefixes?.contains(root.path) != true, "This prefix is already linked.")
        winePrefixes = (winePrefixes ?? []) + [root.path]
    }

    package mutating func unlinkPrefix(_ path: String) {
        winePrefixes?.removeAll { $0 == path }
        custom.removeAll { $0.winePrefix == path }
    }
}

extension Bottle {
    static func validPrefix(_ root: URL, legacy: Bool = false) -> Bool {
        let config = root.appending(path: "cxbottle.conf")
        return root.canonical.path == root.path && root.directory && !config.exists && !config.linked
            && root.appending(path: "drive_c").directory
            && root.appending(path: "system.reg").file && (legacy || root.appending(path: "user.reg").file)
    }
}

extension Game {
    func requireCrossOver() throws {
        try require(isCrossOver, "This action requires a CrossOver bottle.")
    }
}
