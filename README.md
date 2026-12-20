# Game Layers

Game Layers brings [Mac games, MacNativeGames apps and Wine prefixes](#expanded-library) together with your CrossOver library. Find a game, check its installation, customize its banner and review local diagnostics.

For CrossOver games, open linked shortcuts, check graphics layers and
back up shader caches before changing your setup. Use Compatibility Doctor to investigate problems, record play tests and compare your settings with a setup that worked. [Advanced Diagnostics](#advanced-diagnostics) groups crashes and compares builds. Review runtime changes before upgrading CrossOver, set a per-game [FPS target](#fps-control), manage [display settings](#display-management) or review [advanced configuration](#advanced-configuration).

[Roadmap](ROADMAP.md) · [Release checks](RELEASING.md)

## Download

[Download Game Layers for macOS (DMG)](https://github.com/barrosgusta/game-layers/releases/download/v0.14.0-beta.2/Game-Layers-macOS-arm64.dmg)
· [Release notes](https://github.com/barrosgusta/game-layers/releases/tag/v0.14.0-beta.2)

The **v0.14.0-beta.2** download requires an Apple silicon Mac with macOS 27 or later.
Quit Game Layers if it’s open. Open **Game-Layers-macOS-arm64.dmg**, drag **Game Layers** onto **Applications**, then eject the disk image and open the app from Applications.

The beta uses ad hoc signing and has no Apple notarization. If macOS blocks the
first launch, see [Apple’s guidance on opening apps](https://support.apple.com/en-us/102445#openanyway).
You can also [build from source](#build-from-source).

**Upgrading from beta.1?** [FPS Control](#fps-control) now explains what’s blocking a launch and can ask Windows Steam or EA to quit. System Check verifies the temporary folder used for new launches. The inspector handles larger Wine sessions, and [Advanced Diagnostics](#advanced-diagnostics) distinguishes Rockstar Launcher window timeouts from game exits.

## Getting started

**Help → Get Started** shows how to connect a library, manage a game and check its configuration. New users see the guide after the first successful scan. An existing library opens directly. **Choose Folders** opens Settings. Changing a folder leaves the original files in place.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/welcome-dark.png">
  <img src="docs/screenshots/welcome-light.png" width="510" alt="Welcome to Game Layers with five example entries in two bottles and shortcuts for managing and checking a game.">
</picture>

Use **Help → System Check** to see the macOS version, architecture, memory, default Metal device and support for Metal 3 or 4. It also checks the Bottles and backup folders. A USB speed describes the detected link. A connected folder can still lack write access.

**Temporary folder** checks whether a new game can write temporary files. System Check creates and removes a small test file in your macOS account’s temporary folder. Game Layers repeats the check before opening a Mac app, a CrossOver shortcut or an FPS Control session. It supplies that folder even when started from a build shell with a different temporary location. If the write fails, the launch stops. Check free space and folder access, then refresh System Check. Already running clients keep their own environment. Save your work and fully quit the game, Steam and CrossOver before starting a fresh session.

### Check for app updates

Choose **Game Layers → Check for Updates**. A beta includes beta releases by default. Turn off **Include beta releases** to compare only with stable versions. This changes the comparison for the current check without another request. **View Release** opens the project’s release page on GitHub.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/updates-dark.png">
  <img src="docs/screenshots/updates-light.png" width="475" alt="Game Layers reports that the installed beta matches the newest release, with an option to exclude betas.">
</picture>

The app checks up to 100 public releases for uploaded Apple silicon disk images or earlier ZIPs. It compares numeric versions and beta numbers. An unavailable feed leaves the result unknown. Updates are manual. Review the notes and system requirements before installing. For CrossOver updates, use [Runtime Manager](#runtime-manager).

## Expanded library

Use **Add Game** (⌘N) to link a **Mac App**, a **Windows Game** or a **Wine Prefix**. Filter by source in the sidebar or choose **Group By → Environment** in the footer. Favorites, banners, installation checks, optional session monitoring and Advanced Diagnostics are available across the library.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/expanded-dark.png">
  <img src="docs/screenshots/expanded-light.png" width="670" alt="Misty Isles shows its MacNativeGames revision, work folder status, launch button and installation checks.">
</picture>

### Mac apps and MacNativeGames

Game Layers checks the system and user Applications folders and their immediate Games subfolders for game-category apps and MacNativeGames bundles. Links to the same app appear once. A category can include emulators and wrappers. It does not establish how an app renders. Use **Mac App** for an uncategorized game or an app stored elsewhere.

**Launch** (⌘Return) shows the app location for confirmation. Only open apps you trust. Game Layers rechecks the bundle metadata, executable details and availability of any recognized MacNativeGames work folder before asking macOS to open the app. It leaves builds, work folders and links in place. Session tracking matches the current user’s exact executable path. A launcher that starts a separate process can produce a shorter observation than the play session.

Control-click an app and choose **Hide from Library** to keep it out of the list. Use **Settings → Mac games** to restore automatic results or disable discovery. Link a manually added app again with **Add Game**. Reconnect an external drive and refresh with ⌘R if an app disappears.

### Other Wine environments

Select an existing prefix folder containing drive_c, system.reg and user.reg. Game Layers reads standard Steam installations and mapped libraries there. Choose **Windows Game** and select the environment for a standalone executable. The same Steam ID in separate prefixes gets independent library entries. Previously discovered Wine folders under the configured Bottles location keep their existing Steam entry IDs.

Start the game through its Wine manager. The prefix view shows local graphics clues and any matched libraries from a running game. **Settings → Wine prefixes → Unlink** removes the selected prefix link, its library entries and executable choices. Games, registries and saves stay in place.

Compatibility Doctor, profiles, shortcut links, FPS Control, display and configuration edits, runtime upgrade reviews and shader cache operations remain specific to CrossOver. The compatibility table below covers CrossOver.

## Compatibility

| Configuration | Detection | Cache management |
| --- | --- | --- |
| D3DMetal | Bottle preference, with a warning for local proxies | Per-executable cache directory |
| D9MT | Local D3D9 proxy with companion DLL or pipeline file | Single pipeline file |
| DXMT and DXVK | Bottle preference or matching configuration and proxy files | Inspection only |
| WineD3D and automatic mode | Bottle preference | Inspection only |
| Azimuth | Launcher executable | Inspection only |

The scanner recognizes standard Windows Steam installations inside bottles and mapped library drives. Redistributables are skipped. Other tools installed through Steam may be listed. An unrecognized backend remains visible. The displayed settings are evidence from files. Only a running process can establish which libraries actually loaded.

## Game management

Select a game and choose **Manage Game** (⇧⌘M) below its banner, in the Library menu or from the game’s context menu. The editor previews the banner. Save applies the changes and Cancel discards them.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/manage-dark.png">
  <img src="docs/screenshots/manage-light.png" width="570" alt="Manage Game for fictional Coastline Rally with a favorite star, a custom sunset banner and a linked CrossOver shortcut.">
</picture>

- **Favorites** — Click the star or press ⇧⌘F to toggle a favorite. Select **Favorites** in the sidebar to show just those entries. Two bottles with the same Steam game can have different favorites, banners and shortcuts.
- **Filters** — Combine source, status, bottle and graphics layer with requirements for shader backups, custom artwork or a linked shortcut. Search words can match different fields, including the title, bottle, executable, layer and Steam ID. The footer shows how many entries match. Clear the filters to return to the full library.
- **Banner artwork** — Choose a single JPEG, PNG or HEIC image up to 16 MiB and 60 megapixels. Game Layers creates a local JPEG copy up to 2,400 pixels on its longest side. Wide images work best. **Use Default** returns to local Steam artwork or the built-in banner without modifying your original.
- **Launch shortcuts** — Choose an existing CrossOver game shortcut (.app) for the selected bottle, often in the CrossOver folder inside your user Applications folder. Save, then click **Launch** or press ⌘Return and confirm the app to open. **Unlink** removes the association. Adding a game or choosing its Windows executable never launches it.

Choose only shortcuts you trust. The app checks the CrossOver Menu Helper layout, bottle name, explicit Steam IDs when recognizable, and the saved metadata and executable fingerprints. A shortcut can delegate to a separate file or launcher. Verify the target yourself, especially with multiple Steam accounts. If the app, bottle or executable path changes, review and link the shortcut again. Opening a shortcut hands it to macOS. Check the inspector or the game itself to verify what started.

## Advanced configuration

Select a game and choose **Library → Advanced Configuration** (⇧⌘A). You can also open it from the Graphics panel or the game’s context menu. Check the target above the editor before changing anything. The entry count includes games Game Layers can see. A bottle may contain other apps too.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/advanced-dark.png">
  <img src="docs/screenshots/advanced-light.png" width="616" alt="Advanced Configuration for the fictional Coastline Rally showing DXVK and MSync in the Racing bottle. Applying changes is locked while Wine is running.">
</picture>

| Section | Applies to | Controls |
| --- | --- | --- |
| Graphics | Every app in the bottle | MSync and the preferred layer. Choose Automatic, D3DMetal, DXMT, DXVK or WineD3D. |
| Environment | Every app in the bottle | Metal and DXVK HUDs, DXVK logging, D3DMetal MetalFX, DXMT NV extensions and D3DMetal or DXVK FPS limits from 10 to 360. |
| DLL Overrides | Every executable with the selected filename in the bottle | Wine load order for 12 common libraries. Prefer native or built-in, allow a fallback, disable a library or inherit the global rule. |
| Steam Options | One Windows Steam profile and app ID | Supported game flags, including window mode, graphics API, intro switches, width, height and refresh rate. |

**Inherit** removes an explicit setting. Clear an FPS field to inherit. **Automatic** lets [CrossOver choose a graphics layer](https://support.codeweavers.com/miscellanous/advanced-settings-in-crossover-mac-26). Check the loaded libraries after relaunch. Installed runtimes and games vary in which settings they honor. Check [FPS Control](#fps-control) before adding a second limit. DLL overrides can prevent a game or mod from starting. Use trusted libraries and change one setting at a time.

For **Steam Options**, choose the local profile yourself. The last four digits help distinguish profiles. Game Layers cannot determine the active account. The game must already have an entry in that profile. **Add Flag** lists supported switches. Numeric examples include `-w 1920 -h 1080 -refresh 60`. Check [launch option support](https://help.steampowered.com/en/faqs/view/7d01-d2dd-d75e-2955) for your game. Conflicting switches, arbitrary commands, custom launchers and unknown arguments block editing. For Heat and Unbound, a recognized relative `-dataPath` prefix stays intact when you add or clear flags.

### Review and restore

1. Quit the game, Windows Steam and EA. For Graphics, Environment or DLL Overrides, also quit CrossOver and all Wine sessions. Click **Refresh**.
2. Edit one section, choose **Review Changes** and check the target and each old and new value. **Back** returns to the draft. Switching sections or profiles discards unsaved edits.
3. Choose **Apply Changes**. Game Layers checks the installation, files, backup and running processes again, backs up the changed values locally and verifies the saved result. Relaunch the game yourself to check the effect.
4. To undo the last edit, return to the same section and target. Choose **Restore Previous**, review the differences and confirm **Restore Values**. Each apply or restore replaces the previous backup for that target and section. Unrelated later edits remain in place. If a saved value has changed externally, restore is unavailable.

**If Apply is disabled**, check the status above the buttons. It lists the game, clients, CrossOver or Wine processes still running. Closing CrossOver from the Dock can leave Windows apps running. Save your work and close games in all bottles. **Quit CrossOver** is available when a single running CrossOver app is identified for a bottle or DLL edit. Confirm to request a normal quit. Game Layers never force-quits processes.

The editor checks again every two seconds while waiting or reviewing and when you return to the app. Use **Check Again** in the review to recheck immediately. Background checks keep both review buttons steady. A blocker still disables **Apply Changes**, which rechecks the settings and running processes before writing. If only the running apps changed, your preview stays in place. If an app rewrote its settings as it closed, review the latest values. You still choose when to apply.

<img src="docs/screenshots/configuration-waiting-dark.png" width="616" alt="Review Changes showing a Metal HUD edit and a pinned warning with Quit CrossOver and Check Again.">

The editor leaves unrecognized values alone. Duplicate or ambiguous settings, linked files and unreadable backups can prevent changes. Use the original configuration tools for unsupported settings. Keep a separate backup before experimenting with a working bottle.

## Display management

Choose a game and open **Display Settings** in the game view, Library menu or context menu. The keyboard shortcut is **⇧⌘V**. Opening the editor only reads settings. The **Game** and **Bottle HiDPI** tabs apply separately.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/display-dark.png">
  <img src="docs/screenshots/display-light.png" width="580" alt="Display Settings for fictional Coastline Rally showing 1920 by 1080 borderless, VSync on and a previous windowed configuration available to restore.">
</picture>

### Game

1. Quit the game, Windows Steam and EA. Click **Refresh** to reread the profile. Refresh discards the preview.
2. Choose **Fullscreen**, **Windowed** or **Borderless**. Enter a width and height in pixels, or use **Presets**. Connected screens offer logical sizes and, where scaled, backing pixel sizes. These describe the current macOS desktop and can differ from the panel’s native pixel dimensions.
3. Set **VSync** if the profile supports it. Review the proposed values, choose **Apply** and confirm the change. The editor warns when a profile uses the Mac’s Documents folder. Other installations sharing that file will also see the change.
4. Relaunch the game to check the result. Borderless mode can use the desktop size. Games, launchers and cloud sync can override saved settings.

| Game | Settings file | Supported edits |
| --- | --- | --- |
| Need for Speed Hot Pursuit Remastered | config.NFS11Save | Resolution, display mode and VSync |
| Need for Speed Heat and Unbound | PROFILEOPTIONS_profile | Resolution, fullscreen mode and VSync. Render scale stays unchanged. |
| Red Dead Redemption 2 | system.xml | Resolution, window mode and VSync. The separate windowed dimensions are preserved when editing fullscreen. |
| Elden Ring | GraphicsConfig.xml | Window mode and its own resolution. Each mode keeps separate dimensions. |

The editor recognizes these Steam app IDs and the corresponding standalone game executables. It requires an existing, unambiguous profile inside the chosen bottle’s Windows user folders or a recognized Documents mapping. If a profile is missing, save the options in the game first. Unknown, duplicated or malformed settings stay read-only. Use in-game controls for other titles. The editor leaves save progress, mods, launch options, display refresh rates and macOS display settings alone.

### Bottle HiDPI

**This switch affects every Windows app in the bottle.** Check the bottle name and number of library entries first. Quit CrossOver and all Wine sessions before applying or restoring a change. Enabling HiDPI can expose higher resolutions. A game can also draw its interface too small. [CodeWeavers describes High Resolution Mode](https://support.codeweavers.com/en_US/advanced-settings-in-crossover-mac-26).

Game Layers reads the [Wine Mac driver](https://github.com/wine-mirror/wine/blob/master/dlls/winemac.drv/macdrv_main.c) section in the bottle’s user.reg. It changes only RetinaMode. **Default** means the key was absent in a recognized section. If the section is missing or unrecognized, use CrossOver’s own controls. A bottle can have HiDPI controls even when a game has no supported display profile.

### Restore a previous change

Each confirmed change saves one local backup of the prior display values, verifies the new file and updates the library. **Restore Previous** puts back the last saved values and keeps unrelated settings. A restore also saves the values it replaces. If an external change affects the tracked fields, restore is disabled. Refresh and review before making a new edit. Keep separate backups of games and bottles.

Compatibility Doctor, Known Good and play tests show saved display evidence. An older reference can show differences as newly recognized values become available. A verified write only confirms the saved file. Check fullscreen behavior, scaling and VSync in the game.

## FPS Control

Select a game and open **Performance → FPS Control** or press **⇧⌘L**. Game Layers uses the selected graphics layer’s own controls. FramePacer is unnecessary.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/fps-dark.png">
  <img src="docs/screenshots/fps-light.png" width="555" alt="FPS Control for fictional Coastline Rally with a 60 FPS target, a 16.67 millisecond frame interval and the DXVK launch setting.">
</picture>

1. Choose **30**, **40**, **45**, **60**, **90**, **120** or **Custom** for an integer from 10 to 360 FPS. Review the CrossOver app and graphics layer. Selecting a layer here only chooses which limit to request.
2. Choose **Save Limit** to store a new target for this installation. The header shows the saved target. You can save while the game or a client is running. Ordinary shortcuts and launches outside Game Layers skip the request.
3. If a client blocks launch, finish any downloads or cloud sync. Choose **Quit Steam…** or **Quit EA…** and confirm each client separately. These buttons appear only when Game Layers can identify the Windows client in this bottle and detects no running game there. If a button is missing or a client stays open, exit from the client’s own menu. FPS Control checks automatically and never force quits a client or starts a game on its own. **Check Again** also rereads the configuration and keeps valid edits.
4. Expand **Launch details** for the exact request and notes about account selection, launch options or VSync. When ready, choose **Launch with Limit** and confirm the app, bottle and target.
5. After play, quit the game and its clients. Choose **Off → Turn Off** to remove the saved preference. This leaves the game’s own limits intact.

**Steam games** start through the bottle’s Steam client with the selected app ID. Other games started by the same Steam or EA session may inherit the request. Quit both clients before switching games, changing the limit or returning to normal launches. A custom launcher can discard the setting. **Standalone entries** start the selected Windows executable directly, skipping shortcut arguments and custom launchers. Use this only when the executable supports direct launch. Choose only runtimes and games you trust.

| Detected layer | Request | Notes |
| --- | --- | --- |
| DXVK | `DXVK_FRAME_RATE` | Optional low latency where the DXGI queue setting is detected |
| D9MT | `DXVK_FRAME_RATE` | Requires a recognized local proxy. Check FusionFix limits first. |
| DXMT | `DXMT_CONFIG` with `d3d11.preferredMaxFrameRate` | Experimental for D3D11 |
| D3DMetal | `D3DM_MAX_FPS` | Experimental on builds exposing this setting |

**Low latency** requests one queued frame when the appropriate configuration keys are present. Leaving it off keeps the default queue behavior. Game Layers checks for common limiter processes, configuration entries and Steam options. Detection is incomplete. Avoid combining limits, especially with game-specific fixes. A changed game, client, bottle or runtime may require saving the target again.

A saved or requested FPS value is unverified. The displayed frame time is calculated from the target. VSync, refresh rate, game limits and the actual renderer can affect pacing. Timing varied in synthetic checks of D3DMetal and DXMT. Check the game itself before relying on a target. The app does not inject a limiter or measure FPS.

## Runtime Manager

Choose **Library → Runtime Manager** (⇧⌘R) or open it from the inspector. You can also add it to the toolbar. The manager works across the library without launching games or changing any runtimes.

### Installed

Expand a row to see version labels and short SHA-256 fingerprints. The scan covers CrossOver in the system and user Applications folders, additional CrossOver copies and Wine trees under CrossOver’s Runtimes folder, and local D9MT setups in the game library. It checks known files for Wine, D3DMetal, DXMT, DXVK, x87, the D3D9 proxy and its bridge. An installed file may be unused. A missing version marker leaves the build uncertain.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/runtimes-dark.png">
  <img src="docs/screenshots/runtimes-light.png" width="670" alt="Runtime Manager detects a newer CrossOver release and a change from D3DMetal 4 beta 3 to beta 4 in a sample library.">
</picture>

**Check for Updates** requests the [CodeWeavers Mac feed](https://www.codeweavers.com/xml/versions/cxmac.xml) only when you click it. It compares numeric CrossOver versions and builds. The request includes no library data. The check downloads no packages and cannot tell you whether a vendor build includes a particular patch. Review the [CrossOver release notes](https://www.codeweavers.com/crossover/changelog) separately. Wine and graphics components are tracked locally.

**Save Checkpoint** records one inventory on this Mac after confirmation. Refresh after an upgrade to see additions, missing entries, version changes and replaced binaries. A move can look like a removal and an addition. Reconnect offline games before replacing the checkpoint. The app checks the inventory and saved record again before saving. Removing the checkpoint leaves Known Good, play tests and shader backups intact.

### Upgrade Review

Select the installed app, then use **Compare With** to choose another detected copy or an unpacked CrossOver app. The table compares the two bundles without executing either. Refresh clears the comparison. The warnings cover missing components, minimum macOS requirements when available, different Wine or D3DMetal files and linked runtimes. Expand each game to review shared bottles, local graphics files, custom launch options and backup or retest guidance.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/review-dark.png">
  <img src="docs/screenshots/review-light.png" width="670" alt="Upgrade Review compares two sample CrossOver apps and flags a different D3DMetal binary before switching.">
</picture>

Keep a rollback copy of your app and bottles and test on a copy first. A checkpoint cannot restore files. The comparison samples specific binaries and metadata. It cannot certify a download, identify the active renderer or predict whether a game will run.

## Compatibility Doctor

Select a game and choose **Library → Compatibility Doctor** (⇧⌘D), the stethoscope in the toolbar or the link in Installation. **Findings** puts installation problems and incompatible shader backups first. Each finding shows the evidence and suggests what to check next. Refresh the Doctor after changing your setup. The inspection leaves games, bottles, Steam options and caches untouched.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/doctor-dark.png">
  <img src="docs/screenshots/doctor-light.png" width="630" alt="Compatibility Doctor for fictional Coastline Rally shows a graphics mismatch, a local graphics DLL and changes to CrossOver and display settings.">
</picture>

- **Graphics and exits** combine the inspector’s loaded libraries with local proxy candidates, selected Wine DLL overrides and recent game exits. A local DLL can belong to a mod. Check its origin before making changes. Several loaded graphics libraries leave the active renderer uncertain.
- **Steam and display** show how many local profiles have launch options for this game and which display settings are saved for supported games. The Doctor cannot identify the active Steam account. The Display Settings editor shows the mode code and VSync setting when available.
- **Storage and shader backups** distinguish blocked backups from those that need review. For a USB device that macOS can associate with the game volume, the Doctor shows the negotiated link and flags USB 2.0 or slower. This describes the connection only. No speed test runs. A disconnected mapped library can disappear from the game list. Reconnect it and refresh the library with ⌘R.

### Compatibility profiles

Select a game and choose **Library → Compatibility Profile** (⇧⌘P) or open **Profile** in Compatibility Doctor. After trying the game, choose **Record Test**, review the captured settings and confirm what happened. You can record successful play, play with issues, reaching the menu only or a failed launch. For **Played with issues**, select at least one issue, such as controls or a crash on exit.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/profile-dark.png">
  <img src="docs/screenshots/profile-light.png" width="650" alt="Coastline Rally has controls and exit issues. The profile compares the current DXVK setup with an earlier successful D3DMetal test.">
</picture>

- **Settings guidance** compares the current layer, MSync and available runtime versions with a successful setup or Known Good for the same installation and Steam build. A custom entry may have no build number. The app suggests checks and leaves settings untouched.
- **Your tests** shows the latest result for each set of recorded values alongside earlier tests. Expand a result to see its notes and what changed. A newer failure supersedes a success with the same settings. If no record matches the current configuration, try the game again before drawing conclusions.
- **Session evidence** summarizes up to 20 observations across setups. Loaded libraries and clean exits cannot establish playability. A separate [published Hot Pursuit Remastered test](https://github.com/barrosgusta/d3dmetal-stagein-fix/blob/v0.1.0-beta.1/docs/architecture.md#hot-pursuit-gameplay-test) appears only for the matching Steam executable and build 10351285. It has no effect on your local result.

Each game has a local file in **Compatibility Profiles** beside Library.json. The app checks the configuration and history again before saving. At the 2 MiB limit, choose an older test to remove. **Remove Test** asks for confirmation and leaves Known Good and session history intact. Notes are plain text. Keep sensitive information out of them. Diagnostic exports omit your test records.

### Known-good snapshots

After testing a working setup, open **Known Good → Mark as Known Good**. Confirm that you tested the game and optionally describe what you played or how stable it was. Each game has one local reference. Open the Doctor again to compare the current values with that reference.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/known-good-dark.png">
  <img src="docs/screenshots/known-good-light.png" width="630" alt="Saved and current values for CrossOver, MSync and resolution in a fictional game.">
</picture>

The comparison covers available Steam and macOS builds, installed CrossOver, Wine and graphics components, bottle settings, display, USB link and shader cache compatibility information. Short digests indicate changes to the installation location, selected proxy and configuration files, DLL overrides, supported graphics environment variables and Steam launch options. Unknown values can mean evidence was unavailable. A difference alone cannot explain a regression.

**Replace** requires a new confirmation and replaces the notes too. The trash button asks before removing the reference. The app checks the installation and saved record again before writing. If either changed, refresh and review the new values. Reconnect offline games before saving. Snapshots compare settings only. They cannot restore files or verify stability.

Game Layers saves these records in the **Known Good** folder beside Library.json, separately from shader backups and sessions. The app excludes raw launch options, profile names and installation paths from the captured settings. Notes are local plain text. Keep private information out of them. Diagnostic export omits snapshots, notes and digests.

## Advanced diagnostics

Select a game and choose **Library → Advanced Diagnostics** (⇧⌘I). You can also open the sheet from Installation or the game’s context menu. **Refresh** rereads the evidence. This review runs locally on demand.

### Crash reports and recent exits

- **Crash Reports** groups [macOS crash reports](https://developer.apple.com/documentation/xcode/interpreting-the-json-format-of-a-crash-report) by match confidence, exception, first faulting frame image and available image offset. Expand a group for occurrence times. A faulting frame identifies where execution stopped. Investigate the call stack and recent changes before blaming that module.
- A matching process path or one matching Windows executable image in a Wine host can link a report to a game. Name-only matches stay separate. The path can be shared across installations. A Wine process without game evidence is insufficient. Unknown or conflicting frames stay unattributed. Unrecognized module names appear as **Other image**.
- The scanner checks this user’s DiagnosticReports folder and its Retired subfolder for Apple crash reports in two-part JSON .ips format (type 309). **Add Reports** prioritizes selected local .ips files for this review. **Clear Selection** forgets the selections and leaves the files in place. The scan covers up to 128 files, 8 MiB each and 64 MiB total. It skips linked, malformed and oversized files, counts duplicate incidents once and excludes conflicting copies.
- **Recent Exits** groups up to five launcher records by exit code and available Wine module evidence. Wine attribution requires a single nearby access violation and a unique module range containing the fault instruction. Windows exits and macOS reports are separate evidence. A nonzero exit alone cannot establish a crash.
- **Rockstar Launcher** appears in Recent Exits for matching Red Dead Redemption 2, Grand Theft Auto IV and GTA V launch records. It shows up to five attempts from the current log and nine rotations in the bottle’s Documents mapping. The title and Windows executable path must match. The scanner skips ambiguous folders, linked log files and files over 2 MiB. A 60-second timeout means the launcher did not find a window in that interval. A detected window may be a warning dialog. Compatibility Doctor flags the latest matching timeout and distinguishes earlier timeouts after another launch. These events stay out of exit counts, comparisons and exports.

### Compare builds

Choose a source, a baseline and a target. The newest observations appear first. The arrow button swaps the two builds.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/comparison-dark.png">
  <img src="docs/screenshots/comparison-light.png" width="700" alt="Two fictional macOS builds compared by crash counts for dxgi.dll and D3DMetal.">
</picture>

| Source | Evidence used |
| --- | --- |
| macOS | Path-matched reports with a recorded system build. Compares exception and image label across builds because offsets may move. |
| Steam | Monitored sessions with a verified game build at first observation and manual play tests recorded for this installation. |
| Wine and D3DMetal | Completed sessions with the corresponding observed runtime version. |

The comparison shows available sample sizes, unknown exits and changes in recorded counts. A signal seen only in the target merits a retest. Different play time, test coverage, report retention and simultaneous changes can all affect counts. Earlier sessions without build data stay unassigned. To gather more evidence, use [session monitoring](#session-history) or record [play tests](#compatibility-profiles).

**Preview Summary** shows the Markdown before copying or saving. It includes aggregated path matches, known module labels, exit codes and build counts. It omits possible matches, timestamps, offsets, symbols, identifiers, raw filenames and paths, notes and manual test results. The report scan creates no local crash database and uploads nothing.

## Runtime and diagnostics

- **Configured** shows the result of inspecting local settings. **Loaded** checks the selected game while Game Layers is active. Start the game normally and return to Game Layers. The panel refreshes every six seconds. It checks the mapped executable path before displaying a process ID and graphics libraries. If multiple processes match, the app reports ambiguity. A loaded module alone cannot prove which library rendered a frame.
- Open the **Inspector** from the toolbar or choose **Details** in Graphics. Expand **Installed runtimes** to see CrossOver apps under Applications, their Wine and graphics components, and x87-capable runtimes in CrossOver’s local Runtimes folder. The GPTK number is the D3DMetal framework version. A short SHA-256 string identifies a D9MT proxy build. An installed sidecar indicates x87 capability only.
- **Recent Exits** summarizes the last five recorded exits for a Steam entry. It matches Steam process IDs and the rendering executable, merges nearby EA records with the same filename and exit code, and shows elapsed time when both Steam timestamps exist. An EA-only row has no Steam duration. A matching Wine page fault can add an instruction address. Repeated codes or addresses help narrow an investigation. They cannot establish the cause or the point during play when a failure occurred.

### Session history

Turn on **Monitor in Background** in the Library menu, the sidebar footer or Settings. This setting applies to the entire library. It starts off disabled. You can close the library window and use the menu bar to see running games, reopen the library or stop monitoring. Quit Game Layers to stop the process. The switch remembers your preference the next time you open the app.

Game Layers samples the library about every six seconds. It saves up to 20 completed observations per game in a local Sessions.json file beside Library.json. Each observation contains an approximate time span, the graphics libraries seen, available runtime versions and the numeric Steam build when the manifest agrees with the selected installation at first observation. A nearby, unambiguous log entry can supply the exit code. **Exit unknown** means there was no reliable match. Very short runs can fall between samples. Stopping monitoring or quitting during a game discards the unfinished observation.

Use **Settings → Clear Session History** to remove these observations. The separate **Recent Exits** panel reads existing launcher logs, which stay in place.

### Diagnostic export

Select a game and choose **Library → Export Diagnostics** (⇧⌘E). Review the Markdown, then choose **Copy Markdown** or **Save As**. The report includes numeric Steam app and build IDs when available, graphics settings, runtime versions, cache counts and up to five observed durations and exit codes. It omits paths, process IDs, machine and account names, custom titles, exact timestamps, device fingerprints and raw logs. Nothing is uploaded.

The live checks were exercised with disposable Direct3D 11 programs using D3DMetal, DXMT, DXVK and WineD3D, and a 32-bit Direct3D 9 program using D9MT on an x87-capable Wine runtime. These were checks of module detection on one Mac. Individual titles and other runtime layouts can differ.

The automated tests use synthetic bottles, Steam libraries and cache files.
Compatibility with a particular game depends on its install layout and runtime.
[Report a result](https://github.com/barrosgusta/game-layers/issues/new?template=compatibility.md)
if a game is missing or its graphics layer looks wrong.

## Screenshots

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/game-layers-dark.png">
  <img src="docs/screenshots/game-layers-light.png" width="940" alt="The game detail pane for Coastline Rally shows a D3DMetal installation, session history, cache compatibility and a summary of recent exits.">
</picture>

[Dark mode](docs/screenshots/game-layers-dark.png) · [Light mode](docs/screenshots/game-layers-light.png)

All screenshots use a fictional game and sample data. The overview above shows the 0.4 library layout. The Doctor and Known Good examples show 0.5. The compatibility profile shows 0.6 and Runtime Manager shows 0.7. The Manage Game example shows 0.8. The welcome and update screens show 0.9. Runtime versions and fingerprints in the examples are illustrative.

## Use

1. Open Game Layers. By default it checks Applications and the current user’s CrossOver Bottles folder. Use **Settings** (⌘,) to select a different folder or backup destination.
2. Browse by environment, graphics layer, bottle or prefix, or search for a title, Steam app ID or executable. Press **⌘R** after moving a game or reconnecting a drive.
3. For standalone games, use **Add Game** (⌘N) and choose a Mac app or a Windows executable and its environment. For a Steam game with several executables, use **Edit Entry** to choose the one that renders the game.
4. Customize the toolbar by Control-clicking it and choosing **Customize Toolbar**. Use the footer to group the sidebar or show all games together. Widen the window for a two-column layout.
5. Select **Run Checks** to check installation files. Launch a Mac app or linked CrossOver shortcut after confirmation. Open other games in their usual launcher.

## Shader cache backups

Quit the game first. Game Layers hashes files before and after copying. Restoring a different, nonempty cache first backs up the current copy. The app checks for running processes, shared cache paths, symbolic links, changed Steam builds and mismatched metadata. When a compatible backup already holds identical data, Game Layers verifies the stored files again and reuses that copy.

New snapshots record the macOS build, a hash of the default Metal device identity and a graphics runtime fingerprint. For D9MT this covers the local proxy and companion when present. For D3DMetal it uses the installed framework when a single build can be identified. These checks describe the environment at backup time. They cannot prove which runtime originally generated the shaders.

A known mismatch blocks restoration. Older backups, competing frameworks, local overrides or incomplete hardware information may require a manual compatibility check. Use **Restore Anyway** only after confirming the backup suits the current setup. The same file integrity checks still apply.

Backups contain shader data only. Keep game saves separately. Changing the backup folder leaves earlier snapshots in their original location. The default is the Backups folder under the user's Game Layers application support directory.

## Build from source

Use macOS 27 or later with Xcode 27 and Swift 6.4 or later. Open Package.swift in Xcode, or run the following in Terminal.

```sh
swift test
./build.sh
open "dist/Game Layers.app"
```

The build script compiles the layered icon with the Xcode asset compiler and checks the linked SDK and deployment target in the signed executable. It targets the build Mac's architecture and creates a locally signed bundle. Specify a new output directory for a second build. The default build has no third-party package or Python dependency. Only Advanced Configuration can write supported Steam flags in the public build.

## Privacy and distribution

Library.json stores manually selected app and Wine prefix locations, discovery preferences and hashed identifiers for hidden apps. These stay local. Hiding an app keeps its favorites and artwork. Automatic discovery reads app metadata without launching apps. Exported reports exclude app and prefix paths, MacNativeGames revisions and original bundle metadata.

The **Game Management** folder beside Library.json holds per-entry favorites, FPS targets and launch fingerprints, custom banner copies, the local path of any chosen shortcut and verification fingerprints. The app reads the shortcut’s metadata locally and stores no raw launcher command. Diagnostic exports omit game management preferences. Removing a custom library entry also clears its local banner copy, favorite, FPS preference and shortcut link. The original files stay in place.

The **Configuration Backups** folder beside Library.json stores the previous and replacement values of changed settings, including supported Steam flags, and a hash identifying the target. These records exclude full configuration files, account names, raw paths, mod prefixes and custom commands. They stay out of diagnostic exports.

The **Display Backups** folder beside Library.json holds the previous and replacement display values and a hash identifying the target file. It excludes raw paths, unrelated options, registry contents and user names. Display backups stay out of diagnostic exports.

RuntimeCheckpoint.json sits beside Library.json. It stores component versions, fingerprints, source categories and hashed locations. It excludes app names, game titles, raw paths, Steam options and notes. Diagnostic exports omit the checkpoint. Runtime Manager uses a temporary network session for the manual CrossOver check. It sends no account, path, fingerprint or installed version to the feed.

The app update check uses an ephemeral connection to the public GitHub Releases API only when requested. It sends no stored credentials, library data or installed version. The comparison happens locally. Opening a release or the guide sends you to GitHub in your browser. System Check runs locally and its results stay out of diagnostic reports.

The application reads local installation records, display preferences for supported games, process names, mapped file paths for matching processes under your user account, local Steam artwork and recent logs. The app reads file metadata without attaching a debugger. It looks for Wine fault records in nearby game-folder backtrace files and, for Hot Pursuit, local diagnostic logs. Settings, chosen paths and backups stay on the Mac or the storage you choose. No account, telemetry or remote artwork service is required. Review paths and identifiers before posting diagnostics.

Game Layers is an independent project. The download includes no Windows game assets, vendor runtimes or compatibility patches.

## Contributing

[Report game compatibility](https://github.com/barrosgusta/game-layers/issues/new?template=compatibility.md) or see [Contributing](CONTRIBUTING.md) for the test commands and guidelines. [Development and release checks](RELEASING.md) covers the architecture and packaging process.

## License

[MIT](LICENSE)
