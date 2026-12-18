# Contributing to Game Layers

## Report compatibility

Open a [game compatibility report](https://github.com/barrosgusta/game-layers/issues/new?template=compatibility.md) for one game and one graphics layer. Include the filename of the executable that renders the game. Some titles start a separate launcher first.

Describe what you observed in Game Layers and how you verified the actual runtime, if known. A bottle setting alone cannot establish which library a running game loaded. There is no need to change a working installation to file a report.

## Propose a change

1. Start with a small synthetic example in `Tests/GameLayersCoreTests`. Avoid personal paths, account IDs, game assets and vendor binaries.
2. Prefer a rule that covers a family of games. Add an executable hint when discovery cannot distinguish a launcher from the game.
3. Keep unknown or ambiguous cache formats read-only. Exercise backup and restore with disposable files, including a failed restore.
4. Run the checks below on macOS 27 or later with Xcode 27 and Swift 6.4 or later. For a UI change, check both appearances and a narrow window. Include screenshots with sample data.

```sh
swift test -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors -Xswiftc -DLOCAL_STAGEIN
./build.sh
```

Keep pull requests focused. Explain the problem, the supported configurations, and which checks you ran. See [development and release checks](RELEASING.md) for the architecture and distribution process.
