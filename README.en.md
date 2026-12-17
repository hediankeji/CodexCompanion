# CodexCompanion

[中文](README.md) · [MIT](LICENSE) · macOS 14 or later · Apple Silicon and Intel

A native macOS menu bar utility for switching Codex desktop profiles and checking quota snapshots. This independent community project is unaffiliated with OpenAI. The interface is in Chinese.

![Account dashboard mockup using fictional data](Design/Accounts-v1.png)

## Quick start

Install a compatible official ChatGPT or Codex desktop app in the system or user Applications directory. Sign in and complete a local conversation. Download a DMG or PKG from this repository’s Releases page, or build with Xcode Command Line Tools from the repository root.

```bash
bash build.sh
open "$HOME/Applications/Codex 多账号助手.app"
```

The build overwrites the assistant at that location. Release apps are ad hoc signed and have no Apple notarization. Verify the source and checksums before installing.

1. Choose **添加账号** to add a profile. Finish existing tasks, then select **切换账号**. Normal switching requests a graceful exit before starting another environment.
2. Choose **保持独立** to keep data separate. Sign in from the official client. Use **刷新全部额度** for quota snapshots. Check timestamps before relying on cached values.
3. For two persistent windows, use **… → 双窗口快切**. This experimental mode uses a separate login and history directory. It changes window focus. It cannot transfer a live conversation or verify billing for the next request.

## Data and limitations

The primary home is `~/.codex`. Extra profiles and backups are under `~/Library/Application Support/CodexCompanion`. The helper reads local login metadata for display and uses the bundled CLI for session and quota queries. Removing a card hides it. Sign out in the official app.

Optional history sharing links local databases and session files. Edits and deletions affect every linked profile. Keep personal and work environments separate. Never run two clients against the same shared history. Before disconnecting, return to the primary profile, close other tools and preserve all backups. Client updates may change private storage formats.

See [security reporting](SECURITY.md), [development](CONTRIBUTING.md) and the [Chinese user guide](docs/usage.zh-CN.md).
