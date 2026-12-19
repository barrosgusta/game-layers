# Development and release checks

## Architecture

The SwiftUI executable owns an observable, main-actor library model. The GameLayersCore library handles file I/O through LibraryService, an actor. Discovery reads Steam manifests and custom entries. LayerAdapter selects a likely renderer based on local evidence. A renderer can support inspection without enabling cache writes. CacheStore handles snapshot verification and recovery. History isolates game exits from launcher processes and correlates Steam, EA and Wine evidence. RuntimeInspector runs on a separate actor. Its file mapping and installed version results are informational and never select a cache destination or change launcher settings.

SessionMonitor shares one process sample across the library and stores only finished observations. The settings file remains separate. Test background capture with a disposable profile and the library window closed. Confirm the recorded layers and versions after restarting. Check that ambiguous exits stay unknown, older snapshots require review and incompatible snapshots cannot be restored. Preview the exported Markdown with custom titles, paths and invalid build strings in the input.

For live detection, test a disposable executable in a separate bottle. Confirm the device initializes, verify the loaded layer and process ID, quit, then confirm the live result clears. Check competing evidence such as DXVK with WineD3D support files and D9MT with the DXMT Metal bridge. Keep actual game files, logs and local profiles outside the repository.

To add compatibility, first add a fixture for a new executable, bottle setting or local override. Prefer generic rules. Add a Steam ID hint only when a title needs an explicit rendering executable. Cache writes require a defined file format, guarded destination and round-trip tests. Leave ambiguous formats read-only.

The standard build omits launcher mutation and private helper execution at compile time. The LOCAL_STAGEIN development flag is for an existing managed installation with local helper pins. Its optional adapter requires the two separately installed launchers, Python and a recognized Steam configuration. Never distribute private profiles, launcher files or hashes. No external helpers are invoked by the fixture tests.

## Verify Compatibility Doctor

Run the Doctor against a disposable Steam library with two profiles and a custom game. Include a profile with no launch options and a repeated app ID in the controller section. Verify that unknown evidence stays unknown and that an inaccessible mapped drive produces a library warning. On an external USB installation, compare the reported link with that device in System Information. Leave the game and its files unchanged.

Save a known-good configuration with a test note. Change one fixture setting and refresh. Check the saved and current columns, then reopen the app. Try a stale update and an offline game. Confirm that the saved reference survives both. Replace and remove it explicitly. Verify the Markdown contains no notes or fingerprints and the snapshot contains no captured commands or paths. The Doctor runs the file checks only. The optional managed helper checks remain in Run Checks.

Open Compatibility Profile with ⇧⌘P in a disposable library. Record a successful test, then change one setting and record a limitation. Verify the tested and current values, the issue list and the confirmation step. Record a failed launch with the same settings and check that it supersedes the earlier result. Reopen the profile, remove a test and check that Known Good and sessions survive. Change the Steam build and make sure the previous build no longer supplies guidance. Verify that sessions and published reports alone never establish a local play result. Keep all test notes and profile files out of diagnostic exports and distribution archives.

## Verify Runtime Manager

Use a disposable library and the ⇧⌘R command. Confirm that opening or refreshing the sheet works offline. Exercise the explicit update check against the CodeWeavers Mac feed. Compare the version, build and minimum OS with the feed. Keep the automated suite offline with synthetic XML, including unsorted entries, malformed responses and preview channels.

Compare two fixture apps with the same CrossOver build and different framework bytes. Try a second installation, a linked Wine tree, a missing layer and a newer OS requirement. Verify that the review warns about shared dependencies and preserves ambiguous Steam evidence. Save a checkpoint, modify a fixture and refresh. Verify a stale replacement is rejected and a confirmed removal leaves the library intact. Keep raw paths, game names and release feed contents out of distributed files.

## Verify game management

Use a disposable library with a repeated Steam ID across two bottles, a custom game and an offline entry. Check favorites after reopening, multi-word search, combined filters and the empty state. Toggle Favorites on and off in a narrow window and check the sidebar and inspector for overlapping controls. Preview, cancel, replace and reset a sample banner. Verify the source image remains untouched and the saved copy omits source metadata.

Use a harmless test app with the CrossOver shortcut layout for the launch handoff. Check the explicit confirmation, cancellation, running app identity, wrong bottle, unavailable game, changed executable and unlink. Verify the original shortcut and Steam files remain unchanged. Removing a disposable custom entry should only remove its library entry and management data. Keep fixture apps, original artwork, private names and local preferences out of the release.

## Prepare a beta

1. Verify the bundle identifier, numeric version, build number, copyright and MIT license. Use the full prerelease version in the Git tag, release title and README links.
2. Run the checks in [Contributing](CONTRIBUTING.md) from a clean checkout. Build the public variant on Apple silicon with `LOCAL_STAGEIN` unset. Keep signing files outside the repository.
3. Review both appearances, narrow windows, disconnected libraries and custom entries. Confirm that toolbar buttons appear before customization and that the inspector opens and closes. Check Reduce Motion and Increase Contrast. Use synthetic data for screenshots. Exercise cache recovery only with disposable files.
4. Verify the architecture and run the same bundle check as CI. It inspects the signature, compiled icon and each Mach-O slice. The minimum must be macOS 27.0 and the linked SDK must match the selected Xcode SDK. Check for local paths and helper references. Package just the app bundle, extract it and recheck the signature.
5. For an ad hoc signed test build, label the download as unnotarized in the README and release notes. Mark the release as a prerelease and publish its SHA-256 digest. Download the uploaded asset and compare it with the original.

```sh
app="dist/Game Layers.app"
zip="Game-Layers-macOS-arm64.zip"
./Tools/verify-build.sh "$app"
lipo -archs "$app/Contents/MacOS/GameLayers"
ditto -c -k --keepParent --norsrc --noextattr "$app" "$zip"
shasum -a 256 "$zip"
```

## Before a stable release

Check a second Mac, the minimum macOS version and the current shipping version. Exercise keyboard navigation, VoiceOver and a clean first launch.

Use a Developer ID Application identity, hardened runtime and secure timestamp. The build script reads `SIGN_IDENTITY` from the environment. Submit the archive with `notarytool` using a local Keychain profile, wait for acceptance, staple and validate the ticket, then recreate the archive. Verify Gatekeeper on a clean Mac.

[Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
