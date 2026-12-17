# 安全与隐私 · Security

## 报告问题

请勿在公开 Issue 中发布真实账号、登录文件、令牌、完整日志、数据库、会话、备份或包含个人信息的截图。请使用虚构账号和临时目录复现。

如仓库的 **Security** 页面提供 **Report a vulnerability**，请通过该入口私下报告。若该入口不可用，请只提交请求建立私密联系的 Issue，不附漏洞细节。请说明助手版本、macOS 版本、客户端版本、复现条件和影响范围。

Please use GitHub private vulnerability reporting if available. Otherwise open a request for a private contact channel without sensitive details. Never attach credentials, session data or backups.

## 数据边界

- 显示账号时会读取本机登录文件中的身份字段。登录在官方客户端完成。额度和会话查询使用客户端附带的 CLI，可能触发官方服务的网络请求。
- 账号昵称及额度缓存保存在本机偏好设置。历史预览、交接笔记、剪贴板和备份可能包含敏感内容。请在复制、同步或分享前检查。
- 共享通过本地符号链接连接数据库、会话和索引。不同账号可能看到同一份对话、项目路径及工具状态。不要跨组织或信任边界开启。
- 客户端文件格式和登录机制可能变化。遇到数据库版本不符、目录异常或身份不匹配时请停止切换，保留原目录和备份。
- 任务检测只能看到本地部分状态。切换前结束任务和相关命令行工具。双窗口快切时避免并发编辑同一文件。
- 卸载助手不会清理账号、会话和共享链接。卸载前先断开共享，并在各自的官方客户端中退出不再使用的账号。
