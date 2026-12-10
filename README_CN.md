# OpenNative Monitor

<img src="docs/images/icon.png" width="72" alt="OpenNative Monitor">

[下载 DMG](https://github.com/OpenNativeLab/Monitor/releases/download/v1.7.0/OpenNative-Monitor-1.7.0-arm64.dmg) · [安装指南](docs/INSTALL_CN.md) · [使用 Xcode 构建和定制](docs/XCODE_GUIDE_CN.md) · [English](README.md)

OpenNative Monitor 是一款面向 Apple Silicon 的免费、开源、原生 macOS 系统监控应用。可从菜单栏查看实时读数，在完整看板查看历史和诊断，也可单独打开迷你监控。监控数据在本机处理，无需账号，无广告或订阅。

仓库公开且 v1.7.0 正式发布后，可通过直链公开下载。私有草稿阶段，请用有仓库访问权限的账号登录，从草稿的 **Assets** 区域下载。此阶段公开链接返回 404 时，表示当前访问者无法下载。

[使用指南](docs/USER_GUIDE_CN.md) · [常见问题](docs/FAQ_CN.md) · [隐私](PRIVACY.md) · [发布说明](docs/RELEASE_NOTES_CN.md)

![OpenNative Monitor 菜单栏看板，演示数据](docs/images/menu-dashboard.png)

截图由应用视图离屏渲染，使用合成演示数据。实际运行时读取本机指标。

[English](docs/images/menu-dashboard.png) · [简体中文](docs/images/menu-dashboard-zh-Hans.png) · [繁體中文](docs/images/menu-dashboard-zh-Hant.png) · [한국어](docs/images/menu-dashboard-ko.png) · [日本語](docs/images/menu-dashboard-ja.png)

[顶部菜单栏](docs/images/menu-bar.png) · [迷你监控](docs/images/mini-monitor.png) · [设置](docs/images/settings.png) · [关于软件](docs/images/about.png)

## 功能

- CPU 与逐核心使用率、GPU 使用率、内存压力与 Swap、磁盘及网络活动。
- 读取可用的温度、风扇、频率、功耗及存储健康指标。
- 应用分组与资源排行、本地诊断规则、异常事件和运行报告。
- 历史曲线、CSV 导出、SQLite 备份与保留周期，以及含覆盖率的能耗估算。
- 仅扫描用户主动选择的目录，基于文件系统元数据报告逻辑大小与分配空间。
- 完整看板、可配置的菜单栏看板和迷你监控，支持 English、简体中文、繁體中文、한국어和日本語。

[完整看板预览](docs/images/overview.png) · [源码结构与指标定义](docs/ARCHITECTURE.md)

## 系统要求与兼容性

| 配置 | 状态 |
| --- | --- |
| Apple Silicon，macOS 13 或更新 | arm64 安装包的系统要求。 |
| Apple M4 | 已实测。传感器读数取决于 macOS 版本及硬件接口权限。 |
| 其他 Apple Silicon 机型 | 电池、风扇和功耗等硬件读数取决于机型。 |
| Intel Mac | v1.7.0 安装包仅包含 arm64。 |

CPU 温度是有效探头的平均值，对应的逻辑核心未知。CPU 频率以核心簇为单位。NVMe SMART 的临界警告为零只表示该字段无警告。能耗仅对连续区间内的有效整机功耗积分，并显示覆盖率。应用组的内存占用按进程足迹相加，可能包含共享页。APFS 克隆独占的物理空间不可确定。

## 安装

下载 [v1.7.0 DMG](https://github.com/OpenNativeLab/Monitor/releases/tag/v1.7.0)，在访达打开后把 App 拖入「应用程序」。软件采用本地 Ad Hoc 签名，未经 Apple Developer ID 签名或公证。校验步骤、Gatekeeper 说明和源码编译方法见[安装指南](docs/INSTALL_CN.md)。

## 权限与隐私

常规监控在当前用户权限下运行。硬件读数取决于机型及 macOS，部分传感器使用私有接口。无法读取的指标标为不可用。启用通知时需要授权，登录时启动由用户选择。

监控历史保存在本机，应用不上传分析数据。[隐私说明](PRIVACY.md) · [数据来源及指标限制](docs/ARCHITECTURE.md)

## 问题反馈

使用 [Bug Report 模板](.github/ISSUE_TEMPLATE/bug_report.md) 或 [功能建议模板](.github/ISSUE_TEMPLATE/feature_request.md)。安全问题请参阅[安全反馈说明](SECURITY.md)。

## 许可证

原创代码、构建脚本、测试与文档采用 [MIT 许可证](LICENSE)。版权所有 © 2026 ParkBuilds。正式图标及其衍生素材适用独立的[品牌资源授权](BRAND_ASSETS_LICENSE.md#opennative-品牌资源授权)。第三方材料适用[各自的许可证及版权声明](THIRD_PARTY_NOTICES.md)。
