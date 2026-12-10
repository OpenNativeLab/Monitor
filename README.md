# OpenNative Monitor

<img src="docs/images/icon.png" width="72" alt="OpenNative Monitor">

[简体中文](README_CN.md) · [Install](docs/INSTALL.md) · [User guide](docs/USER_GUIDE.md) · [FAQ](docs/FAQ.md) · [Privacy](PRIVACY.md) · [Release notes](docs/RELEASE_NOTES.md)

OpenNative Monitor is a free macOS system monitor from OpenNativeLab. See live metrics in the menu bar, review history and diagnostics in the full dashboard, or keep the Mini Monitor on screen. All three views share one sampler. The app runs locally and has no ads or subscription.

![OpenNative Monitor menu bar dashboard with synthetic demo data](docs/images/menu-dashboard.png)

*Application views rendered offscreen with synthetic sample data. The running app reads live metrics on your Mac.*

[English](docs/images/menu-dashboard.png) · [简体中文](docs/images/menu-dashboard-zh-Hans.png) · [繁體中文](docs/images/menu-dashboard-zh-Hant.png) · [한국어](docs/images/menu-dashboard-ko.png) · [日本語](docs/images/menu-dashboard-ja.png)

[Menu bar](docs/images/menu-bar.png) · [Mini Monitor](docs/images/mini-monitor.png) · [Settings](docs/images/settings.png) · [About](docs/images/about.png)

## Features

- CPU and per-core utilization, GPU utilization, memory pressure and swap, storage and network activity.
- Read-only hardware monitoring for available temperatures, fans, frequencies, power and storage health.
- Application groups and usage rankings, local diagnostic rules and event history, and system reports.
- History graphs, CSV export, SQLite backup and retention, and coverage-aware energy estimates.
- Storage analysis restricted to a folder you select, with logical and allocated size estimates from filesystem metadata.
- Full dashboard, configurable menu bar dashboard and Mini Monitor in English, Simplified Chinese, Traditional Chinese, Korean and Japanese.

[Full dashboard preview](docs/images/overview.png) · [Source structure and metric definitions](docs/ARCHITECTURE.md)

## Requirements and compatibility

| Configuration | Status |
| --- | --- |
| macOS 13 or newer, Apple Silicon | Build target. Candidate built on macOS 27.2.1 with Xcode 27.2. Older macOS versions have not been checked in this pass. |
| Base Apple M4 | The frozen baseline was exercised on M4. The candidate was rebuilt and tested on the same architecture. Availability still depends on macOS and sensor access. |
| Other Apple Silicon and Mac notebooks | System collectors are enabled. Model-specific sensors, battery and peripheral readings need hardware verification. |
| Intel Macs | The v1.7.0 distribution is arm64 and does not run on Intel. |

Hardware interfaces may change with macOS. CPU temperature averages validated sensors, and the corresponding logical core is unknown. Core frequencies are cluster-level readings. NVMe SMART with zero critical warnings only describes the warning field. Energy reports integrate valid system power samples within continuous intervals and show coverage. Application group memory sums sampled footprints and can include shared pages. APFS clone-exclusive storage is unavailable.

## Install

[Download and install the DMG](docs/INSTALL.md#option-a-installing-from-the-dmg) or [build from source](docs/INSTALL.md#option-b-one-command-with-xcode). The candidate app is locally ad hoc signed. A downloaded DMG may encounter Gatekeeper restrictions. Building locally from reviewed source is available as an alternative.

## Permissions and privacy

Ordinary monitoring runs under your user account. Hardware availability depends on macOS and the model. Some sensors use private interfaces, and unavailable readings are shown as unavailable. Notifications require permission when enabled, and launch at login is optional.

Monitoring history stays on your Mac. The app includes no analytics upload. See the [privacy details](PRIVACY.md) and [metric sources and limitations](docs/ARCHITECTURE.md).

## Feedback

Use the [bug report template](.github/ISSUE_TEMPLATE/bug_report.md) or the [feature request template](.github/ISSUE_TEMPLATE/feature_request.md). See [security reporting](SECURITY.md) for suspected vulnerabilities.

## Release status

OpenNative Monitor v1.7.0 (Build 8) is prepared for `OpenNativeLab/Monitor`. Upload and public release require separate owner approval.

The original source code, build scripts, tests and documentation are licensed under [MIT](LICENSE). Copyright © 2026 ParkBuilds. The official icon and its derivatives have a separate [brand assets license](BRAND_ASSETS_LICENSE.md). [Third-party notices](THIRD_PARTY_NOTICES.md) describe the applicable upstream terms.
