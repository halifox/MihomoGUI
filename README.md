<div align="center">

<img src="resources/AppIcon.png" width="160" height="160">

# MihomoGUI

macOS 原生 mihomo 配置文件可视化编辑器。

</div>

## 使用方式

应用以侧边栏分区编辑同一份原生 mihomo 配置，并提供 YAML 原文入口；不维护独立的订阅、节点或路由业务模型。字段范围对齐固定内核 mihomo v1.19.34。

- **可视化配置**：按原生字段编辑全局参数、DNS、TUN、NTP、代理、代理组、providers、listeners、tunnels、rules / sub-rules 等。字段提供说明与类型选择。代理组、provider、规则出口的候选项直接来自当前配置，仍可输入原生名称。
- **YAML**：直接编辑完整配置；未建模或自定义键请在 YAML 中修改。切回可视化前检查语法；无效内容保留在 YAML，不用旧表单覆盖。重复键、多个 YAML 文档、循环引用及不支持的标签会明确报错。
- **打开 / 保存 / 另存为**：默认文件为 `~/Library/Application Support/MihomoGUI/config.yaml`，也可打开其他 UTF-8 YAML 文件。保存前检查语法；检测到文件被其他程序修改时拒绝覆盖。未保存修改在关闭时提示。
- **校验**：使用随应用打包的 mihomo 检查配置语义，避免只凭表单判断配置可用。
- **应用并启动 / 应用并重启**：先保存，再通过特权辅助服务将同一份 YAML 原文部署并启动内核。编辑和保存本身不会重启服务。
- **停止**：显式停止内核。关闭窗口或退出 GUI 后，已启动的内核继续由 launchd 管理。
- **流量 / 连接 / 日志 / 节点**：侧边栏「运行」读取正在运行内核的 `external-controller`，不写回 YAML，也不另存运行数据。流量和日志在页面打开时订阅，离开页面即停止；连接每秒刷新。节点页可以测试延迟，手动选择组可以切换当前节点。连接使用已保存文件里的控制器和 secret，不用未保存草稿。本次启动后若还没有对当前文件成功应用，或已保存内容和上次成功应用不一致，页面会说明显示可能与正在运行的内核不符。

YAML 直接编辑并保存会保留原文格式。**可视化修改会重新序列化配置，展开 YAML 锚点并移除注释**；未识别字段、列表顺序、`null`、空字符串、`0`、`false` 和未设置字段的区别会保留。表单显示的内核默认值不会自动写入文件。

引用使用原生名称，不生成 UUID、节点别名或隐藏代理组。修改名称后需核对相关引用，再用内核校验。

## 原生 provider

直接在 `proxy-providers` 中配置来源，由 mihomo 下载、缓存、更新和健康检查。GUI 不下载订阅、不维护完整节点缓存、不替用户展开分组筛选。代理组通过原生 `use` 引用 provider。

本地 file provider 的可视化配置仍使用原生 `path`。部署到系统服务时，文件须位于配置文件目录内，使用相对路径；GUI 保持该路径并复制文件，不重写配置中的名称或路径。HTTP provider 的缓存由内核管理。

为确认服务启动，应用配置时需要有效的 `external-controller`。新文件提供最小初始配置；打开已有文件不会自动补写默认字段或密钥。

## 安装与构建

最低 macOS 13，支持 Apple Silicon / Intel；自动发布包提供 Apple Silicon 版本。应用包名和 Bundle ID 保持 `MihomoGUI.app` / `local.MihomoGUI.app`。

从 [GitHub Releases](https://github.com/halifox/mihomoGUI/releases) 下载磁盘镜像，将应用拖入 Applications。

源码构建需先按 [resources/README.md](resources/README.md) 准备固定内核和 GEO 数据：

```bash
bash scripts/build.sh
open dist/MihomoGUI.app
```

构建使用系统 Swift、Ruby / Psych，不引入第三方 Swift 依赖。产物 `.build/`、`dist/` 不跟踪。

## 验证

```bash
bash scripts/build.sh
bash scripts/check-interactions.sh
bash scripts/check-runtime-recovery.sh
python3 scripts/check-field-sources.py
```

交互回归使用隔离文件，验证两个 Tab、语法错误、未知字段、可选值、保存冲突和真实内核校验。服务边界检查不安装、停止或更改系统服务。更多说明见 [docs/testing.md](docs/testing.md)。

## 数据与权限

唯一可编辑配置是原生 YAML 文件。系统运行目录中的 `config.yaml` 是应用时部署的副本，不是另一个可编辑设置来源。应用不生成 `settings.json`、`runtime.json` 或 `nodes.json`，不维护配置格式版本。

启动默认配置时会删除旧版 GUI 的 JSON 设置、节点缓存及旧事务记录，不迁移内容；已有 `config.yaml` 保留。只打开外部文件不会清理其目录。

| 内容 | 位置 |
| --- | --- |
| 默认可编辑配置 | `~/Library/Application Support/MihomoGUI/config.yaml` |
| 内核运行目录与 provider 缓存 | `/Library/Application Support/MihomoGUI/` |
| 内核 LaunchDaemon | `/Library/LaunchDaemons/local.MihomoGUI.core.plist` |
| 辅助服务 LaunchDaemon | `/Library/LaunchDaemons/local.MihomoGUI.helper.plist` |
| 特权辅助程序 | `/Library/PrivilegedHelperTools/local.MihomoGUI.helper` |
| 安装的内核 | `/Library/PrivilegedHelperTools/MihomoGUI/mihomo` |

新建配置目录权限为 `700`，保存的配置文件权限为 `600`。配置含订阅地址、密码和接口密钥，分享前应脱敏；YAML Tab 会显示完整原文。

特权服务保留系统管理员授权、安装用户归属、代码签名、输入大小与操作截止时间检查。安装前验证配置，启动后检查实际内核接口；失败会尝试恢复此前配置和服务。超时或回复丢失时不宣称已成功应用，应检查服务状态后再操作。特权诊断不回显原始 YAML 或凭据。

系统服务在整台机器共享，只允许记录的安装用户管理。其他用户或归属记录不可信时不会自行接管。卸载见 [docs/uninstall.md](docs/uninstall.md)。

## 源码组织

- `Sources/MihomoGUI/ConfigurationView.swift`：单页配置表单、原生集合及规则编辑。
- `Sources/MihomoGUI/Model.swift`：YAML 文档、派生的可视化树、文件操作与显式内核操作。
- `Sources/MihomoGUICore/`：配置值、YAML、字段文档及特权协议。
- `Sources/MihomoGUIHelper/`：受系统授权保护的内核安装与停止。

## 许可证与第三方资源

本项目采用 [GNU General Public License v3.0](LICENSE)（`GPL-3.0-only`）。[resources/licenses/](resources/licenses/) 保留 mihomo、GEO 数据及其他打包资源的许可和归属，构建时随应用分发。

贡献与发布见 [CONTRIBUTING.md](CONTRIBUTING.md)、[docs/releasing.md](docs/releasing.md)。安全问题见 [SECURITY.md](SECURITY.md)。反馈时请提供系统版本、架构、复现步骤及脱敏配置。
