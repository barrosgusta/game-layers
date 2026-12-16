# Game Layers

Game Layers is a native macOS app for inspecting Windows games in CrossOver.
Find a game across bottles and Steam libraries, check its graphics layer, and
back up its shader cache before changing your setup. You can close the app before playing.

## Download

[Download Game Layers for macOS (ZIP)](https://github.com/barrosgusta/game-layers/releases/download/v0.2.0-beta.1/Game-Layers-macOS-arm64.zip)
· [Release notes](https://github.com/barrosgusta/game-layers/releases/tag/v0.2.0-beta.1)

The **v0.2.0-beta.1** download requires an Apple silicon Mac with macOS 15 or later.
Unzip the download and move **Game Layers.app** to Applications.

The beta uses ad hoc signing and has no Apple notarization. If macOS blocks the
first launch, see [Apple’s guidance on opening apps](https://support.apple.com/en-us/102445#openanyway).
You can also [build from source](#build-from-source).

## Compatibility

| Configuration | Detection | Cache management |
| --- | --- | --- |
| D3DMetal | Bottle preference, with a warning for local proxies | Per-executable cache directory |
| D9MT | Local D3D9 proxy with companion DLL or pipeline file | Single pipeline file |
| DXMT and DXVK | Bottle preference or matching configuration and proxy files | Inspection only |
| WineD3D and automatic mode | Bottle preference | Inspection only |
| Azimuth | Launcher executable | Inspection only |

The scanner recognizes standard Windows Steam installations inside bottles and mapped library drives. Redistributables are skipped. Other tools installed through Steam may be listed. An unrecognized backend remains visible. The displayed settings are evidence from files. Only a running process can establish which libraries actually loaded.

**Recent Exits** uses the local Steam process log when available. Hot Pursuit can supplement this with EA exit records and Wine diagnostics. Timestamps are approximate, and a process exit alone does not diagnose a crash. Existing local Steam headers are used for artwork.

The automated tests use synthetic bottles, Steam libraries and cache files.
Compatibility with a particular game depends on its install layout and runtime.
[Report a result](https://github.com/barrosgusta/game-layers/issues/new?template=compatibility.md)
if a game is missing or its graphics layer looks wrong.

## Screenshots

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/game-layers-dark.png">
  <img src="docs/screenshots/game-layers-light.png" width="744" alt="The game detail pane for Coastline Rally shows a D3DMetal installation, a verified shader cache backup and recent exit codes.">
</picture>

[Dark mode](docs/screenshots/game-layers-dark.png) · [Light mode](docs/screenshots/game-layers-light.png)

The game detail pane uses a fictional game and sample data.

## Use

1. Open Game Layers. By default it looks in the current user's CrossOver Bottles folder. Use **Settings** (⌘,) to select a different folder or backup destination.
2. Browse by graphics layer or bottle, or search for a title, Steam app ID or executable. Press **⌘R** after moving a game or reconnecting a drive.
3. For standalone games, use **Add Game** (⌘N) and select a bottle and Windows executable. For a Steam game with several executables, use **Edit Entry** to choose the one that renders the game.
4. Select **Run Checks** to check installation files. Start games from Steam or CrossOver as usual.

## Shader cache backups

Quit the game first. Game Layers hashes files before and after copying. Restoring a different, nonempty cache first backs up the current copy. The app checks for running processes, shared cache paths, symbolic links, changed Steam builds and mismatched metadata. New backups include the macOS version. Legacy backups lack some checks. Verify GPU and runtime compatibility before restoring a cache.

Backups contain shader data only. Keep game saves separately. Changing the backup folder leaves earlier snapshots in their original location. The default is the Backups folder under the user's Game Layers application support directory.

## Build from source

Use macOS 15 or later with Xcode and a Swift 6 toolchain. Open Package.swift in Xcode, or run the following in Terminal.

```sh
swift test
./build.sh
open "dist/Game Layers.app"
```

The build script targets the build Mac's architecture and creates a locally signed bundle. Specify a new output directory for a second build. The default build has no third-party package or Python dependency. Steam configuration is read-only.

## Privacy and distribution

The application reads local installation records, display preferences for supported games, process names, artwork and recent logs. Settings, chosen paths and backups stay on the Mac or the storage you choose. No account, telemetry or remote artwork service is required. Review paths and identifiers before posting diagnostics.

Game Layers is an independent project. The download includes no Windows game assets, vendor runtimes or compatibility patches.

## Contributing

[Report game compatibility](https://github.com/barrosgusta/game-layers/issues/new?template=compatibility.md) or see [Contributing](CONTRIBUTING.md) for the test commands and guidelines. [Development and release checks](RELEASING.md) covers the architecture and packaging process.

## License

[MIT](LICENSE)
