import GameLayersCore
import ImageIO
import SwiftUI

// Read local Steam artwork off the main actor. Bound both compressed bytes and decoded dimensions.
private actor Artwork {
    static let shared = Artwork()

    struct Images: Sendable {
        var scene: CGImage?
        var logo: CGImage?
        var header: CGImage?
    }

    func load(_ game: Game) -> Images {
        guard let id = game.steamID, let steam = game.steam else { return Images() }
        let root = steam.appending(path: "appcache/librarycache")
        func read(_ name: String, limit: Int) -> CGImage? {
            for relative in [id + "/" + name, id + "_" + name] {
                let url = root.appending(path: relative)
                guard
                    let attr = try? url.resourceValues(forKeys: [
                        .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
                    ]),
                    attr.isRegularFile == true, attr.isSymbolicLink != true, let size = attr.fileSize,
                    size <= 8_000_000,
                    let source = CGImageSourceCreateWithURL(url as CFURL, nil)
                else { continue }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: limit, kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    return image
                }
            }
            return nil
        }
        if let scene = read("library_hero.jpg", limit: 2400) {
            return Images(scene: scene, logo: read("logo.png", limit: 600))
        }
        return Images(header: read("header.jpg", limit: 920))
    }
}

struct GameBanner: View {
    let game: Game
    let running: Bool
    var service: LibraryService?
    var customImage: CGImage?
    @State private var artwork = Artwork.Images()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    private var status: String {
        !game.present
            ? "Offline" : game.executable == nil ? "Choose executable" : running ? "Running" : "Installed"
    }
    private var symbol: String {
        !game.present
            ? "externaldrive.badge.exclamationmark"
            : game.executable == nil
                ? "questionmark.circle" : running ? "play.circle.fill" : "checkmark.circle.fill"
    }
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { proxy in
                backdrop.frame(width: proxy.size.width, height: proxy.size.height).clipped()
            }.backgroundExtensionEffect(isEnabled: !solid && artwork.scene != nil)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                if let logo = artwork.logo ?? artwork.header {
                    Image(decorative: logo, scale: 1).resizable().scaledToFit()
                        .frame(maxWidth: 246, maxHeight: 92, alignment: .bottomLeading)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
                } else {
                    Text(game.title).font(.title.bold()).lineLimit(2).minimumScaleFactor(0.75)
                        .frame(maxWidth: 440, alignment: .leading)
                }
                HStack(spacing: 7) {
                    Image(systemName: symbol)
                        .foregroundStyle(!game.present || game.executable == nil ? Color.yellow : Color.mint)
                    Text(status)
                    Text("·")
                    Text(game.isCustom ? "Custom entry" : "Steam")
                }.font(.callout.weight(.medium))
            }.foregroundStyle(.white).padding(22)
        }
        .frame(
            height: artwork.scene != nil ? 194 : artwork.header == nil ? 138 : 164, alignment: .bottomLeading
        )
        .accessibilityElement(children: .ignore).accessibilityLabel(game.title)
        .accessibilityValue(status + (game.isCustom ? ", custom entry" : ", Steam")).accessibilityAddTraits(
            .isHeader
        )
        .task(id: game.management.artworkKey) {
            var value = Artwork.Images()
            if let customImage {
                value.scene = customImage
            } else if let service, let saved = await service.artwork(for: game), let image = saved.image {
                value.scene = image
            } else {
                value = await Artwork.shared.load(game)
            }
            if !Task.isCancelled { artwork = value }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: artwork.scene != nil)
    }

    @ViewBuilder private var backdrop: some View {
        if let scene = artwork.scene {
            GeometryReader { proxy in
                Image(decorative: scene, scale: 1).resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center).clipped()
            }
            .overlay(
                LinearGradient(
                    colors: [.black.opacity(contrast == .increased ? 0.92 : 0.74), .black.opacity(0.10)],
                    startPoint: .leading, endPoint: .trailing)
            )
            .overlay(
                LinearGradient(
                    colors: [.clear, .black.opacity(0.58)], startPoint: .center, endPoint: .bottom))
        } else {
            let accent: Color =
                switch game.renderer {
                case .d9mt: .indigo
                case .dxvk: .purple
                case .azimuth: .orange
                case .dxmt: .blue
                default: .teal
                }
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.09, blue: 0.19), accent.mix(with: .black, by: 0.36)],
                startPoint: .leading, endPoint: .trailing
            )
            .overlay {
                Canvas { context, size in
                    let tile = Path(
                        roundedRect: CGRect(x: -79, y: -79, width: 158, height: 158), cornerRadius: 22)
                    for index in 0..<3 {
                        var layer = context
                        layer.translateBy(
                            x: size.width - min(152, size.width * 0.18),
                            y: size.height / 2 + CGFloat(1 - index) * 35)
                        layer.scaleBy(x: 1, y: 0.52)
                        layer.rotate(by: .degrees(45))
                        layer.fill(
                            tile,
                            with: .linearGradient(
                                Gradient(colors: [.white.opacity(0.48), accent.opacity(0.82), .indigo]),
                                startPoint: CGPoint(x: -79, y: -79), endPoint: CGPoint(x: 79, y: 79)))
                        layer.stroke(tile, with: .color(.white.opacity(0.4)), lineWidth: 1.5)
                    }
                }.mask(
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.8)], startPoint: .center, endPoint: .trailing))
            }.clipped()
        }
    }
}
