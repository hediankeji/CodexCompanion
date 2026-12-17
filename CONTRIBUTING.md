# 开发与贡献

使用 macOS 14 或更高版本，安装 Xcode Command Line Tools。所有命令从仓库根目录执行。

## 在临时目录中构建和测试

```bash
export OUTPUT_DIR="$(mktemp -d)"
bash build.sh
bash test.sh
```

测试包含模拟项目合并与回滚、工作区身份匹配、任务锁识别，以及通过临时 macOS 应用验证正常退出和取消退出。最后一项需要图形登录会话。测试不需要提供真实登录凭证。测试完成后可移除本次生成的临时构建目录。

可选的 `python3 validate.py` 需要可执行的 `codex`、本机已初始化的兼容历史库和默认位置的开发版助手。脚本读取本机表结构，在临时目录用合成对话验证历史共享协议。请先查看脚本，勿在生产数据上尝试修改数据库。

## 代码导航

| 文件 | 责任 |
| --- | --- |
| main.swift、Switch.swift | 应用生命周期、普通切换和退出保护 |
| Dashboard.swift、Panel.swift | SwiftUI 面板、账号卡片和菜单 |
| Display.swift、Quota.swift、Reading.swift | 展示身份、读取额度和解析缓存 |
| FastWindow.swift | 独立进程、目录核验和任务检测 |
| Library.swift、Projects.swift、History.swift | 共享链接、项目设置事务、历史预览与接续 |

## 打包

```bash
bash package.sh
bash verify-package.sh
```

生成物在 `dist/`。验证脚本校验 SHA-256、挂载 DMG、展开 PKG、比较两份应用并检查签名和架构。升级版本时一并检查构建脚本、验证脚本、界面标题、安装说明和版本记录。发布时附上同一轮构建的校验文件。

## 提交修改

先说明用户遇到的问题，再描述改动和验证步骤。涉及账户、项目存储或迁移时，请补充失败和回滚测试。界面示例使用虚构数据。请勿提交本机配置、已构建应用、账号文件或历史备份。
