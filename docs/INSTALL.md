# Install OpenNative Monitor

[简体中文](INSTALL_CN.md) · [Build and Customize with Xcode](XCODE_GUIDE.md) · [User guide](USER_GUIDE.md) · [FAQ](FAQ.md)

Use an Apple Silicon Mac with macOS 13 or newer. Check the chip under Apple menu → About This Mac. The supplied DMG is arm64. The Xcode version you install must support the version of macOS on your Mac.

```mermaid
flowchart LR
    A["Select an installation method"] --> B["DMG · Copy the app in Finder"]
    A --> C["Source ZIP · Build and install in Terminal"]
    B --> D["Open from your user Applications folder"]
    C --> D
    D --> E["Find the N icon in the menu bar"]
```

## Option A. Installing from the DMG

1. From the [v1.7.0 release page](https://github.com/OpenNativeLab/Monitor/releases/tag/v1.7.0), download **OpenNative-Monitor-1.7.0-arm64.dmg** and **SHA256SUMS.txt**.
2. Verify the files from Terminal. If you downloaded them elsewhere, open that directory first.

   ```bash
   cd "$HOME/Downloads"
   shasum -a 256 -c SHA256SUMS.txt
   ```

3. Quit any running copy of the monitor using **Quit** in its menu bar panel. Double-click the DMG in Finder.
4. Open your user Applications folder. Press **Shift–Command–G** in Finder and enter `~/Applications`. If Finder cannot find it, create the folder first.

   ```bash
   mkdir -p "$HOME/Applications"
   open "$HOME/Applications"
   ```

5. Copy **OpenNative Monitor.app** from the mounted image into that folder. Eject the image and open the copied app. Follow the per-app security steps below if macOS blocks it.

The default menu bar shows the bracketed N with CPU, GPU and RAM. The expanded panel shows the same color icon as the installed app. The image below is an offscreen render of the app with sample data. Existing menu bar preferences still apply.

![The OpenNative Monitor menu bar panel after launch, with labeled example data](images/menu-dashboard.png)

Public links work once the repository is public and the release is published. While it is a private draft, a signed-in user with repository access can download from the draft's **Assets** section. A 404 on the public link can reflect this access state.

## Option B. One command with Xcode

1. Download **Source code (zip)** from the v1.7.0 release page and unzip it in Finder. You can also use a local source checkout. A GitHub account and Swift knowledge are unnecessary.
2. Open Terminal. Type `cd `, drag the unzipped folder from Finder into the Terminal window, and press Return. The folder should contain `OpenNativeMonitor.xcodeproj`.
3. Quit any running monitor. Run:

   ```bash
   ./scripts/install.sh
   open "$HOME/Applications/OpenNative Monitor.app"
   ```

   The script builds Release, verifies its Ad Hoc signature, then installs to your user Applications folder. Build only with `./scripts/build.sh`. For the GUI workflow, see [Build and Customize with Xcode](XCODE_GUIDE.md).

## Option C. Set up Xcode from scratch

1. Install full [Xcode from the Mac App Store](https://apps.apple.com/us/app/xcode/id497799835). If your macOS version needs an older Xcode, check [Apple's Xcode downloads and compatibility resources](https://developer.apple.com/xcode/resources/).
2. Open Xcode once and finish its first-launch setup. If Terminal is using a different toolchain, choose the installed Xcode under **Xcode → Settings → Locations → Command Line Tools**.
3. Verify the toolchain.

   ```bash
   uname -m
   xcodebuild -version
   xcrun --sdk macosx --show-sdk-path
   ```

4. The architecture should read `arm64`. Follow Option B with the unzipped source. OpenNative Monitor's scripts do not request administrator privileges or change security settings.

## Upgrading, rolling back and uninstalling

- **Upgrade from the DMG.** Quit the monitor. Move any existing same-named app to a separate backup folder before copying in the replacement.
- **Upgrade from source.** With the monitor quit, run `./scripts/install.sh --replace` to back up the previous app before installing the new build. To use a prebuilt app, pass `--app "/path/to/OpenNative Monitor.app"`.
- **Roll back.** Quit, move the new app out of the install path and restore the saved bundle. Open the restored bundle by its full path. Consider using **Data management → Back Up Database** when switching to a build older than Build 8.
- **Uninstall.** If previously enabled, turn off **Launch at login** in Settings. Quit, then move the app bundle to Trash through Finder. The database and preferences stay on your Mac.

Installed copies with the same bundle identifier share existing history in `~/Library/Application Support/com.parkmonitor.app/history.sqlite3`. A new user account gets an empty local database on first launch. If launch at login was enabled, check it after switching bundle paths.

```bash
app="$HOME/Applications/OpenNative Monitor.app"
"$app/Contents/MacOS/OpenNative Monitor" --version
"$app/Contents/MacOS/OpenNative Monitor" --running-version
codesign --verify --deep --strict "$app"
```

## Gatekeeper and the per-app exception

The Release app is signed locally with an Ad Hoc signature. It has no Apple Developer ID signature or Apple notarization. macOS can block a downloaded copy. Confirm its source and checksum first.

If you trust the package and want to proceed, try opening the copied app, then go to **System Settings → Privacy & Security**. If macOS offers **Open Anyway** for this app, choose it and review the confirmation dialog. This applies to that copy of the app. If the button is unavailable, use the source build or follow your Mac administrator's guidance. See [Apple's Gatekeeper instructions](https://support.apple.com/en-us/102445).
