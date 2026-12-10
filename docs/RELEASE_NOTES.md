# OpenNative Monitor v1.7.0 (Build 8)

Local release candidate based on the frozen v1.7 Build 8 monitor. This build updates the product name, icon, project layout and distribution. The interface supports five languages, system language, live manual switching and English fallback. English and Simplified Chinese guides are included. It carries forward the menu bar dashboard, full dashboard, Mini Monitor, local diagnostic rules, application analysis, history and reports.

Internal windows reuse the bundled color AppIcon. The menu bar defaults to a monochrome bracketed N and labeled CPU, GPU and RAM readings with stable spacing. Existing display modes and selections remain available.

The archive is for Apple Silicon (arm64) and targets macOS 13 or newer. The original preferences domain and SQLite path remain in use. Quit any earlier copy before opening this candidate. Installation and rollback are documented in `docs/INSTALL.md` in the source repository.

The app is signed locally with an ad hoc identity. It has no Developer ID signature or Apple notarization. For downloaded copies, Gatekeeper may block launch. Building the source locally is an alternative. Sensor support varies by Apple Silicon model and macOS version. The version and SHA-256 should match the accompanying manifest.

Copyright © 2026 ParkBuilds. The original code, build scripts, tests and documentation are licensed under MIT. Official brand artwork and its derivatives use a separate brand assets license. Third-party materials retain their applicable terms. Keep the accompanying `LICENSE`, `BRAND_ASSETS_LICENSE.md` and `THIRD_PARTY_NOTICES.md` with this distribution.

The owner verified pause and resume on the installed Build 8. The confirmed pause window contained zero new metric records and zero new power records. After resuming, two metric records were written and the history started a new segment.

OpenNativeLab prepared this candidate for private review in the Monitor repository. Public release requires separate owner approval.
