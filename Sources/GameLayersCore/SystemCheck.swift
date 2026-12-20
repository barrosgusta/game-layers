import Foundation
import Metal

/// Local observations only. Never include a machine name, hardware identifier or library path.
package struct SystemCheck: Sendable, Equatable {
    package let system: String
    package let appleSilicon: Bool
    package let memoryGB: Int
    package let gpu: String?
    package let metalFamily: String?
    package let library: String
    package let backups: String
    package let temporaryWritable: Bool

    init(
        version: OperatingSystemVersion, appleSilicon: Bool, memory: UInt64, gpu: String?,
        metal4: Bool, metal3: Bool, library: String, backups: String, temporaryWritable: Bool
    ) {
        system = "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        self.appleSilicon = appleSilicon
        memoryGB = Int(memory >> 30)
        self.gpu = gpu
        metalFamily = gpu == nil ? nil : metal4 ? "Metal 4" : metal3 ? "Metal 3" : nil
        self.library = library
        self.backups = backups
        self.temporaryWritable = temporaryWritable
    }

    static func folder(_ url: URL, optional: Bool) -> String {
        guard CacheStore.available(url) else { return "Drive offline" }
        guard url.directory else {
            return optional && !url.exists ? "Not created yet" : "Folder unavailable"
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else { return "Check read access" }
        return StorageLink.detect(url)?.rawValue ?? "Connected"
    }

    static func current(settings: Settings) -> Self {
        let info = ProcessInfo.processInfo
        let device = MTLCreateSystemDefaultDevice()
        #if arch(arm64)
            let appleSilicon = true
        #else
            let appleSilicon = false
        #endif
        return Self(
            version: info.operatingSystemVersion, appleSilicon: appleSilicon,
            memory: info.physicalMemory, gpu: device?.name, metal4: device?.supportsFamily(.metal4) == true,
            metal3: device?.supportsFamily(.metal3) == true,
            library: folder(settings.bottleRoot, optional: false),
            backups: folder(settings.backupRoot, optional: true),
            temporaryWritable: (try? LaunchEnvironment()) != nil)
    }
}

extension Inventory {
    package func needsWelcome(hasVisited: Bool) -> Bool { !hasVisited && !hasSavedSettings }
}
