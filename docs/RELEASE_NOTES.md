# OpenNative Monitor v1.7.0 (Build 8)

[简体中文发布说明](https://github.com/OpenNativeLab/Monitor/blob/main/docs/RELEASE_NOTES_CN.md)

OpenNative Monitor is a free, open-source, native macOS system monitor for Apple Silicon. Check live readings from the menu bar, open the full dashboard for more detail, or keep the compact Mini Monitor on screen. Monitoring data and history stay on your Mac. There are no accounts, ads or subscriptions.

## What you can do

- Track CPU and GPU usage, memory pressure, disk activity and network traffic. See temperatures, fan speeds and power where your Mac provides readings.
- Find apps using the most resources, review local diagnostic events and compare readings over time.
- Export history to CSV, back up the local database and view energy estimates based on available power readings.
- Use the interface in English, Simplified Chinese, Traditional Chinese, Korean or Japanese.

## Requirements

The DMG requires an Apple Silicon Mac (arm64) and macOS 13 or newer. This release was tested on Apple M4. Sensor availability varies by model and macOS version. Intel Macs cannot run this build.

## Install

1. [Download the v1.7.0 DMG](https://github.com/OpenNativeLab/Monitor/releases/download/v1.7.0/OpenNative-Monitor-1.7.0-arm64.dmg). Use the accompanying `SHA256SUMS.txt` to check the download.
2. Open the DMG and drag **OpenNative Monitor.app** to your Applications folder. Quit any previous copy before replacing it.
3. Open the app from Applications and click its icon in the macOS menu bar.

The direct link is public once the repository and release are public. While the release is a private draft, sign in with repository access and download from **Assets** on the draft page. The public link can return 404 until then.

The app uses a local Ad Hoc signature. It has no Apple Developer ID signature or Apple notarization, so Gatekeeper may block it on first launch. See the [Installation Guide](https://github.com/OpenNativeLab/Monitor/blob/main/docs/INSTALL.md) for checksum verification and Apple's per-app security guidance, or [Build and Customize with Xcode](https://github.com/OpenNativeLab/Monitor/blob/main/docs/XCODE_GUIDE.md) for the GUI workflow.

## License

Copyright © 2026 ParkBuilds. Original code and documentation are MIT-licensed. Official artwork has a separate brand assets license. See the accompanying `LICENSE`, `BRAND_ASSETS_LICENSE.md` and `THIRD_PARTY_NOTICES.md` files.
