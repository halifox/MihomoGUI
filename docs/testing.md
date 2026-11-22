# 验证范围

先准备固定资源并执行 `bash scripts/build.sh`。

| 检查 | 范围 |
| --- | --- |
| `bash scripts/check-interactions.sh` | 同一 YAML 的可视化/文本切换；无效 YAML 不覆盖表单或文件；未知字段、别名、原生名称、字面点号键、null/空值/false/0、恢复未设置；外部文件修改冲突；UTF-8 文件、私有权限；移除旧业务 JSON 而保留原生配置；真实内核校验初始文档 |
| `bash scripts/check-runtime-recovery.sh` | 只传递原生 YAML 暂存路径的特权协议；累计输入上限；截止时间；诊断脱敏；安装脚本的 shell 语法与转义、首次安装归属检查及无归属残留拒绝。不操作系统服务 |
| `python3 scripts/check-field-sources.py` | 固定字段文档来源、覆盖清单和审核产物摘要 |
| `python3 scripts/check-core-version.py` | 固定内核、字段审核版本及实际可执行文件一致性 |
| `python3 scripts/check-compatibility.py` | 打包可执行文件的架构及最低系统版本 |

真实系统安装、管理员授权、launchd 失败恢复、跨用户管理、TUN 路由，以及 macOS 13 / Intel 运行行为仍需在相应系统独立验证。编译成功和脚本检查不等于完成这些环境的验证。

GUI 视觉检查应覆盖两个 Tab、字段折叠、原生集合、下拉候选项、无效 YAML 留在文本页面、未保存关闭提示及深浅色模式。检查应使用隔离配置，不覆盖真实用户文件。
