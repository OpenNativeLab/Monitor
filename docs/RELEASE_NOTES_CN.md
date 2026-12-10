# OpenNative Monitor v1.7.0（Build 8）

本地发布候选基于冻结的 v1.7 Build 8，更新名称、图标、源码结构和发行资料。支持五种界面语言、跟随系统、即时手动切换和英文回退。提供中英文教程和 FAQ。继承菜单栏看板、完整看板、迷你监控、应用分析、本地诊断、历史及报告。

各窗口复用正式彩色 AppIcon。顶部菜单栏默认显示带括号的单色 N 和带标签的 CPU、GPU、RAM，并固定显示宽度。保留既有显示模式及选择。

安装包为 Apple Silicon（arm64），工程部署目标为 macOS 13 或更新。候选版继续使用原偏好设置域和 SQLite 路径，启动前请退出旧版。安装、升级及回退见源码目录中的 `docs/INSTALL_CN.md`。

应用使用本地 Ad Hoc 签名，未经 Developer ID 签名或 Apple 公证。通过网络下载的应用可能被 Gatekeeper 阻止。此时可以从审阅后的源码在本机编译。传感器支持随芯片、机型和 macOS 版本变化。核对版本和安装包附带的 SHA-256。

版权所有 © 2026 ParkBuilds。原创代码、构建脚本、测试和文档采用 MIT 许可证，正式品牌图案及衍生素材适用独立授权，第三方材料保留各自的适用条款。分发时请随附 `LICENSE`、`BRAND_ASSETS_LICENSE.md` 和 `THIRD_PARTY_NOTICES.md`。

Owner 已在正式安装的 Build 8 上通过暂停与恢复验收。确认暂停期间未新增指标或功耗记录。恢复后新增两条指标记录，并开启新的历史采样分段。

OpenNativeLab 准备通过 Monitor 私有仓库审核此候选版本。公开发布须由 Owner 另行批准。
