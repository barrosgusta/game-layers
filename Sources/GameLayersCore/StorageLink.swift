import Foundation
import IOKit

/// Follow this mount's media node to its USB device. A hub or another drive is not evidence.
enum StorageLink {
    enum Link: String, Sendable {
        case slow = "USB 2.0 or slower"
        case fast = "USB 5 Gbps"
        case faster = "USB 10 Gbps"
        case fastest = "USB 20 Gbps"
    }

    static func speed(_ code: Int) -> Link? {
        // IOUSBHostDevice "Device Speed" uses the kUSBDeviceSpeed* constants.
        switch code {
        case 0...2: .slow
        case 3: .fast
        case 4: .faster
        case 5: .fastest
        default: nil
        }
    }

    static func detect(_ file: URL) -> Link? {
        var fs = statfs()
        guard statfs(file.path, &fs) == 0 else { return nil }
        let source = withUnsafeBytes(of: fs.f_mntfromname) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard source.hasPrefix("/dev/disk"),
            let match = IOBSDNameMatching(kIOMainPortDefault, 0, String(source.dropFirst(5)))
        else { return nil }
        var node = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard node != 0 else { return nil }
        defer { IOObjectRelease(node) }
        for _ in 0..<48 {
            if IOObjectConformsTo(node, "IOUSBHostDevice") != 0 {
                guard
                    let code = IORegistryEntryCreateCFProperty(
                        node, "Device Speed" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
                else { return nil }
                return speed(code)
            }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent) == KERN_SUCCESS else {
                return nil
            }
            IOObjectRelease(node)
            node = parent
        }
        return nil
    }
}
