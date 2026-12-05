# Streamsize

Streamsize is an open source app that helps households estimate the internet plan they actually need instead of automatically paying for oversized service tiers.

An early desktop-first Flutter MVP for helping households avoid overbuying internet service.

It combines:
- a lightweight local device scan
- a guided household usage questionnaire
- a rules-based recommendation engine

The goal is simple: help people understand when 100 Mbps, 300 Mbps, 500 Mbps, or gigabit service is truly justified.

## Screenshots

### Desktop onboarding and device scan

![Streamsize desktop onboarding and device scan](apps/client_flutter/assets/screenshots/streamsize-desktop.png)


## Project status

Streamsize is currently an early MVP.

Today, the project is best described as:
- desktop-first
- Flutter-based
- local-only processing
- open source and early in development

Current reality:
- the app UI is in place
- the recommendation engine is working
- real mDNS device discovery works on macOS, Windows, and Linux
- macOS/desktop development is the most mature path right now
- mobile support is planned, but not yet ready for public production claims

## Why this project exists

Internet providers often market larger plans than many households actually need.

In practice, the right plan depends more on:
- simultaneous 4K streams
- video calls
- work-from-home use
- gaming
- cloud backup
- security cameras
- peak-time usage

Streamsize is intended to give users a clearer and more honest recommendation.

## Features in the MVP

- guided onboarding flow
- desktop-first Flutter interface
- real local network device scan (mDNS) with a cached-results fast path
- household peak-usage questionnaire
- recommended download/upload plan tiers
- plain-English explanation of the recommendation
- **savings estimate** — tell the app what you pay today and it estimates whether you are overpaying, right-sized, or undersized
- **speed-test calibration** — an optional measured speed is factored into the recommendation's confidence and explains whether your current line is the bottleneck
- **transparent assumptions** — every number in the model is documented and shown in a "Why these numbers?" card
- shareable and exportable results (text share + PDF)

## Planned roadmap

### Near term
- improve the recommendation model and confidence scoring
- persist the optional current-plan answer across restarts
- improve accessibility and platform polish
- expand mDNS service-type coverage on the Windows/Linux Dart fallback

### Later
- Android support
- iOS support with platform-appropriate limitations
- optional router or helper integrations for better accuracy

## Tech stack

- Flutter for app UI
- Dart for core logic
- local package structure for recommendation logic and platform discovery

## Repository structure

```text
apps/client_flutter/           Flutter app
packages/core/                 Recommendation engine and domain models
packages/platform_discovery/   Discovery abstraction and current mock implementation
```

## Platform support

| Platform | Status | Notes |
| -------- | ------ | ----- |
| macOS | Best supported | Native mDNS device scanning via Swift plugin |
| Windows | Usable | mDNS scanning via pure-Dart fallback |
| Linux | Usable | mDNS scanning via pure-Dart fallback |
| iOS | Planned | Not yet ready |
| Android | Planned | Not yet ready |

> Streamsize is currently desktop-first, with mobile support planned as the product matures.

## Getting started

### Prerequisites

Install:
- Flutter 3.47+ (the app imports `package:material_ui`, which requires Flutter 3.47+; tested on 3.50 stable)
- Dart 3.13+ (included with Flutter 3.47+)
- Xcode for macOS development
- Android Studio if you later want Android builds

Check your setup:

```bash
flutter --version
flutter doctor
```

## Run the app on macOS

```bash
cd apps/client_flutter
flutter pub get
flutter run -d macos
```

## Run on another desktop target

List available devices:

```bash
flutter devices
```

Then run on the target you want:

```bash
cd apps/client_flutter

# macOS (recommended — includes automatic device scanning)
flutter run -d macos

# Windows
flutter run -d windows

# Linux
flutter run -d linux
```

### Windows and Linux notes

- The app runs fully on Windows and Linux, and **automatic network device scanning** works on both: macOS uses the native Swift mDNS plugin, while Windows and Linux use a pure-Dart mDNS fallback. If a scan finds nothing on your network, the scan step shows a clear prompt to add devices manually — the recommendation is still accurate.
- The Linux window title and app ID have been set to **Streamsize** / `com.streamsize.streamsize`.
- The Windows window title has been set to **Streamsize**.
- Window background colors match the app's warm theme on all three platforms.

## iPhone/iPad note

If Flutter tries to launch on a connected iPhone or iPad, you may need to enable Apple Developer Mode on the device.

If you only want to run on your Mac, use:

```bash
flutter run -d macos
```

## Tests and validation

### Flutter app

```bash
cd apps/client_flutter
flutter test
flutter analyze --no-pub
```

### Core package

```bash
cd packages/core
dart analyze
dart test
```

### Platform discovery package

```bash
cd packages/platform_discovery
dart analyze
```

## How recommendations work right now

The current MVP uses a transparent rules-based model. Every number it uses
lives in a documented `BandwidthAssumptions` class in `packages/core`, and
the results screen exposes them all in a "Why these numbers?" card.

Examples of inputs include:
- number of simultaneous 4K streams
- number of HD streams
- video calls
- remote workers
- online gamers
- security cameras
- large-download habits
- cloud backup usage

The engine then:
- estimates peak download demand
- estimates peak upload demand
- adds headroom
- normalizes the result into common plan tiers
- optionally calibrates confidence and narrative with a measured speed test
- optionally estimates savings against the plan you say you pay for today

This is intentionally simple and explainable.

## Privacy approach

The intended privacy model for Streamsize is:
- local-first processing
- no required account
- no packet-content inspection
- minimal metadata only for discovery/classification

## Contributing

Contributions are welcome.

If you want to contribute:
1. open an issue or discussion
2. fork the repo
3. create a branch
4. make changes
5. run the validators
6. open a pull request

Please keep contributions aligned with the project goals:
- honest consumer recommendations
- privacy-first local processing
- clear and explainable logic
- practical cross-platform support

## License

This project is licensed under the MIT License.
