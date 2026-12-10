# 安装 OpenNative Monitor

[English](INSTALL.md) · [使用 Xcode 构建和定制](XCODE_GUIDE_CN.md) · [使用指南](USER_GUIDE_CN.md) · [常见问题](FAQ_CN.md)

需要 Apple Silicon Mac 和 macOS 13 或更新版本。打开苹果菜单 →「关于本机」查看芯片。这里提供的是 arm64 安装包。源码编译所用的 Xcode 也需要适配你的 macOS 版本。

```mermaid
flowchart LR
    A["选择安装方式"] --> B["DMG · 在 Finder 复制应用"]
    A --> C["源码 ZIP · 在终端编译并安装"]
    B --> D["从用户的应用程序文件夹启动"]
    C --> D
    D --> E["在菜单栏找到 N 图标"]
```

## 方式 A：从 DMG 安装

1. 从 [v1.7.0 发布页](https://github.com/OpenNativeLab/Monitor/releases/tag/v1.7.0)下载 **OpenNative-Monitor-1.7.0-arm64.dmg** 和 **SHA256SUMS.txt**。
2. 打开「终端」核对文件。示例使用「下载」文件夹，文件在其他位置时，先进入对应目录。

   ```bash
   cd "$HOME/Downloads"
   shasum -a 256 -c SHA256SUMS.txt
   ```

3. 若旧版正在运行，从其菜单栏面板选择「退出」。在 Finder 双击 DMG。
4. 在 Finder 按 **Shift–Command–G**，输入 `~/Applications` 打开个人的应用程序文件夹。文件夹不存在时，先用下方命令创建并打开。

   ```bash
   mkdir -p "$HOME/Applications"
   open "$HOME/Applications"
   ```

5. 从已挂载的磁盘映像复制 **OpenNative Monitor.app** 到该文件夹。推出映像，从复制后的位置打开应用。若 macOS 阻止启动，请按本文末尾的官方单应用授权步骤处理。

顶部菜单栏默认显示带括号的单色 N 和 CPU、GPU、RAM。展开后可看到与安装包一致的彩色图标。下图为应用离屏渲染，使用演示数据。已有的菜单栏偏好仍然有效。

![启动后点击菜单栏 N 图标可见的面板，图中数值为演示数据](images/menu-dashboard.png)

仓库公开且版本正式发布后，可通过公开链接下载。私有草稿阶段，请使用有仓库访问权限的账号登录，从草稿的 **Assets** 区域下载。此时公开链接返回 404，可能是因为当前访问者没有草稿访问权限。

## 方式 B：已安装 Xcode，一条命令部署

1. 从 v1.7.0 发布页下载 **Source code (zip)**，在访达双击解压。已有本地源码时，也可直接使用该源码文件夹。
2. 打开「终端」，输入 `cd `，把解压出的文件夹从 Finder 拖入终端，然后按 Return。该目录应该包含 `OpenNativeMonitor.xcodeproj`。这一步无需 Git。
3. 退出旧版监控，运行以下命令。

   ```bash
   ./scripts/install.sh
   open "$HOME/Applications/OpenNative Monitor.app"
   ```

   脚本构建 Release、校验本地 Ad Hoc 签名，然后安装到个人应用程序目录。只编译可执行 `./scripts/build.sh`。图形界面操作见[使用 Xcode 构建和定制](XCODE_GUIDE_CN.md)。

## 方式 C：从零安装 Xcode

1. 从 [Mac App Store](https://apps.apple.com/us/app/xcode/id497799835) 安装完整版 Xcode。若你的 macOS 需要较旧的版本，可查阅 [Apple 的 Xcode 下载及兼容性资料](https://developer.apple.com/xcode/resources/)。
2. 打开 Xcode 并完成首次启动流程。如果终端使用另一套工具链，在 **Xcode → Settings → Locations → Command Line Tools** 选择已装好的 Xcode。
3. 在终端运行：

   ```bash
   uname -m
   xcodebuild -version
   xcrun --sdk macosx --show-sdk-path
   ```

4. 第一条应显示 `arm64`。确认另外两条得到 Xcode 版本及 SDK 路径后，按方式 B 操作。部署脚本无需管理员权限，也不调整系统安全保护。

## 升级、回退与卸载

- **DMG 升级。** 先退出当前版本，把旧的同名应用移到备份文件夹，再复制新版。
- **源码升级。** 退出当前版本后执行 `./scripts/install.sh --replace`。脚本先备份旧应用。使用已构建的包时，加上 `--app "/path/to/OpenNative Monitor.app"`。
- **回退。** 退出当前版本，将新版移出安装位置，再把备份应用放回，并从该路径启动。回退到比 Build 8 更早的版本前，可先从「历史数据管理」备份数据库。
- **卸载。** 若此前启用了登录时启动，请在设置中先关闭，再退出应用并通过 Finder 将应用包移至废纸篓。历史与偏好留在本机。

使用同一 Bundle ID 的版本共用 `~/Library/Application Support/com.parkmonitor.app/history.sqlite3`。新用户首次启动时会创建空白的本地数据库。换过应用路径后，如果依赖登录时启动，请检查该设置。

```bash
app="$HOME/Applications/OpenNative Monitor.app"
"$app/Contents/MacOS/OpenNative Monitor" --version
"$app/Contents/MacOS/OpenNative Monitor" --running-version
codesign --verify --deep --strict "$app"
```

## Gatekeeper 官方单应用授权

Release 使用本地 Ad Hoc 签名，未经 Apple Developer ID 签名或 Apple 公证。通过网络下载时，macOS 可能拦截应用。先核对来源和校验值。

确认信任该包后，尝试打开复制好的应用，然后进入「系统设置 → 隐私与安全性」。若 macOS 显示针对该应用的「仍要打开」，可选择它并查看确认对话框。这一步只授权打开该应用。如果没有此选项，可改用源码构建，或遵循设备管理员的管理规则。[Apple 官方说明](https://support.apple.com/zh-cn/102445)
