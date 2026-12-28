# CodexCompanion

[中文](README.md) · [MIT](LICENSE) · macOS 13 or later · Apple Silicon and Intel

A native macOS menu bar utility for switching Codex desktop profiles and checking quota snapshots. This independent community project is unaffiliated with OpenAI. The interface is in Chinese.

![Account dashboard mockup using fictional data](Design/Accounts-v1.png)

## Quick start

Install a compatible official ChatGPT or Codex desktop app in the system or user Applications directory. Sign in and complete a local conversation. Download a DMG or PKG from this repository’s Releases page, or build with Xcode Command Line Tools from the repository root.

```bash
bash build.sh
open "$HOME/Applications/Codex 多账号助手.app"
```

The build overwrites the assistant at that location. Release apps are ad hoc signed and have no Apple notarization. Verify the source and checksums before installing.

1. Choose **添加账号**, enter a nickname and click **保存并登录** to open the official client in an independent profile. If you cancel the switch, use **切换账号** to sign in later. Switching keeps the original client running. Use **仅切换，不同步** for local window activation without starting a sync. Only the explicit restart action requests a graceful exit.
2. Profiles start independently. Sign in from the official client. Use **刷新全部额度** for quota snapshots. Check timestamps before relying on cached values.
3. For two persistent windows, use **… → 双窗口快切**. This experimental mode uses a separate login and history directory. It changes window focus. It cannot transfer a live conversation or verify billing for the next request.

## Data and limitations

The primary home is `~/.codex`. Extra profiles and backups are under `~/Library/Application Support/CodexCompanion`. The helper reads local login metadata for display and uses the bundled CLI for session and quota queries. Removing a card hides it. Sign out in the official app.

Enable **启用与主账号同步** only for mutually trusted profiles. The helper activates the selected window first, then copies local project settings and session files in the background. Use **同步** to retry. The official client may filter conversations by account. Divergent histories are preserved separately.

Legacy history sharing links local databases and session files. Edits and deletions affect every linked profile. Keep personal and work environments separate. Never run two clients against the same shared history. Before disconnecting, return to the primary profile, close other tools and preserve all backups. Client updates may change private storage formats.

See [security reporting](SECURITY.md), [development](CONTRIBUTING.md) and the [Chinese user guide](docs/usage.zh-CN.md).
