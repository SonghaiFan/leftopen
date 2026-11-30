<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/brand/lockup-dark.svg" />
    <img src=".github/brand/lockup-light.svg" width="360" alt="LeftOpen" />
  </picture>
</h1>

<p align="center"><b>See what your tools left running on localhost, and close what you no longer need.</b></p>

<p align="center">看清 localhost 上留下的服务，轻轻关上不再需要的端口。</p>

<p align="center"><a href="https://leftopen.songhai.site/">Website / 网站</a> · <a href="https://github.com/SonghaiFan/leftopen/releases/latest">Download / 下载</a> · <a href="#installation--安装">Install / 安装</a> · <a href="#cli--命令行">CLI / 命令行</a></p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/preview-dark.png" />
  <img src="assets/preview.png" width="375" alt="LeftOpen menu bar panel showing ports, processes and projects." />
</picture>

> When I have several coding agents working in parallel, dev servers and test runners keep starting up on different ports. By the end of the day there are always a few still running.
>
> 当我并行让多个 agent 写代码时，开发服务器和测试服务会不断启动，监听不同的端口。忙完一天，电脑里往往留下不少还开着的服务。
>
> Existing tools are either too much, or only tell you "port in use" without saying which process it is or which project it came from.
>
> 现有工具要么太复杂，要么只能告诉你“端口被占用”，却说不清它到底属于哪个进程、可能来自哪个项目。
>
> So I made **LeftOpen**. It sits quietly in the menu bar and shows you the listening ports, the processes behind them and the projects they probably belong to. Once you've had a look, you close the ones you no longer need.
>
> 所以我做了 **LeftOpen**。它安静地待在菜单栏里，帮你一眼看清正在监听的端口、对应的进程，以及可能关联的项目。确认之后，你可以关闭那些不再需要的服务。
>
> *Close the doors that were left ajar, gently.*
>
> *把那些虚掩着的门，轻轻关上。*

---

> This project is evolving quickly and will remain free and open source forever. If you’ve downloaded it or are using it, please **Star** the repository and [**Follow @SonghaiFan**](https://github.com/SonghaiFan) to keep up with my projects. Your Star is my biggest source of support and motivation to keep building.
>
> 这个项目正在快速迭代，并将永久免费开源。如果你已经下载或正在使用，欢迎 **Star** 收藏项目，并 [**Follow @SonghaiFan**](https://github.com/SonghaiFan) 关注后续项目动态。你的 Star 是对我最大的支持，也是我持续开发的最大动力。

## Installation / 安装

### Homebrew (recommended) / Homebrew（推荐）

```bash
brew install --cask songhaifan/tap/leftopen
```

Supports Apple Silicon and Intel Macs running macOS Sonoma (14.0+). The app and bundled CLI are universal binaries, signed with a Developer ID and notarized by Apple.

支持运行 macOS Sonoma (14.0+) 的 Apple Silicon 和 Intel Mac。App 与附带的 CLI 均为通用二进制，由 Apple Developer ID 签名并经 Apple 公证。

### Manual download / 手动下载

Get `LeftOpen-release.zip` from [GitHub Releases](https://github.com/SonghaiFan/leftopen/releases/latest), unzip, and move `LeftOpen.app` to `/Applications`.

前往 [GitHub Releases](https://github.com/SonghaiFan/leftopen/releases/latest) 下载 `LeftOpen-release.zip`，解压后将 `LeftOpen.app` 移至「应用程序」。

---

## Design & Features / 核心设计

- **Knows whose port it is.** Walks up from the process's working directory to `.git`, `package.json`, `pyproject.toml`, `Cargo.toml` or `go.mod`, or resolves the owning `.app`. Global npm packages, `python -m` modules and standalone services (Redis, Postgres, Ollama…) are named too, so you rarely see a bare `node` or `python`.<br>**知道端口是谁的。** 从进程的工作目录向上找 `.git`、`package.json`、`pyproject.toml`、`Cargo.toml`、`go.mod`，或者解析它所属的 `.app`。全局 npm 包、`python -m` 模块和 Redis / Postgres / Ollama 这类独立服务也按名字识别，很少再看到一个光秃秃的 `node` 或 `python`。
- **Real icons, nothing bundled.** Uses the `.app` icon when there is one; otherwise the icon the project or package ships itself (Tauri/Electron app icon, the favicon declared in `index.html`, `public/` conventions); otherwise the favicon served by the local server; otherwise a symbol.<br>**真实图标，不预存。** 有 `.app` 就用它的图标；否则用项目或包自己带的（Tauri / Electron app icon、`index.html` 声明的 favicon、`public/` 约定）；否则向本机服务器抓 favicon；再没有才用符号。
- **Grouped by who started them.** Dev Servers (from a project, terminal, editor or agent), Background Services (launchd: brew services, login items), Apps and System. The group is also how a port is closed for good, and each one says so: SIGTERM for dev servers, `brew services stop …` for services launchd would restart, quitting the app for apps.<br>**按来历分组。** 开发服务器（从项目、终端、编辑器或 agent 启动）、后台服务（由 launchd 管理：brew services、登录项）、App 和系统。分组即关闭方式，每组都写明：开发服务器发 SIGTERM，launchd 会重启的服务提示 `brew services stop …`，App 的端口需要退出 App。
- **Closes gently first.** Sends `SIGTERM` and re-checks process identity. If a single-process close still leaves it listening after five seconds, that process is marked and the warning explains that closing it again within two minutes sends `SIGKILL`. The second click or swipe is the deliberate force-close action; existing safety protections and identity checks still apply.<br>**先轻轻关闭。** 发送 `SIGTERM`，关闭前重新核对进程身份。单独关闭一个进程后等待五秒，如果仍在监听，该进程会显示失败提示；警告会说明两分钟内再次点击或右滑关闭将发送 `SIGKILL`。第二次关闭操作就是明确的强制关闭，原有安全保护和身份核验仍然生效。
- **Local vs LAN.** Tells apart ports bound to `127.0.0.1` from ones on `0.0.0.0` or a LAN address.<br>**本机还是局域网。** 区分绑在 `127.0.0.1` 的端口和绑在 `0.0.0.0` / 局域网地址上的端口。
- **Hidden ports.** Hide selected ports from the list, search, menu bar count, and change sounds in **Settings → Ports → Hidden Ports**, or choose **Hide Port** from its context menu. Enter ports with Return or commas, or paste several at once. Each saved port becomes a tag; click its × to show that port again. Services keep running.<br>**隐藏端口。** 在 **设置 → 端口 → 隐藏端口** 中添加端口，或右键选择 **隐藏端口**，即可从列表、搜索、菜单栏计数和变化提示音中排除。输入端口后按回车或逗号添加，也可一次粘贴多个端口。已保存的端口显示为标签，点击 × 后恢复显示。服务仍继续运行。
- **Appearance.** Choose System, Light or Dark in **Settings → General**, alongside language, login startup and sounds. **Projects** shows the local address service's health.<br>**外观。** 在 **设置 → 通用** 中选择跟随系统、浅色或深色，同页提供语言、登录启动与声音设置。**项目** 页显示本地地址服务的健康状态。
- **Quiet by default.** Native SwiftUI `MenuBarExtra`. No Dock icon, no telemetry, and no background service unless you opt into fixed addresses. The only request that leaves this Mac is a daily check of the latest GitHub release, which you can turn off in Settings.<br>**默认安静。** 原生 SwiftUI `MenuBarExtra`。无 Dock 图标，无遥测；除非启用固定地址，否则没有后台服务。唯一离开这台 Mac 的网络请求是每天向 GitHub 查询一次最新版本，可在设置中关闭。
- **Fixed project addresses.** Give a dev server a stable `https://myapp.localhost` URL that follows it across port changes, powered by bundled [Portless](https://github.com/vercel-labs/portless). See [below](#fixed-project-addresses--固定项目地址).<br>**固定项目地址。** 为开发服务器分配稳定的 `https://myapp.localhost`，端口变化后自动跟随，由内置的 [Portless](https://github.com/vercel-labs/portless) 提供。详见[下文](#fixed-project-addresses--固定项目地址)。
- **Same engine in the terminal.** The app ships a `leftopen` CLI with identical inference and safety rules.<br>**终端里是同一个引擎。** App 附带 `leftopen` 命令行工具，推断和安全规则完全一致。

---

## Fixed project addresses / 固定项目地址

Dev servers move between ports; their address doesn't have to. LeftOpen bundles [Portless](https://github.com/vercel-labs/portless) 0.15.7 and Node 24.14.0, so there's nothing extra to install.

开发服务器的端口会变，地址可以不变。LeftOpen 内置 [Portless](https://github.com/vercel-labs/portless) 0.15.7 和 Node 24.14.0，无需另外安装。

1. **One-time setup:** Turn on **Settings → Projects → Fixed addresses**. macOS asks for authorization to trust a local CA, install a loopback-only HTTPS service on the selected proxy port (443 by default), and manage exact `/etc/hosts` entries. Only explicit Settings actions ask; project actions and background scans never do.<br>**首次设置：** 开启 **设置 → 项目 → 固定地址**。macOS 会请求授权，用于信任本地 CA、在所选代理端口（默认 443）安装只监听本机的 HTTPS 服务，并管理精确的 `/etc/hosts` 条目。只有设置页的明确操作会请求授权；项目操作和后台扫描都不会。
2. **Per project:** start the project as usual, then click **Enable fixed address** in its port details. It's reachable at `https://myapp.localhost`.<br>**每个项目：** 照常启动项目，在端口详情点击 **启用固定地址**，即可通过 `https://myapp.localhost` 访问。

How it behaves:

工作方式：

- **Verified before forwarding.** LeftOpen checks the project root, executable, working directory, hashed command identity and live listener before following a port change. Ambiguous or unrelated listeners, HTTPS-only upstreams and non-web ports are never forwarded. If the dev server rejects the hostname, the details show why; project files are never edited.<br>**确认后才转发。** 跟随端口变化前，核对项目目录、可执行文件、工作目录、参数摘要和当前监听进程。归属不明确或无关的监听者、仅 HTTPS 的上游和非 Web 端口不会被转发。开发服务器拒绝新主机名时在详情中显示原因，不修改项目文件。
- **Start stopped projects.** Saved projects that aren't running show **Start** when they have a dev script, using Portless's own launcher (free-port allocation, framework arguments, worktree naming). Projects without a dev script can declare one in `.claude/launch.json` (`runtimeExecutable`, `runtimeArgs`, `port`); LeftOpen runs it through `portless run` without a shell, only when you click **Start**. `portless.json` and the `"portless"` key in `package.json` are read by Portless itself. LeftOpen never reconstructs commands from process arguments. Projects with neither can right-click their shortcut and choose **Copy Setup Prompt for AI**, then paste it into a coding agent to create `.claude/launch.json`.<br>**启动已停止的项目。** 已保存但未运行的项目有开发脚本时显示 **启动**，使用 Portless 自身的启动器（分配空闲端口、适配框架参数、区分 worktree）。没有开发脚本的项目可在 `.claude/launch.json` 中声明启动命令（`runtimeExecutable`、`runtimeArgs`、`port`），仅在你点击 **启动** 时通过 `portless run` 运行，不经过 shell。`portless.json` 和 `package.json` 的 `"portless"` 字段由 Portless 自身读取。不从进程参数猜启动命令；两者都没有的项目可右键快捷方式选择 **复制给 AI 的设置提示词**，粘贴给编程 agent 来创建 `.claude/launch.json`。
- **Leases, not permanent rules.** Mappings for observed services use short leases that expire when LeftOpen stops scanning and restore on launch. Disabling an address doesn't stop the project. The HTTPS service stays installed across app quits; if port 443 is already taken, LeftOpen reports it instead of taking over.<br>**短期租约，而非永久规则。** 扫描到的服务使用短期映射，LeftOpen 停止扫描后失效，下次打开时恢复。停用地址不会停止项目。HTTPS 服务在退出 App 后仍保留；443 已被占用时显示原因，不抢占。
- **For agents and scripts:** `leftopen url [name|port|path]` prints verified addresses (`--json` for structured output), and `leftopen --json` includes `fixedURL` for matching services.<br>**供 Agent 与脚本使用：** `leftopen url [名称|端口|路径]` 输出已确认的地址（加 `--json` 获取结构化结果），`leftopen --json` 为对应服务增加 `fixedURL`。

Earlier HTTP addresses keep working; finish the HTTPS upgrade from the same Settings page. Portless (Apache-2.0) and Node ship with their licenses.

已有的 HTTP 地址继续可用，可在同一设置页完成 HTTPS 升级。Portless（Apache-2.0）与 Node 随附各自的许可证。

**Address settings:** Settings → Projects has a single fixed-address row, with no manual port configuration. Initial setup prefers 443, automatically trying 8443–8462 on conflict within the same authorization. Successful setup remembers the selected port and includes it in opened/copied URLs. Other listeners are never stopped; failures retain copyable diagnostics. Ports are not automatically migrated while LeftOpen-launched projects run. Turning off removes managed routes but preserves bindings, certificates and the proxy without stopping project servers; stop LeftOpen-launched projects first.

**固定地址设置：** 在「设置 → 项目」一行开启或关闭固定地址，无需手动配置端口。首次设置优先使用 443；冲突时在同一次授权中尝试 8443–8462，成功后记住端口，打开和复制的地址会自动带上它。不会终止其他占用者；无法安全安装时保留错误和可复制诊断。通过 LeftOpen 启动的项目运行时不自动迁移端口。关闭固定地址会撤下路由，保留绑定、证书和代理，不关闭项目服务器；通过 LeftOpen 启动的项目需先停止。

---

## Why LeftOpen? (Common Use Cases) / 为什么选择 LeftOpen？（解决的核心痛点）

- **Fix "Port already in use" (`EADDRINUSE`)**: When your dev server fails because port 3000, 5173, or 8080 is blocked by a lingering process, LeftOpen shows you what's running and shuts it down gently—without restarting your terminal or machine.<br>**解决端口被占用问题（`EADDRINUSE` / Port in use）**：开发服务启动失败提示端口 3000、5173 或 8080 被占用时，LeftOpen 让你在菜单栏或终端快速定位残留进程并一键关闭，无需重启终端或 Mac。
- **Identify the project, not just a generic `node` or `python` PID**: Tools like `lsof -i` or `kill-port` only report raw PIDs or ambiguous process names. LeftOpen tracks the working directory and project root (`package.json`, `Cargo.toml`, `pyproject.toml`, `go.mod`, `.git`), giving you full context before taking action.<br>**定位真实项目，告别模糊的 `node` / `python` PID**：`lsof -i` 和普通端口清理脚本只能提供裸 PID 或进程名。LeftOpen 自动向上追溯工作目录（识别 `package.json`、`Cargo.toml`、`pyproject.toml`、`go.mod`、`.git` 等），显示真实项目名称与应用图标。
- **Spot accidental LAN exposure**: See at a glance whether a port is bound strictly to `127.0.0.1` (local only) or `0.0.0.0` (accessible to anyone on your local network/Wi-Fi).<br>**发现意外的局域网暴露（LAN Exposure）**：清晰区分仅本机可见（`127.0.0.1`）与暴露在局域网（`0.0.0.0` / 网卡 IP）的服务，防止本地开发或测试数据库在公共 Wi-Fi 中无意公开。
- **Graceful SIGTERM vs. destructive `kill -9`**: Unlike blunt force-killing scripts, LeftOpen re-verifies PID and start time, shows sibling ports, and issues a standard `SIGTERM` so servers can clean up sockets, flush logs, and exit cleanly.<br>**先给进程正常退出的机会**：优先发送 `SIGTERM`，让服务运行清理钩子与保存状态；仍未停止时，再次点击或右滑关闭会强制结束，同时重新核验 PID、启动时间和受影响端口。

---

## CLI / 命令行

Available in the terminal right after installing:

安装后即可在终端直接运行：

```bash
# List every listening port and its owner (or: leftopen list)
leftopen

# Explain one port
leftopen 3000

# Open http://localhost:3000 in the default browser
leftopen open 3000

# Print a project's verified fixed address (e.g. https://myapp.localhost)
leftopen url myapp

# Close the process on a port (SIGTERM, asks first)
leftopen close 3000

# Structured JSON output
leftopen --json
```

Sample output:

输出示例：

```text
LEFT OPEN
26 listening ports · 17 processes · 1 projects · 8 LAN-visible

MY PROJECTS (2)
PORT    PID      OWNER          PROCESS    AGE      SCOPE
5173    76344    visdelta       node       2h       LOCAL
         ↳ ~/Documents/visdelta
5511    4999     visdelta       node       27m      LOCAL
         ↳ ~/Documents/visdelta

APPLICATIONS (16)
PORT    PID      OWNER          PROCESS    AGE      SCOPE
5000    696      ControlCenter  Control    3d       LAN
9222    36824    Google Chrome  Chrome     5h       LOCAL

SERVICES (3)
PORT    PID      OWNER          PROCESS    AGE      SCOPE
11434   911      Ollama         ollama     1d       LOCAL

LOCAL = this Mac only · LAN = may be reachable from your local network
```

---

## Development / 构建与测试

Maintainers: [one-click releases](docs/releasing.md).

维护者参见[一键发布流程](docs/releasing.md)。

```bash
# Tests
swift test

# Build one replaceable local test app (hidden .build/local-app.noindex)
Scripts/build-app.sh

# Build, run, and remove the test app when it exits
python3 Scripts/dev-app.py run

# Remove a build-only test app
python3 Scripts/dev-app.py clean
```

Local builds use the name **LeftOpen Test** and a separate bundle identifier. They never install into `/Applications`. Cleanup refuses active app/runtime processes and only removes its managed output. Quit the test app before cleaning. Fixed-address services and other user data are not reset. CI and release packaging continue to set an explicit `LEFTOPEN_OUTPUT_DIR`; do not use versioned `dist/` folders for routine local tests.

本地构建名为 **LeftOpen Test**，使用独立 bundle ID，不会安装到 `/Applications`。清理只处理脚本管理的输出目录，发现 App 或内置进程仍在运行时会拒绝删除，请先退出测试版。固定地址服务和其他用户数据不会被重置。CI 与正式打包继续显式指定 `LEFTOPEN_OUTPUT_DIR`；日常测试请勿再生成多个 `dist/` 版本目录。

---

## License / 许可证

[MIT License](LICENSE)

## Uninstall / 卸载

For complete removal, use **LeftOpen → Settings → About → Uninstall LeftOpen…**. Direct `brew uninstall` only removes the app and CLI; services, certificates and settings may remain. If already removed, reinstall the app and use its uninstaller. See [complete uninstall](docs/uninstall.md).

完整卸载请使用 **LeftOpen → 设置 → 关于 → 卸载 LeftOpen…**。直接运行 `brew uninstall` 只移除应用和 CLI，可能留下后台服务、证书和配置。如果已删除应用，请重新安装后使用应用内卸载功能。详见[完整卸载说明](docs/uninstall.md)。

---

<!-- series-footer:start -->

<p align="center">
<a href="https://github.com/SonghaiFan/her-os"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/her-os.svg" width="32" height="32" alt="her-os" title="her-os" /></a>&nbsp;
  <a href="https://github.com/SonghaiFan/leftopen"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/leftopen.svg" width="32" height="32" alt="LeftOpen" title="LeftOpen" /></a>&nbsp;
  <a href="https://github.com/SonghaiFan/token-flow"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/token-flow.svg" width="32" height="32" alt="Token Flow" title="Token Flow" /></a>&nbsp;
  <a href="https://github.com/SonghaiFan/aboard"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/aboard.svg" width="32" height="32" alt="Aboard" title="Aboard" /></a>&nbsp;
  <a href="https://github.com/SonghaiFan/roc-ui"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/roc.svg" width="32" height="32" alt="ROC" title="ROC" /></a>&nbsp;
  <a href="https://github.com/SonghaiFan/structured-text"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/structured-text.svg" width="32" height="32" alt="Structured Text" title="Structured Text" /></a>&nbsp;
  <a href="https://github.com/SonghaiFan/tasty-text"><img src="https://raw.githubusercontent.com/SonghaiFan/SonghaiFan/main/assets/series/tasty-text.svg" width="32" height="32" alt="Tasty Text" title="Tasty Text" /></a>
</p>

<p align="center"><sub>Franklin series · Made by <a href="https://github.com/SonghaiFan">Songhai Fan</a></sub></p>

<!-- series-footer:end -->

<p align="right">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/brand/frank-signature-dark.svg" />
    <img src=".github/brand/frank-signature-light.svg" width="72" alt="Frank" />
  </picture>
</p>
