# Development and release checks

## Architecture

The SwiftUI executable owns an observable, main-actor library model. The GameLayersCore library handles file I/O through LibraryService, an actor. Discovery reads macOS app metadata, Steam manifests and custom entries. LayerAdapter selects a likely renderer based on local evidence. A renderer can support inspection without enabling cache writes. CacheStore handles snapshot verification and recovery. History isolates game exits from launcher processes and correlates Steam, EA and Wine evidence. RuntimeInspector runs on a separate actor. Its file mapping and installed version results are informational and never select a cache destination or change launcher settings.

SessionMonitor shares one process sample across the library and stores only finished observations. The settings file remains separate. Test background capture with a disposable profile and the library window closed. Confirm the recorded layers and versions after restarting. Check that ambiguous exits stay unknown, older snapshots require review and incompatible snapshots cannot be restored. Preview the exported Markdown with custom titles, paths and invalid build strings in the input.

For live detection, test a disposable executable in a separate bottle. Confirm the device initializes, verify the loaded layer and process ID, quit, then confirm the live result clears. Check competing evidence such as DXVK with WineD3D support files and D9MT with the DXMT Metal bridge. Keep actual game files, logs and local profiles outside the repository.

To add compatibility, first add a fixture for a new executable, bottle setting or local override. Prefer generic rules. Add a Steam ID hint only when a title needs an explicit rendering executable. Cache writes require a defined file format, guarded destination and round-trip tests. Leave ambiguous formats read-only.

Both builds support reviewed edits to a limited set of Steam flags. The standard build omits managed launcher switching and private helper execution at compile time. The LOCAL_STAGEIN development flag is for an existing managed installation with local helper pins. Its optional adapter requires the two separately installed launchers, Python and a recognized Steam configuration. Never distribute private profiles, launcher files or hashes. No external helpers are invoked by the fixture tests.

## Verify launch isolation

Test a disposable macOS app and an FPS route with a harmless stand-in for Wine. Start from a shell with a disposable temporary folder. Confirm the child can still write to the macOS user temporary directory after the shell folder disappears. Repeat with the original folder already missing. Check Help → System Check. A failed write must block a new launch. Exercise the inspector with more than 40,000 regions and a late graphics module. A partial scan must remain unavailable.

Open the installed app from a clean shell outside the build workspace. Use the following after verifying the installed bundle and quitting the previous version.

```sh
(cd / && env -u S -u TMP -u TEMP -u CLANG_MODULE_CACHE_PATH -u SWIFTPM_MODULECACHE_OVERRIDE \
  TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)" /usr/bin/open -g "/Applications/Game Layers.app")
```

Before deleting a build folder, verify that no running app, launcher or Wine session still uses it. Leave any active session’s temporary folder in place until that session ends.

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

## Verify the expanded library

Use synthetic game apps, a MacNativeGames-style bundle, links to the same target and two Wine prefixes with the same name and Steam ID. Confirm the source filters, environment grouping, offline states and artwork. Hide and restore an app. Unlink a disposable prefix and verify its original registry and game files. Confirm that Wine entries never receive CrossOver edits, managed launchers or shader writes. Verify existing IDs after upgrading an older library.

Launch only a trusted disposable app for the handoff check. Compare the running process with the exact reviewed target, reject a second launch and confirm idle after normal exit. Replace a link or executable during review and verify the stale launch is rejected. Check app reports for private titles, paths and revisions. Exercise slow background checks on a ready configuration review and confirm that the buttons stay enabled until a blocker appears.

## Verify advanced diagnostics

Use a disposable library and synthetic .ips files with two macOS builds. Test exact paths, same-name games elsewhere, launcher-only crashes, inconsistent thread indexes, duplicated incidents, invalid image indexes and missing build data. Check both the default scan and selected files. Inspect the Markdown for paths, unknown DLL names, tokens, raw symbols, timestamps, offsets, notes and identifiers. Test unavailable folders, file limits and linked inputs. Keep real reports out of commits and screenshots.

Use synthetic Rockstar logs with different titles and executable paths, rotated duplicates and a timeout followed by the Phase Four marker. Only explicit window detection confirms a window. Check that a later window moves the timeout into history, and that no launcher text, tokens or window titles reach the summary.

Compare two Steam builds with manual tests, unknown exits and monitored sessions. Verify that changed manifests prevent stale build assignments and older sessions stay unassigned. Check Wine module boundaries and conflicting ranges. Compare baseline and target in both directions, including different sample sizes and no evidence. A faulting image or increased count alone cannot establish a cause.

## Verify advanced configuration

Use a disposable bottle and synthetic Steam profiles. Open Advanced Configuration (⇧⌘A) from the Library menu. Check the affected entry count, shared bottle, selected executable and account separately. Confirm that the editor starts with no selected Steam account. Exercise review, back, apply, rescan and restore on each section. Check light and dark appearances. Keep personal data out of screenshots.

- In a disposable CrossOver bottle, change the graphics preference, MSync and environment. Read the resulting values from a Windows process. Query the Wine AppDefaults key for a synthetic executable and check a second executable and global rules separately. Stop the test bottle before restoring. A saved preference alone cannot prove a renderer was loaded.
- Test two users, a second app and a repeated controller ID. Use an empty value, an absent key, supported flags, a known relative mod prefix and a custom wrapper. Verify that protected values never enter the editor or backup. Check that managed launchers stay protected in the local build.
- Check links, duplicate keys, damaged backups, a running client, a file that changes during review and a conflicting external edit after apply. Verify that restore preserves unrelated edits. Keep original configurations, profile identifiers and local paths out of reports and release assets.

With a long list of warnings, check that the waiting reason, Check Again and the confirmation for Quit CrossOver stay visible. Test the transition from CrossOver to a lingering Wine server and finally to idle. Verify that an unchanged draft survives, changed settings require a fresh review and nothing applies automatically. Use a disposable session for any quit test.

## Verify display management

Check ⇧⌘V with a disposable library and copies of supported profiles. Review both appearances, window modes, independent resolution slots, invalid dimensions, connected display presets and VSync availability. Confirm that preview and cancellation leave every file untouched. Apply a change, reopen the library and restore. Compare bytes including encoding, BOM, line endings and unrelated fields. Verify the original profiles and saves remain unchanged.

Test stale and competing edits, damaged backups, shared Documents, duplicate users, symbolic links, hard links, unavailable drives and running clients. Ensure no ordinary display change writes a registry. Check that display backups contain only the target fingerprint and display values. Confirm that restoring a previous change preserves unrelated edits.

Use an isolated Wine bottle for HiDPI. Check the scope warning and the running-session guard. Test an explicit RetinaMode value and inheritance in a recognized Mac driver section. Use a simple DPI-aware Windows program to read the desktop size before, after and following restoration. Distinguish a confirmed settings write or reported desktop size from in-game behavior. Keep all real profiles, registry files and probes out of the repository.

## Verify FPS Control

Use disposable Windows stand-ins for Steam and EA. Cancel a quit request, then confirm one client at a time. Verify the other client and an unrelated process keep running. Replace a client while its prompt is open and confirm the replacement receives no request. Check duplicate clients, another running game, a client in a different bottle and a client that declines to exit. Launch must stay blocked until all blocking processes exit.

Test Windows Steam and EA individually and together. Confirm that only detected clients are named. Save a target while blocked. In a disposable session, quit the blocking app and verify that the launch action unlocks automatically without launching anything. Check that periodic checks keep buttons steady and manual checks preserve the custom target and selected runtime. Confirm the action, guidance and saved target stay visible with Launch details expanded.

Use a disposable CrossOver bottle and a synthetic rendering executable. Choose a target with ⇧⌘L, save, rescan and confirm the same layer, runtime and limit are selected. Verify that the executable receives the expected setting only on an explicitly confirmed limited launch. Check queued frame settings separately on a compatible build. Record target delivery and observed presentation timing separately. Clear the preference and compare the game files, bottle configuration, shortcut and Steam options before and after.

Exercise an unknown runtime, unavailable drive, changed binary, stale preference, unreadable record, conflicting limiter and multiple Steam profiles. Use a test launcher that spawns a child process to check environment inheritance. Review both appearances and the warning about quitting clients before switching games. Keep test executables, personal profiles and timing logs outside the repository. A synthetic check cannot establish an in-game result.

## Check onboarding, hardware and updates

- Start with a disposable user profile. Confirm that the first scan opens Get Started once, existing libraries go straight to the game list, and Help can reopen the guide. Try an empty library, a library with games, a missing folder and a disconnected volume. Verify the Choose Folders action.
- Compare System Check with this Mac’s OS, architecture, memory, default Metal device and USB link. Refresh after reconnecting a drive. Check for a missing GPU or unknown family. Do not infer game support or transfer rates from these fields.
- Exercise the app on more than one Apple silicon generation when available. Record physical Macs and CI hosts separately from simulated device inputs. Check both appearances, a narrow window, a keyboard-only path and accessibility labels. Omit hardware identifiers, paths and accounts from public results.
- Check the public feed manually before and after publication. Verify the full tag, beta inclusion, stable-only mode, an unavailable response and retry. Confirm that the local variant warns about replacing launcher support. Automated tests use synthetic releases and never require internet access.
- Compare history with mixed Steam IDs, reused process IDs, EA evidence and a replaced log. Only the latest 2 MiB of each launcher log is indexed for the current scan. Exercise changing favorites, running state, search and selection together.

## Prepare a beta

1. Verify the bundle identifier, numeric version, build number, GameLayersReleaseTag, copyright and MIT license. Use the full prerelease version in the Git tag, release title and README links.
2. Run the checks in [Contributing](CONTRIBUTING.md) from a clean checkout. Build the public variant on Apple silicon with `LOCAL_STAGEIN` unset. Keep signing files outside the repository.
3. Review both appearances, narrow windows, disconnected libraries and custom entries. Confirm that toolbar buttons appear before customization and that the inspector opens and closes. Check Reduce Motion and Increase Contrast. Use synthetic data for screenshots. Exercise cache recovery only with disposable files.
4. Verify the architecture and run the same bundle check as CI. It inspects the signature, compiled icon and each Mach-O slice. The minimum must be macOS 27.0 and the linked SDK must match the selected Xcode SDK. Check for local paths and helper references. Build a read-only DMG containing just the public app, the Applications link and Finder presentation files. Verify both the mounted bundle and a copy from the disk image.
5. For an ad hoc signed test build, label the download as unnotarized in the README and release notes. Wait for CI on the exact commit, tag it and create a GitHub prerelease with the DMG as the sole uploaded asset. Publish its SHA-256 digest. Download the asset, compare it byte for byte and run the same disk image verification again.

Use a fresh output folder and a separate Python environment for packaging. The app and its users do not need these Python packages. The image script uses dmgbuild for the Finder layout and Apple tools for signing and verification.

```sh
unset LOCAL_STAGEIN SIGN_IDENTITY
out=$(mktemp -d "$PWD/dist-release.XXXXXXXX")
python3 -m venv "$out/packaging"
"$out/packaging/bin/python" -m pip install dmgbuild==1.6.7 ds-store==1.3.4 mac-alias==2.2.4
export PATH="$out/packaging/bin:$PATH"
./build.sh "$out/public"
app="$out/public/Game Layers.app"
./Tools/package-dmg.sh "$app" "$out"
image="$out/Game-Layers-macOS-arm64.dmg"
shasum -a 256 "$image"
```

Open the DMG and check the Finder layout. Keep Finder attributes off the signed app. After publishing, download to a new folder and run `cmp "$image" "$download"` and `./Tools/verify-dmg.sh "$download" "$app"` with the downloaded DMG path in `download`. Check the installed app separately. Never package the local build.

## Before a stable release

Check a second Mac, the minimum macOS version and the current shipping version. Exercise keyboard navigation, VoiceOver and a clean first launch.

Use a Developer ID Application identity, hardened runtime and secure timestamp. The build script reads `SIGN_IDENTITY` from the environment. Sign both the app and the final DMG. Submit the DMG with `notarytool` using a local Keychain profile. Wait for acceptance, staple and validate the ticket on the DMG, then verify it and recompute its digest. Verify Gatekeeper on a clean Mac.

[Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
