# Source structure

Open `OpenNativeMonitor.xcodeproj` and select the shared `OpenNative Monitor` scheme. There are no external package-resolution steps.

| Path under `Source/` | Responsibility |
| --- | --- |
| Application | macOS entry point, lifecycle, windows and common service wiring |
| Collectors | System, process and device sampling |
| Sensors | Read-only hardware interface, private API adapter, capability and availability checks |
| Models | Energy and system reports |
| Storage | SQLite history, archive queries and directory size analysis |
| Diagnostics | Local rules, evaluation and alerts |
| Views | Shared dashboard, sections and charts |
| MenuBar | Menu dashboard |
| MiniMonitor | Mini window |
| Settings | Preferences and settings views |
| Utilities | Window placement, capture lease and brand drawing |
| Resources | Bilingual labels, bundle metadata, icon and license notices |

`Tests/` contains the existing test targets. Most hardware availability varies by model and OS. The public collectors continue to supply CPU, memory and other metrics when private sensors are unavailable. Build 8 specifically gates CLPC power counters to base Apple M4 on macOS 27.2. System power uses the independent SMC reading where available.

Monitoring uses monotonic time for counter differences and wall time for historical display. Baselines reset on sample discontinuities. Hardware records use Celsius, watts and RPM, rates are derived from consecutive valid samples, and optional fields carry missing or unsupported readings through the UI and reports. A diagnostic rule records its threshold and evidence. Associated processes are observations.

Storage and preferences keep the existing software identity for compatibility. The app's capture lease is located next to the database and serves versions with the shared bundle identifier. Internal legacy identifiers and executable recognition are documented in the [installation guide](INSTALL.md#upgrading-rolling-back-and-uninstalling).

## App icon

Xcode builds the macOS AppIcon set in `Source/Resources/Assets.xcassets`. Use a square PNG of at least 1024 px with a transparent outer margin. The generator scales the supplied artwork to standard macOS sizes. It keeps the image's alpha and does not crop or reinterpret the artwork.

```bash
icon_tool_dir="$(mktemp -d)"
swiftc Source/Utilities/OpenNativeBrand.swift scripts/GenerateIcon.swift -o "$icon_tool_dir/generate-icon"
"$icon_tool_dir/generate-icon" Source/Resources/Assets.xcassets/AppIcon.appiconset AppIcon-source.png
```

Review the resulting artwork, regenerate the README icon preview and rebuild the app and DMG after replacing the source.

## Localization

`AppLanguage` resolves the system or manual preference. English and Simplified Chinese remain at the existing call sites. The bundled `Translations.json` stores the Traditional Chinese, Korean and Japanese templates. Placeholders must keep the same numbered arguments. Use the selected locale for display formats and leave storage keys and machine-readable exports stable.
