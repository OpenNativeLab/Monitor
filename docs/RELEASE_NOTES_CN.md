# OpenNative Monitor v1.7.0（Build 8）

[English release notes](https://github.com/OpenNativeLab/Monitor/blob/main/docs/RELEASE_NOTES.md)

OpenNative Monitor 是一款面向 Apple Silicon 的免费、开源、原生 macOS 系统监控应用。可以从菜单栏查看实时读数，打开完整看板了解详细情况，也可以把迷你监控留在桌面。监控数据与历史记录保存在本机。无需账号，无广告或订阅。

## 主要功能

- 查看 CPU、GPU、内存压力、磁盘活动和网络流量。机型支持时也可查看温度、风扇转速和功耗。
- 找出资源占用较高的应用，查看本地诊断事件和历史趋势。
- 导出 CSV、备份本地历史库，并根据可用的功耗读数估算能耗。
- 界面支持英语、简体中文、繁體中文、韩语和日语。

## 系统要求

安装包适用于 Apple Silicon（arm64）Mac，需要 macOS 13 或更新版本。此版本已在 Apple M4 上测试，传感器可用性随 Mac 机型和 macOS 版本而异。Intel Mac 无法运行此安装包。

## 安装

1. [下载 v1.7.0 DMG](https://github.com/OpenNativeLab/Monitor/releases/download/v1.7.0/OpenNative-Monitor-1.7.0-arm64.dmg)，使用附带的 `SHA256SUMS.txt` 核对下载文件。
2. 打开 DMG，把 **OpenNative Monitor.app** 拖入「应用程序」文件夹。替换时请先退出旧版。
3. 从「应用程序」打开软件，再点击 macOS 顶部菜单栏的图标。

仓库公开且版本正式发布后，可通过直链公开下载。私有草稿阶段，请用有仓库访问权限的账号登录，从草稿的 **Assets** 区域下载。在此之前，公开链接可能返回 404。

应用使用本地 Ad Hoc 签名，未经 Apple Developer ID 签名或公证，首次打开时可能被 Gatekeeper 阻止。[安装指南](https://github.com/OpenNativeLab/Monitor/blob/main/docs/INSTALL_CN.md)提供校验步骤和 Apple 的单 App 安全授权说明。图形界面构建见[使用 Xcode 构建和定制](https://github.com/OpenNativeLab/Monitor/blob/main/docs/XCODE_GUIDE_CN.md)。

## 许可证

版权所有 © 2026 ParkBuilds。原创代码和文档采用 MIT 许可证，正式品牌素材适用独立授权。请参阅附带的 `LICENSE`、`BRAND_ASSETS_LICENSE.md` 和 `THIRD_PARTY_NOTICES.md`。
