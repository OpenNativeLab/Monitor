# 安装 OpenNative Monitor

[English](INSTALL.md)

需要 Apple Silicon 和 macOS 13 或更新版本。源码编译需安装完整 Xcode 并完成首次启动设置。本地编译与安装无需项目账号或订阅。本轮验证环境为 macOS 27.2.1 和 Xcode 27.2。

## 1. DMG

将安装包与校验文件放在同一目录，执行：

```bash
shasum -a 256 -c SHA256SUMS.txt
```

退出已运行的监控版本。在 Finder 打开 DMG，将 `OpenNative Monitor.app` 复制到 `~/Applications` 后推出磁盘映像，再打开复制后的应用。已有同名应用时按下文先备份。

软件使用本地 Ad Hoc 签名，未经 Apple Developer ID 签名与公证。Gatekeeper 可能阻止从网络下载的版本。遇到此情况，可以审阅源码后在本机编译。Xcode Personal Team 设备调试描述文件的七天期限不适用于此 macOS 本地构建。[Apple macOS 签名文档](https://developer.apple.com/library/archive/technotes/tn2206/) · [Personal Team 描述文件](https://developer.apple.com/help/account/basics/about-your-developer-account/)

## 2. Xcode 源码编译

打开 `OpenNativeMonitor.xcodeproj`，选择 `OpenNative Monitor` Scheme 和原生 **My Mac** 目标。在 Scheme 的 Run 动作选择 **Release**。如 Xcode 提示签名，在应用目标的 **Signing & Capabilities** 里选择 **Sign to Run Locally**。构建后在 Finder 打开产物，退出旧版，再将应用复制至 `~/Applications`。**Product → Test** 可运行工程测试。

## 3. 终端编译及安装

在源码目录执行：

```bash
./scripts/install.sh          # 编译并安装到 ~/Applications
./scripts/build.sh            # 仅编译
open "$HOME/Applications/OpenNative Monitor.app"
```

请使用原生 arm64 终端。脚本检查系统、架构、Xcode、工程和 Scheme，并使用 Release 与本地 Ad Hoc 签名。安装前校验应用及签名、检测运行中的副本，再复制到目标卷暂存。脚本不申请管理员权限，不调整系统安全设置。

```bash
app="$HOME/Applications/OpenNative Monitor.app"
"$app/Contents/MacOS/OpenNative Monitor" --version
"$app/Contents/MacOS/OpenNative Monitor" --running-version
codesign --verify --deep --strict "$app"
```

## 升级、卸载和回退

兼容原 Bundle ID 和偏好设置域 `com.parkmonitor.app`、窗口标识，以及 `~/Library/Application Support/com.parkmonitor.app/history.sqlite3`。具有同一 Bundle ID 的版本共用采集锁和已有历史记录，切换前请退出当前版本。首次在新用户账号启动时，应用创建空白本地数据库，之后写入新采样。安装前可在应用内执行数据库备份。

- **终端升级**。执行 `./scripts/install.sh --replace`，同名旧应用保存在 `~/Applications` 下的新备份文件夹。已有构建产物可加 `--app "/path/to/OpenNative Monitor.app"`。不同名称的旧应用保留在原处。
- **Finder 升级**。退出后将旧应用移至备份文件夹，再复制新版。原先启用了登录启动的用户，在切换应用路径后应检查该设置。
- **卸载**。若启用了登录启动，请在应用中关闭。退出后用 Finder 将应用移至废纸篓。历史和偏好仍保留。
- **回退**。退出候选版，移出其应用包，恢复备份中的旧应用，并通过完整路径打开。此次改名保留 Build 8 的数据库结构。回退至比冻结基线更早的版本前，先在应用中备份数据库并复核兼容性。
