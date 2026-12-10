# 使用 Xcode 构建和定制 OpenNative Monitor

[English](XCODE_GUIDE.md) · [安装指南](INSTALL_CN.md) · [源码结构](ARCHITECTURE.md)

## 1. 配置 Xcode 开发环境

使用 Apple Silicon Mac，并安装包含 macOS SDK 的完整版 Xcode。v1.7.0（Build 8）发行版使用 Xcode 27.2（27B52）构建。请按 Apple 的兼容要求为开发用 Mac 选择 Xcode 版本。工程使用 Swift 5 语言模式，无需解析第三方软件包，且未声明最早可用的 Xcode 版本。应用的部署目标是 macOS 13.0，测试目标需要 macOS 14.0 或更新版本。参阅 [Xcode 首次启动与工具链检查](INSTALL_CN.md#方式-c从零安装-xcode)及 [Apple 的 Xcode 系统要求](https://developer.apple.com/xcode/system-requirements)。

## 2. 下载源码并打开工程

- **Download ZIP。** 打开 [GitHub 仓库](https://github.com/OpenNativeLab/Monitor)，选择 **Code → Download ZIP**，然后在访达解压。v1.7.0 正式发布后，也可从该发布页下载 **Source code (zip)**。
- **Git Clone。** 若需要含 Git 历史的工作副本，在终端运行：

  ```bash
  git clone https://github.com/OpenNativeLab/Monitor.git
  cd Monitor
  open OpenNativeMonitor.xcodeproj
  ```

使用 ZIP 时，在解压后的文件夹双击 `OpenNativeMonitor.xcodeproj`，或在 Xcode 中选择 **File → Open**。访问私有仓库需登录具有权限的账号。账号无权访问时，草稿下载链接可能返回 404。参阅[下载可用状态](INSTALL_CN.md#方式-a从-dmg-安装)。

## 3. 选择 Scheme、Target 和签名

1. 在 Xcode 工具栏选择共享 Scheme **OpenNative Monitor**，运行目标选 **My Mac**。应用将在本机的 Apple Silicon 环境中编译和运行。
2. 在项目导航栏选中工程，在 **Targets** 下选择 **OpenNative Monitor**。**OpenNativeMonitorTests** 是共享 Scheme 的 Test 操作使用的测试包。
3. 在应用目标的 **Build Settings** 搜索 **Code Signing Identity**。工程在 Debug 和 Release 均使用 `CODE_SIGN_IDENTITY = -`，即本地 Ad Hoc 签名。Xcode 可能显示为 **Sign to Run Locally**。工程未预设开发团队，本地编译与运行无需 Developer ID 证书或付费会员。
4. 如已有 OpenNative Monitor 在运行，先从菜单栏面板退出。选择 **Product → Run**（⌘R），在 macOS 菜单栏找到 N 图标并打开面板。

## 4. 构建 Debug 或 Release 并找到 App

- **Debug。** 共享 Scheme 的 Run 和 Test 默认使用 Debug。选择 **Product → Run**（⌘R）启动调试，**Product → Build**（⌘B）仅编译，或在 macOS 14 或更新版本上用 **Product → Test**（⌘U）运行测试。
- **Release。** 选择 **Product → Scheme → Edit Scheme**，选中 **Run → Info**，把 **Build Configuration** 设为 **Release**。关闭编辑窗口，再选择 **Product → Build**（⌘B）。继续调试时将 Run 切回 Debug。共享 Scheme 的 Archive 操作也使用 Release。[Apple Scheme 指南](https://developer.apple.com/documentation/xcode/customizing-the-build-schemes-for-a-project)
- **找到 Xcode 图形界面构建产物。** 在 **Xcode → Settings → Locations** 打开所设的 **Derived Data** 文件夹。进入对应工程目录，根据构建配置选择 `Build/Products/Debug/OpenNative Monitor.app` 或 `Build/Products/Release/OpenNative Monitor.app`。
- **使用固定输出路径。** 项目已有[终端构建及安装说明](INSTALL_CN.md#方式-b已安装-xcode一条命令部署)。在源码根目录执行 `./scripts/build.sh`，默认将 arm64 Release 应用输出到 `.build/release/Build/Products/Release/OpenNative Monitor.app`。

## 5. 查找和定制源码

| 范围 | 目录及用途 |
| --- | --- |
| 应用入口和窗口 | [`Source/Application/`](../Source/Application) 管理应用生命周期、窗口和共享服务。 |
| 界面 | [`Source/Views/`](../Source/Views) 包含看板视图和图表。[`Source/MenuBar/`](../Source/MenuBar) 和 [`Source/MiniMonitor/`](../Source/MiniMonitor) 分别包含菜单栏面板和迷你窗口。 |
| 指标和诊断 | [`Source/Collectors/`](../Source/Collectors) 负责采样，[`Source/Sensors/`](../Source/Sensors) 读取可用硬件数据，[`Source/Diagnostics/`](../Source/Diagnostics) 执行本地诊断规则。 |
| 历史和报告 | [`Source/Storage/`](../Source/Storage) 管理 SQLite 历史和目录分析，[`Source/Models/`](../Source/Models) 包含能耗和报告模型。 |
| 设置和资源 | [`Source/Settings/`](../Source/Settings) 包含偏好和设置页面，[`Source/Resources/`](../Source/Resources) 包含翻译、资源目录和应用包元数据。 |
| 公共工具和测试 | [`Source/Utilities/`](../Source/Utilities) 负责窗口定位、采集锁和图标加载。[`Tests/`](../Tests) 包含共享 Scheme 使用的测试。 |

定制看板可从 `Source/Views/Overview.swift` 开始。调整采集逻辑可从 `Source/Collectors/Monitor.swift` 开始。日常偏好可在应用「设置」调整。修改源码中的默认值时，查看 `Source/Settings/Preferences.swift`。更改含数字占位符的文案前，参阅[本地化说明](ARCHITECTURE.md#localization)。

独立版本应使用可区分的显示名称、Bundle ID 和图标。检查 `Source/Resources/Info.plist` 及 Xcode 应用目标的身份配置。若需要独立的历史库和采集锁，也应调整 `Source/Storage/HistoryStore.swift` 中固定的 Application Support 数据库路径。官方安装脚本会校验原程序名称和 Bundle ID，改名后的版本可手动安装或调整自己的安装脚本。

## 6. 将自己的 Release 构建打包为 DMG

使用第 4 节的 Xcode Release 产物，或通过 `./scripts/build.sh` 构建。源码自带构建和安装脚本。生成本地 DMG 时，可使用官方磁盘映像也使用的 macOS 自带工具 `hdiutil`。如果通过 Xcode 图形界面编译，把下方 `app` 替换为从访达找到的应用包路径。在源码根目录执行。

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

每次运行都会在 `.build/` 下新建目录，分别保存 DMG 和校验文件。发行自己的构建前，挂载生成的映像，检查其中的 App 和许可文件。

## 7. 签名与修改版发行

| 方式 | 适用场景 |
| --- | --- |
| **Ad Hoc 签名** | 工程的本地构建默认值，也是 v1.7.0 的签名方式。无需签名证书即可用于本机运行；下载副本可能被 Gatekeeper 阻止。 |
| **Developer ID 签名** | Apple 签发的签名身份，用于 Mac App Store 之外发行软件，可标识开发者。公证是独立步骤。 |
| **Apple 公证** | Apple 检查提交且签名符合条件的软件，检查通过后发放凭证。这是单独的发行步骤。 |

打开下载副本时，参阅 [Gatekeeper 单应用授权说明](INSTALL_CN.md#gatekeeper-官方单应用授权)。若要发行自己使用 Developer ID 签名的构建，参阅 [Apple 公证文档](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。

发行修改版时，使用独立的名称、版本及安装包文件名，为实际交付文件提供校验值，并如实说明签名与公证状态。复制或发行受 MIT 许可覆盖的原创代码、构建脚本、测试和文档的全部或实质性部分时，保留 MIT 声明。分发第三方材料时保留对应许可声明。正式图标及其衍生素材适用独立品牌授权。修改版使用自己的名称和图标，让用户能识别其发行来源。参阅 [MIT 许可证](../LICENSE)、[第三方许可声明](../THIRD_PARTY_NOTICES.md)和[品牌素材授权](../BRAND_ASSETS_LICENSE.md)。
