# OpenNative Monitor

<img src="docs/images/icon.png" width="72" alt="OpenNative Monitor">

[简体中文](README_CN.md) · [Install](docs/INSTALL.md) · [User guide](docs/USER_GUIDE.md) · [FAQ](docs/FAQ.md) · [Privacy](PRIVACY.md) · [Release notes](docs/RELEASE_NOTES.md)

OpenNative Monitor is a native macOS system monitor prepared by OpenNativeLab for open-source release. It is free, runs locally, and has no ads or subscription. Open its menu bar item for live metrics, use the full dashboard to review historical data and diagnostics, or keep the Mini Monitor on screen. All three views share one sampler.

![OpenNative Monitor menu bar dashboard with synthetic demo data](docs/images/menu-dashboard.png)

*The documentation screenshots are offscreen renders of the app views with synthetic data. Live monitoring uses data read on your Mac.*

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

## Performance and privacy

Compare the same workload and sample cadence across three windows-closed, panel-open and windows-closed phases. Record elapsed time, CPU as a percentage of one logical core, memory footprint and sample counts. Offscreen rendering and desktop interaction have different costs. This branding and packaging pass reused the baseline performance evidence and ran targeted regressions.

Monitoring and storage stay on your Mac. No analytics upload or external services are required. The optional launch-at-login setting remains user-controlled. See the [privacy details](PRIVACY.md).

## Release status

OpenNative Monitor v1.7.0 (Build 8) is prepared for `OpenNativeLab/Monitor`. The [MIT draft](LICENSE) awaits copyright authorization and public release approval. See the [third-party notices](THIRD_PARTY_NOTICES.md).
