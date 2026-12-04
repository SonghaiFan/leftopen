<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/brand/lockup-dark.svg" />
    <img src=".github/brand/lockup-light.svg" width="360" alt="LeftOpen" />
  </picture>
</h1>

<p align="center"><b>Native macOS menu bar app and CLI for inspecting and closing listening localhost ports.</b></p>

<p align="center">用于查看并关闭本机监听端口的原生 macOS 菜单栏应用与命令行工具。</p>

<p align="center"><a href="https://leftopen.songhai.site/">Website / 官网</a> · <a href="https://github.com/SonghaiFan/leftopen/releases/latest">Releases</a> · <a href="https://github.com/SonghaiFan/leftopen/issues">Issues</a></p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/preview-dark.png" />
  <img src="assets/preview.png" width="375" alt="LeftOpen menu bar panel showing ports, processes and projects." />
</picture>

LeftOpen is a native macOS Sonoma (14.0+) SwiftUI menu bar app (`LeftOpenApp`) and shared-engine CLI (`leftopen`) that maps listening ports to owning projects, processes, and optional fixed `.localhost` HTTPS routes via bundled Portless. For end-user overview, Homebrew installation (`brew install --cask songhaifan/tap/leftopen`), and feature guides, visit [leftopen.songhai.site](https://leftopen.songhai.site/) (see [docs/uninstall.md](docs/uninstall.md) for complete removal).

LeftOpen 是面向 macOS Sonoma (14.0+) 的原生 SwiftUI 菜单栏应用（`LeftOpenApp`）与共享引擎命令行工具（`leftopen`），用于识别监听端口对应的项目与进程，并可通过内置 Portless 管理固定 `.localhost` HTTPS 地址。终端用户介绍、Homebrew 安装（`brew install --cask songhaifan/tap/leftopen`）与使用说明请访问 [leftopen.songhai.site](https://leftopen.songhai.site/)（完整卸载见 [docs/uninstall.md](docs/uninstall.md)）。

### AI Sessions / AI 会话

Coding-agent processes (Claude Code, Codex, Antigravity, Gemini CLI) get their own **AI Sessions** section, titled with the conversation's name and shown with the tool's icon. Names come from each tool's own local records, read only: `~/.claude/sessions/<pid>.json`, `~/.codex/session_index.jsonl`, and Antigravity's `conversation_summaries.db`. They are never treated as project servers, so "Close All" and `leftopen close --all-projects` leave them alone. Turn them off in Settings › Ports › Show AI sessions, or pass `--no-ai` to the CLI.

Claude Code、Codex、Antigravity、Gemini CLI 等编程助手进程单独显示在 **AI 会话** 分组中，以对话名称和对应工具的图标显示。名称只读取各工具的本地记录。它们不会被当作项目服务器，因此“全部关闭”和 `leftopen close --all-projects` 不会关闭它们。可在 设置 › 端口 › 显示 AI 会话 中关闭，或在命令行使用 `--no-ai`。

## Quick Start / 本地运行

Prerequisites: macOS 14.0+, Swift 6.0 (Xcode Command Line Tools), and Python 3 (for dev and packaging helper scripts).

前置环境：macOS 14.0+、Swift 6.0（Xcode Command Line Tools）与 Python 3（用于本地开发与打包辅助脚本）。

```bash
git clone https://github.com/SonghaiFan/leftopen.git
cd leftopen

# Run Swift unit tests
swift test

# Run the CLI directly via SwiftPM
swift run leftopen --json

# Build, launch, and auto-clean an isolated local test app
python3 Scripts/dev-app.py run
```

Local builds run as **LeftOpen Test** under `.build/local-app.noindex` with a separate bundle identifier and never install into `/Applications`. Quit the test app before running `python3 Scripts/dev-app.py clean`; CI and release builds pass `LEFTOPEN_OUTPUT_DIR` explicitly (see [docs/releasing.md](docs/releasing.md)).

本地构建产物名为 **LeftOpen Test**，位于 `.build/local-app.noindex` 并使用独立 bundle ID，不会安装到 `/Applications`。运行 `python3 Scripts/dev-app.py clean` 前请先退出测试版应用；CI 与正式发布显式指定 `LEFTOPEN_OUTPUT_DIR`（详见 [docs/releasing.md](docs/releasing.md)）。

## Architecture & Structure / 技术栈与目录结构

- **Stack**: Swift 6.0, SwiftPM (`Package.swift`), SwiftUI (`MenuBarExtra`), macOS process/socket inspection, and bundled Node.js + Portless runtime for optional fixed project addresses.<br>**技术栈**：Swift 6.0、SwiftPM（`Package.swift`）、SwiftUI（`MenuBarExtra`）、macOS 进程与端口检测，以及用于可选固定项目地址的内置 Node.js + Portless 运行时。

```text
Sources/LeftOpenCore/   Shared port discovery, project/owner inference, safety checks, and Portless engine
Sources/LeftOpenApp/    SwiftUI menu bar app, settings panels, and app resources
Sources/LeftOpenCLI/    leftopen terminal executable (list, <port>, open, url, close, --json)
Tests/                  Swift (LeftOpenCoreTests, LeftOpenAppTests), Portless JS, Homebrew Ruby, and Python tests
Scripts/                Local dev runner (dev-app.py), app build (build-app.sh), Portless prep, and release signing
Resources/ & docs/      App icon, Info.plist, Homebrew/Portless assets, landing page, and release/uninstall docs
```

## Development & Testing / 开发与测试

| Command / 命令 | Description / 说明 |
| --- | --- |
| `swift test` | Run SwiftPM unit test suites (`LeftOpenCoreTests` and `LeftOpenAppTests`)<br>运行 SwiftPM 单元测试套件（`LeftOpenCoreTests` 与 `LeftOpenAppTests`） |
| `swift run leftopen` | Build and execute the `leftopen` CLI target<br>编译并运行 `leftopen` 命令行目标 |
| `python3 Scripts/dev-app.py run` | Build, launch, and remove the isolated local test app on exit<br>构建并启动隔离的本地测试版 App，退出后自动清理 |
| `Scripts/build-app.sh` | Build the replaceable local test `.app` bundle (uses `LEFTOPEN_OUTPUT_DIR` in CI/release)<br>构建可替换的本地测试 `.app` 包（CI/发布通过 `LEFTOPEN_OUTPUT_DIR` 指定输出目录） |
| `python3 Scripts/dev-app.py clean` | Remove managed local test app output<br>清理脚本管理的本地测试 App 构建产物 |
| `python3 -m unittest discover -s Tests/ReleaseTests` | Run Python unit tests for release scripts<br>运行发布脚本的 Python 单元测试 |
| `python3 Tests/test_legacy_app_icon.py` | Verify legacy app icon packaging<br>校验旧版应用图标打包逻辑 |
| `ruby Tests/HomebrewTests/uninstall_test.rb` | Verify Homebrew uninstall safeguards<br>校验 Homebrew 卸载测试 |

## Contributing / 参与贡献

1. Fork this repository and create a branch from `main`.<br>Fork 本仓库并从 `main` 创建开发分支。
2. Run `swift test`, `Scripts/build-app.sh`, and any relevant script/Homebrew/Portless tests locally.<br>在本地运行 `swift test`、`Scripts/build-app.sh` 以及相关的脚本 / Homebrew / Portless 测试。
3. Open a pull request describing the motivation, behavior changes, and verification performed.<br>提交 Pull Request，说明改动背景、行为变化与本地验证情况。

## License / 许可证

[MIT License](LICENSE). Bundled [Portless](https://github.com/vercel-labs/portless) (Apache-2.0) and Node.js runtimes ship with their respective licenses. Claude and Google Gemini fallback marks (used only when the tool's app is not installed) come from [Simple Icons](https://simpleicons.org) (CC0-1.0); the trademarks belong to their owners.

采用 [MIT 许可证](LICENSE)。随附的 [Portless](https://github.com/vercel-labs/portless)（Apache-2.0）与 Node.js 运行时各自保留其原始许可证。

---

<!-- series-footer:start -->

<p align="center">
<a href="https://github.com/SonghaiFan/her-os"><picture data-monochrome="her-os"><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/her-os-dark.png"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/her-os.png" width="32" height="32" alt="her-os" title="her-os" /></picture></a>&nbsp;
  <a href="https://github.com/SonghaiFan/leftopen"><picture data-monochrome="leftopen"><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/leftopen-dark.png"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/leftopen.png" width="32" height="32" alt="LeftOpen" title="LeftOpen" /></picture></a>&nbsp;
  <a href="https://github.com/SonghaiFan/token-flow"><picture data-monochrome="token-flow"><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/token-flow-dark.png"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/token-flow.png" width="32" height="32" alt="Token Flow" title="Token Flow" /></picture></a>&nbsp;
  <a href="https://github.com/SonghaiFan/aboard"><picture data-monochrome="aboard"><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/aboard-dark.png"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/aboard.png" width="32" height="32" alt="Aboard" title="Aboard" /></picture></a>&nbsp;
  <a href="https://github.com/SonghaiFan/roc-ui"><picture data-monochrome="roc"><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/roc-dark.png"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/roc.png" width="32" height="32" alt="ROC" title="ROC" /></picture></a>&nbsp;
  <a href="https://github.com/SonghaiFan/structured-text"><picture data-monochrome="structured-text"><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/structured-text-dark.png"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/structured-text.png" width="32" height="32" alt="Structured Text" title="Structured Text" /></picture></a>&nbsp;
  <a href="https://github.com/SonghaiFan/tasty-text"><picture data-monochrome="tasty-text"><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/tasty-text-dark.png"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/tasty-text.png" width="32" height="32" alt="Tasty Text" title="Tasty Text" /></picture></a>
</p>

<p align="center"><sub>Franklin series · Made by <a href="https://github.com/SonghaiFan">Songhai Fan</a></sub></p>

<!-- series-footer:end -->

<p align="right">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/brand/frank-signature-dark.svg" />
    <img src=".github/brand/frank-signature-light.svg" width="72" alt="Frank" />
  </picture>
</p>
