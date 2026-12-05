# Changelog

All notable changes to Streamsize are documented here.

## [Unreleased]

### Added
- **Savings estimate** — optional "what do you pay today?" question on the usage step (current tier + monthly price); the results screen shows whether you are overpaying, right-sized, or undersized, with an estimated \$/mo and \$/yr saving based on typical ISP tier pricing. Savings are included in the share text and PDF export
- **Speed-test calibration** — a measured download speed is now fed back into the recommendation: it appears as a reason, raises confidence (a measurement beats a declaration), and the results screen explains whether your current line already meets the recommendation or is the bottleneck
- **Documented assumptions ("Why these numbers?")** — every constant in the recommendation model now lives in `BandwidthAssumptions` with its rationale and source (Netflix/YouTube/Zoom published bitrates, 30% headroom, ~\$15/tier-step price delta); the results screen has an expandable card listing them all
- **Broader device discovery** — Roku (`_rokus._tcp`), Sonos (`_sonos._tcp`), and printers (`_ipp._tcp`, `_printer._tcp`, `_pdl-datastream._tcp`, `_uscan._tcp`) are now classified on macOS (Swift plugin) and Windows/Linux (pure-Dart fallback); new `DeviceCategory.printer`
- **macOS build job in CI** — desktop build verification on `macos-latest`
- **Scan results persistence** — last scan + user category corrections persist to a local JSON cache keyed by network; return visits render cached results immediately while a background refresh runs (closes TODOS: scan results persistence)
- **Rescan network button** — explicit refresh affordance on the device review step
- **Speed test endpoint smoke test** — session-cached HEAD probe of the Cloudflare endpoint; on failure the app skips Cloudflare measurement (download falls back to OVH) and shows "Speed test endpoint unavailable" instead of a generic error (closes TODOS: speed test endpoint versioning)
- **Re-enabled end-to-end widget test** for the full onboarding flow, including "Start over" reset and manual-device sidebar count (closes #19; regression cover for #12 and #13)

### Changed
- **`main.dart` decomposed** — intro panel, flow card, welcome/devices/usage steps, and shared widgets (metric tile, feature chip, category icon, ambient glow) moved into `lib/widgets/`; `main.dart` drops from ~1,860 lines to ~700 and now focuses on flow state
- **`MockDiscoveryService` is `@visibleForTesting`** — it can no longer be wired into a production scan path by accident
- **Independent-review hardening** — savings are only claimed when the cheaper tier's upload capacity covers the household's upload demand, and a blocked downgrade is surfaced as "check upload speed before downsizing" instead of a misleading right-sized claim; a speed-test measurement promotes confidence only with substantive device/usage evidence (a line speed says nothing about demand); mDNS scans deduplicate devices advertising multiple service types (printer on `_ipp`+`_printer`, Sonos on `_sonos`+`_airplay`); the below-recommendation calibration note is framed as a hint, not a diagnosis; the current-plan question offers common non-round tiers (50, 200, 940 Mbps); upgrade flags compare the plan's speed against the household's *modeled* download demand (not the rounded-up tier), so a 200 Mbps plan that covers a 155 Mbps peak is not called undersized just because the purchasable tier is 300, while a 940 Mbps plan is still not flagged against the 1000 Mbps tier (near-equivalence tolerance); and matched-tier plans carry an upload caveat when the household declares upload drivers and no measured upload speed establishes adequacy (the app's speed test now feeds its upload measurement into the savings estimate); and the price field rejects NaN/Infinity input

### Fixed
- **Retained-scan staleness warning** — when a refresh fails but the previous device list is still verified for the current network, the device step now shows a "Showing your last scan" warning instead of silently presenting retained devices as current
- **macOS mDNS browser failures propagate** — the native plugin now reports an `NWBrowser` failure as a failed scan instead of returning a partial device list that could replace and persist over valid cached results
- **Migrated to `package:material_ui`** — Flutter 3.50 stable deprecates `package:flutter/material.dart`, which failed the `--fatal-infos` CI analyze gate on every open PR; the app now imports the official successor library (material_ui ^1.12.0) and declares the matching `sdk: ^3.13.0` constraint
- **Speed-test isolate resource cleanup** — http clients created inside isolate entry points are now always closed (part of #16)
- **Stale macOS-only scan messaging** — in-app empty state and README now reflect Windows/Linux support via the pure-Dart mDNS fallback (closes #14)
- **Invisible ink splash** on the cloud-backup switch — wrapped in a transparent Material so tap feedback paints above the card background
- **Concurrent cache read + discovery** — persisted scan no longer blocks the first network scan; a late cache read can't overwrite fresh results

## [0.1.0.0] - 2026-04-01

### Added
- **mDNS device discovery** — uses NWBrowser (replacing deprecated NetServiceBrowser) to scan the local network for Apple TVs, Chromecasts, AirPlay speakers, HomeKit accessories, SMB shares, and NAS devices
- **NAS device support** — new `DeviceCategory.nas` type; NAS devices add +10 Mbps download and +5 Mbps upload to the recommendation
- **Manual device add** — bottom sheet lets users add a device by category when mDNS can't see it (smart TVs, consoles, tablets, etc.)
- **Confidence badge** — recommendation result shows a scored confidence badge (High/Medium/Low) based on how many devices were detected
- **Speed test** — one-tap speed test on the results screen so users can compare their current plan against the recommendation
- **Shareable results** — share button on results screen lets users send their recommendation summary via any system share target
- **Empty state** — devices step shows a friendly empty state with a manual-add prompt when no devices are found
- **Streamsize guide tooltip** — badge on results screen explains the recommendation confidence model

### Changed
- Color palette unified to warm terracotta (`#E07A5F`) — removed violet `#7C5CFC` that was leaking into step bubbles and progress bar
- Border radius normalized to a consistent tier scale (16/24/28/36/999)
- "Done" button on final step relabeled to "Start over" and now correctly resets the flow

### Fixed
- Overflow crash on results screen — `_ResultNarrativeCard` title row now wraps with `Expanded`
- `MissingPluginException` on launch — `StreamsizePlugin.swift` wired into `MainFlutterWindow.swift`
- mDNS callbacks stabilized — `DispatchGroup.leave()` only called from the 5-second `asyncAfter` guard, never from `browseResultsChangedHandler`
