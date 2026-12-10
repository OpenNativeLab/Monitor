# OpenNative Monitor v1.7.0（Build 8）

本地发布候选基于冻结的 v1.7 Build 8，更新名称、图标、源码结构和发行资料。支持五种界面语言、跟随系统、即时手动切换和英文回退。提供中英文教程和 FAQ。继承菜单栏看板、完整看板、迷你监控、应用分析、本地诊断、历史及报告。

安装包为 Apple Silicon（arm64），工程部署目标为 macOS 13 或更新。候选版继续使用原偏好设置域和 SQLite 路径，启动前请退出旧版。[安装、升级及回退](INSTALL_CN.md)。

应用使用本地 Ad Hoc 签名，未经 Developer ID 签名或 Apple 公证。通过网络下载的应用可能被 Gatekeeper 阻止。此时可以从审阅后的源码在本机编译。传感器支持随芯片、机型和 macOS 版本变化。核对版本和安装包附带的 SHA-256。

OpenNativeLab 准备通过 Monitor 仓库发行此版本。原创代码许可与公开发布均待项目所有者授权。
