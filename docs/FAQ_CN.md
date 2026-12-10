# 常见问题

[English](FAQ.md) · [安装](INSTALL_CN.md) · [使用指南](USER_GUIDE_CN.md)

## 为什么 macOS 阻止打开下载的应用？

下载包采用本地 Ad Hoc 签名，未经 Apple 公证。可按[安装教程](INSTALL_CN.md)查看官方单应用授权方法，也可审阅源码后在本机编译。

## 支持哪些 Mac？

Release 仅包含 arm64，工程目标为 macOS 13 或以上，并在基础 Apple M4 上验证。其他 Apple Silicon 机型上的传感器覆盖可能不同。此安装包不支持 Intel Mac。

## 为什么部分硬件数据不可用？

硬件指标取决于机型、驱动、macOS 版本和读取权限。缺失数据会留空或标为不可用。SSD 没有报告警告位，只能说明对应字段无警告。

## 历史数据在哪里？

历史保留在 `~/Library/Application Support/com.parkmonitor.app/history.sqlite3`。具有兼容标识的新旧版本共用数据。安装或移除应用包会保留历史和偏好，应用现有的保留周期继续生效。

## 为什么 Dock 没有图标？

它是菜单栏工具。点击屏幕顶部的 N 图标即可打开面板和完整看板。

## 切换语言是否需要重启？

在「设置 → 通用 → 语言」切换即可。未支持的系统语言和缺少的译文会回退到英文。由 macOS 提供的对话框与诊断详情遵循系统语言。
