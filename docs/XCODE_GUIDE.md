# Build and Customize OpenNative Monitor with Xcode

[简体中文](XCODE_GUIDE_CN.md) · [Installation Guide](INSTALL.md) · [Source structure](ARCHITECTURE.md)

## 1. Set up Xcode

Use an Apple Silicon Mac and install full Xcode with the macOS SDK. The v1.7.0 (Build 8) release was built with Xcode 27.2 (27B52). Use an Xcode version that Apple supports on your development Mac. The project uses Swift 5 language mode, has no external packages to resolve, and specifies no minimum Xcode version. The app deployment target is macOS 13.0, and the test target requires macOS 14.0 or later. See [Xcode first-launch setup and toolchain checks](INSTALL.md#option-c-set-up-xcode-from-scratch) and [Apple's Xcode system requirements](https://developer.apple.com/xcode/system-requirements).

## 2. Download the source and open the project

- **Download ZIP.** Open the [GitHub repository](https://github.com/OpenNativeLab/Monitor), select **Code → Download ZIP**, and unzip it in Finder. The published v1.7.0 release also offers **Source code (zip)**.
- **Git Clone.** For a working copy with Git history, run this in Terminal.

  ```bash
  git clone https://github.com/OpenNativeLab/Monitor.git
  cd Monitor
  open OpenNativeMonitor.xcodeproj
  ```

For the ZIP, double-click `OpenNativeMonitor.xcodeproj` in the extracted folder, or use **File → Open** in Xcode. A private repository requires an account with access. Draft release download links may return 404 outside that account's access. See [download availability](INSTALL.md#option-a-installing-from-the-dmg).

## 3. Select the scheme, target, and signing

1. In the Xcode toolbar, choose the shared **OpenNative Monitor** scheme and **My Mac** as the run destination. This builds and runs the macOS app on your Apple Silicon Mac.
2. Select the project in the project navigator. Under **Targets**, choose **OpenNative Monitor**. **OpenNativeMonitorTests** is the test bundle used by the shared scheme's Test action.
3. Under the app target's **Build Settings**, search for **Code Signing Identity**. The project uses `CODE_SIGN_IDENTITY = -` for both Debug and Release, which is local Ad Hoc signing. Xcode may display it as **Sign to Run Locally**. The project has no preset development team. A Developer ID certificate and paid membership are unnecessary for local build and run.
4. Quit any running copy of OpenNative Monitor using its menu bar panel. Choose **Product → Run** (⌘R). Find the N icon in the macOS menu bar and open its panel.

## 4. Build Debug or Release and find the app

- **Debug.** The shared scheme uses Debug for Run and Test. Use **Product → Run** (⌘R) to run in the debugger, **Product → Build** (⌘B) to compile, or **Product → Test** (⌘U) to run the tests on macOS 14 or later.
- **Release.** Choose **Product → Scheme → Edit Scheme**, select **Run → Info**, and set **Build Configuration** to **Release**. Close the editor and choose **Product → Build** (⌘B). Change Run back to Debug when you resume debugging. The shared scheme also uses Release for its Archive action. [Apple's scheme guide](https://developer.apple.com/documentation/xcode/customizing-the-build-schemes-for-a-project)
- **Find the GUI build.** In **Xcode → Settings → Locations**, open the configured **Derived Data** directory. In the project's derived-data folder, find `Build/Products/Debug/OpenNative Monitor.app` or `Build/Products/Release/OpenNative Monitor.app`, according to the configuration you built.
- **Use a predictable output path.** The existing [terminal build and installation instructions](INSTALL.md#option-b-one-command-with-xcode) cover the project's scripts. From the source root, `./scripts/build.sh` builds the arm64 Release app at `.build/release/Build/Products/Release/OpenNative Monitor.app` with the default build directory.

## 5. Find and customize the code

| Area | Start here |
| --- | --- |
| App entry point and windows | [`Source/Application/`](../Source/Application) wires the app lifecycle, windows, and shared services. |
| Interface | [`Source/Views/`](../Source/Views) contains dashboard views and charts. [`Source/MenuBar/`](../Source/MenuBar) and [`Source/MiniMonitor/`](../Source/MiniMonitor) contain the menu bar panel and the compact window. |
| Metrics and diagnostics | [`Source/Collectors/`](../Source/Collectors) handles sampling, [`Source/Sensors/`](../Source/Sensors) reads available hardware, and [`Source/Diagnostics/`](../Source/Diagnostics) evaluates local rules. |
| History and reports | [`Source/Storage/`](../Source/Storage) handles SQLite history and directory analysis. [`Source/Models/`](../Source/Models) contains energy and report models. |
| Preferences and resources | [`Source/Settings/`](../Source/Settings) contains preferences and settings views. [`Source/Resources/`](../Source/Resources) contains translations, asset catalogs, and bundle metadata. |
| Shared utilities and tests | [`Source/Utilities/`](../Source/Utilities) handles window placement, the capture lease, and artwork loading. [`Tests/`](../Tests) contains tests used by the shared scheme. |

To customize a dashboard view, start with `Source/Views/Overview.swift`. For collection changes, start with `Source/Collectors/Monitor.swift`. Change ordinary preferences in the app's Settings. To edit defaults in source, see `Source/Settings/Preferences.swift`. Read the [localization notes](ARCHITECTURE.md#localization) before changing labels with numbered placeholders.

For an independent build, use a distinct display name, bundle identifier, and icon. Review `Source/Resources/Info.plist` and the app target's identity settings in Xcode. Also change the hard-coded Application Support database location in `Source/Storage/HistoryStore.swift` if the fork needs separate history and capture locking. The official install script checks the original executable name and bundle identifier, so install a renamed fork manually or adapt its own installer.

## 6. Package your Release build as a DMG

Use an Xcode Release product from step 4 or build one with `./scripts/build.sh`. The source checkout ships build and install scripts. For a local DMG, use the same macOS `hdiutil` tool used for the official disk image. In the example, replace `app` with the path from Finder if you built through Xcode. Run from the source root.

```bash
(
    set -eu
    app="$PWD/.build/release/Build/Products/Release/OpenNative Monitor.app"
    codesign --verify --deep --strict "$app"
    mkdir -p .build
    output_dir="$(mktemp -d "$PWD/.build/local-dmg.XXXXXXXX")"
    mkdir "$output_dir/payload"
    ditto "$app" "$output_dir/payload/$(basename "$app")"
    cp LICENSE BRAND_ASSETS_LICENSE.md THIRD_PARTY_NOTICES.md "$output_dir/payload/"
    dmg_name="Monitor-local.dmg"
    hdiutil create -srcfolder "$output_dir/payload" -fs HFS+ \
        -volname "Monitor Local Build" -format UDZO "$output_dir/$dmg_name"
    hdiutil verify "$output_dir/$dmg_name"
    (cd "$output_dir" && shasum -a 256 "$dmg_name" > SHA256SUMS.txt)
    printf '%s\n' "$output_dir/$dmg_name"
)
```

Each run writes a new DMG and checksum to its own directory under `.build/`. Mount the generated image and check the app and included notices before distributing your build.

## 7. Signing and distributing a modified version

| Method | When to use it |
| --- | --- |
| **Ad Hoc** | The project's local build default and the signature used by v1.7.0. It supports local execution without a signing certificate. Gatekeeper may block a downloaded copy. |
| **Developer ID** | An Apple-issued signing identity for distribution outside the Mac App Store. It identifies the developer and is separate from notarization. |
| **Apple notarization** | Apple's service checks submitted, appropriately signed software and issues a ticket if the submission passes. It is a separate distribution step. |

For downloaded copies, use the [Gatekeeper guidance](INSTALL.md#gatekeeper-and-the-per-app-exception). For distributing your own Developer ID-signed build, see [Apple's notarization documentation](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

Publish modifications under a distinct name, version and artifact filename, with a checksum for the actual file and a clear statement of its signing and notarization status. Keep the MIT notice with copies or substantial portions of covered original code, build scripts, tests and documentation. Keep applicable third-party license notices with the distributed materials. The official icon and its derivatives follow a separate brand license. Use your own icon and name for a modified build so users can identify who provides it. See the [MIT license](../LICENSE), [third-party notices](../THIRD_PARTY_NOTICES.md) and [brand assets license](../BRAND_ASSETS_LICENSE.md).
