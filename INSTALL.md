# Install CoreTelemetry

[简体中文](INSTALL_CN.md)

Use an Apple Silicon Mac running macOS 13 or newer. For source builds, install full Xcode and complete its first launch. The terminal installer and Xcode build require no project account or subscription. The release candidate was verified with Xcode 27.2 on macOS 27.2.1.

## 1. DMG

With the DMG and its checksum manifest in the same folder, verify the digest.

```bash
shasum -a 256 -c SHA256SUMS.txt
```

Quit any running copy of this monitor. Open the DMG in Finder, create or open `~/Applications`, and copy `CoreTelemetry.app` there. Eject the DMG and open the copied app. If a bundle with that name already exists, follow the upgrade steps below.

The app uses local ad hoc signing and has no Apple Developer ID signature or notarization. Gatekeeper may block downloaded builds. You can build locally from source if that happens. The seven-day provisioning expiry described for Xcode Personal Team device installs does not apply to this macOS ad hoc build. [Apple's signing documentation](https://developer.apple.com/library/archive/technotes/tn2206/) · [Personal Team provisioning](https://developer.apple.com/help/account/basics/about-your-developer-account/)

## 2. Xcode

Open `CoreTelemetry.xcodeproj` and choose the `CoreTelemetry` scheme and the native **My Mac** destination. In the scheme's Run action select **Release** for a release build. In target **Signing & Capabilities**, use **Sign to Run Locally** if the editor prompts for signing. Build, then show the product in Finder and copy it to `~/Applications` after quitting any running copy. You can also run the project tests with **Product → Test**.

## 3. Terminal

From the source directory:

```bash
./scripts/install.sh          # build and install to ~/Applications
./scripts/build.sh            # build only
open "$HOME/Applications/CoreTelemetry.app"
```

Use a native arm64 terminal. The scripts check the platform, Xcode, project and shared scheme. Build uses Release and local ad hoc signing. The installer verifies the bundle and its signature, checks for a running copy and uses a staging directory on the installation volume. It does not request administrator access or change system security settings.

```bash
app="$HOME/Applications/CoreTelemetry.app"
"$app/Contents/MacOS/CoreTelemetry" --version
"$app/Contents/MacOS/CoreTelemetry" --running-version
codesign --verify --deep --strict "$app"
```

## Upgrade, uninstall and rollback

The upgrade preserves the legacy `com.parkmonitor.app` bundle ID, preferences domain, window identifiers and `~/Library/Application Support/com.parkmonitor.app/history.sqlite3`. Both names share the same capture lease and history. Leave the Application Support directory and preferences in place. Quit the current monitor before switching versions. Use the app's **Back Up Database** action before installing if you want a separate copy.

- **Upgrade via terminal.** Use `./scripts/install.sh --replace` to save the existing CoreTelemetry bundle in a uniquely named backup folder under `~/Applications`. To install an already built app, pass `--app /path/to/CoreTelemetry.app`. The prior differently named bundle is preserved separately.
- **Upgrade via Finder.** After quitting, move the previous bundle to a separate backup folder before you copy in the new one. Recheck launch at login in Settings after switching bundle paths if you use that option.
- **Uninstall.** Turn off launch at login in the app if previously enabled. Quit and move the app bundle to Trash using Finder. Stored history and preferences stay in place.
- **Rollback.** Quit CoreTelemetry, move its bundle out of the install path and restore the previous bundle from your backup. Launch that bundle by its full path. The Build 8 database schema was kept for this packaging pass. Use the in-app backup first and review compatibility before rolling back to a build older than the frozen Build 8.

No GitHub account, Apple developer membership, sudo, or external service is required for the local build or installation.
