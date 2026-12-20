# Game Layers roadmap

Game Layers helps people run and troubleshoot games on Apple silicon. The beta milestones below describe what each release adds. Future targets may change as we test more games and Macs.

## Beta milestones

| Version | Focus | Available in the beta |
| --- | --- | --- |
| 0.5.0 | Compatibility Doctor | Findings, known-good snapshots and configuration differences |
| 0.6.0 | Compatibility profiles | Local play tests, tested configurations and recommendations |
| 0.7.0 | Runtime management | Installed versions, update checks, checkpoints and upgrade reviews |
| 0.8.0 | Game management | Favorites, artwork, library filters and launch shortcuts |
| 0.9.0 | Release readiness | Onboarding, hardware checks, manual update checks and drag-to-Applications disk images |
| 0.10.0 | [FPS Control](README.md#fps-control) | Per-game targets, conflict detection, launch-time graphics layer settings and optional low latency on supported builds |
| 0.11.0 | [Display management](README.md#display-management) | Resolution, fullscreen, windowed and borderless modes, VSync where supported, bottle-wide HiDPI and restore |
| 0.12.0 | [Advanced configuration](README.md#advanced-configuration) | Graphics layers, MSync, selected environment variables, per-executable DLL overrides and Steam flags with previews and local restore |
| 0.13.0 | [Advanced diagnostics](README.md#advanced-diagnostics) | Group macOS crash reports, inspect faulting images and Wine modules, and compare evidence across system, game and runtime builds |
| 0.14.0 | [Expanded library](README.md#expanded-library) | Discover and launch Mac game apps, check MacNativeGames work folders and inspect Steam and standalone games in other Wine prefixes |

## Display validation

Check each title with a copied profile. Confirm saved values, actual window behavior, image scaling, VSync and a clean relaunch separately. Test both built-in and external displays. The first beta covers Hot Pursuit Remastered, Heat, Unbound, Red Dead Redemption 2 and Elden Ring. Expand the supported formats as real configurations become available. HiDPI follows the scope of the Wine Mac driver and affects the entire bottle.

## FPS Control validation

The first 0.10 beta uses controls already present in the graphics layer. It requires no FramePacer installation. Users can save a target locally, review the CrossOver app and launch once with the requested settings. Turning the feature off and quitting the game and its clients returns the next launch to the existing configuration.

A target is a request. Verify the selected layer and actual pacing separately. D3DMetal and DXMT support is experimental. A launcher can ignore a request or pass it to other games in the same session.

| Initial validation target | What to check |
| --- | --- |
| Need for Speed Unbound | Try a 30 FPS target with D3DMetal and UNITE. Check game speed and pacing during driving. |
| Need for Speed Heat | Check a cold Steam and EA launch, driving, quit and relaunch without a second limiter. |
| Grand Theft Auto IV | Check 30 FPS and D9MT with FusionFix. Keep gameplay, cutscene and loading limits distinct. |
| Need for Speed Hot Pursuit Remastered | Preserve existing launch options and shader fixes. Check launch, gameplay and exit separately. |
| Elden Ring | Respect built-in limits and the supported launch path. Check for conflicting controls. |

These are test priorities. Inclusion does not establish compatibility. Further FPS work includes game-specific controls with backups and rollback, better evidence of active limits and research into an independent limiter for unsupported configurations.

## Planned milestones

| Target | Focus | Planned work |
| --- | --- | --- |
| 0.15.0 | Distribution polish | Brazilian Portuguese localization, automated UI tests, opt-in automatic updates that preserve local variants and automated release packaging |
| 1.0.0 | Stable release | Developer ID signing, notarization and validation across more Apple silicon generations, games and runtimes |

## Longer-term ideas

- Native Metal post-processing with effects similar to ReShade.
- A community compatibility database with opt-in contributions.
- Controller profiles and input management.
- Bulk shader cache management with individual recovery options.
- Separate categories for games and utilities.

See [Contributing](CONTRIBUTING.md) to report a result or propose a change. Keep private paths, logs, account details and saves out of public reports.
