# PC Cleanup — desktop app

English | [繁體中文](#繁體中文)

A desktop app for Windows, Linux and macOS (Tauri 2 + React), built on the same scripts as the Claude Code skill in this repo: PowerShell on Windows, Python on Linux and macOS.

**Linux and macOS are a preview.** The app has run only on GitHub's virtual machines there; nobody has yet clicked OK in the confirmation dialog and completed a cleanup on a real Linux desktop or a real Mac.

- **Works without AI**: the Cleanup wizard runs scan → select → confirm → clean → report on its own.
- **Bring your own model**: the AI assistant tab talks to Anthropic Claude, OpenAI, Google Gemini, xAI Grok, Ollama, LM Studio, or any OpenAI-compatible endpoint. API keys are stored in Windows Credential Manager, the macOS keychain or the Linux Secret Service (GNOME Keyring, KWallet, ...), never in a file. When no such store is available, the key is not saved.
- **MCP server**: `pc-cleanup --mcp` exposes the same tools over stdio to MCP clients such as Claude Desktop, Claude Code, Cursor, LM Studio, and Gemini CLI. Settings → MCP shows a config snippet to paste.
- **Command line**: `pc-cleanup-cli list-tools` / `pc-cleanup-cli <tool> --json-file args.json` (a console program built from the same crate) runs the same tools without a window and prints JSON, for agents without MCP. `pc-cleanup --cli ...` also works; on Windows, PowerShell does not wait for the GUI build or keep its exit code. Setup for each agent: [docs/agent-integration.md](../docs/agent-integration.md).
- **One-click connect** (Settings): *Sign in with OpenRouter* (browser sign-in, OAuth PKCE; one account covers Claude, GPT, Gemini and Grok, billed to your OpenRouter credits), *Add to Claude Desktop* (writes the MCP entry into `claude_desktop_config.json` after a confirmation dialog and a backup, so you can use your own Claude subscription there), and *Detect local models* (Ollama, LM Studio). Claude Pro/Max subscriptions cannot be used directly by third-party apps; Anthropic's terms only allow that inside Anthropic's own apps, which is why the Claude Desktop route exists.

## Install

Download from the [0.3.0 release](https://github.com/ChiJiun/pc-cleanup-skill/releases/tag/app-v0.3.0).

| System | File | Command line tool |
|---|---|---|
| Windows 10 / 11, installer (current user, no administrator rights) | `pc-cleanup-0.3.0-windows-x64-setup.exe` | `pc-cleanup-cli.exe` in the installation folder, `%LOCALAPPDATA%\PC Cleanup` |
| Windows, no installation (needs WebView2, built into Windows 11) | `pc-cleanup-0.3.0-windows-x64-portable.exe` | `pc-cleanup-0.3.0-windows-x64-cli.exe` |
| Debian 12, Ubuntu 22.04 or later, x86-64 | `pc-cleanup-0.3.0-linux-x64.deb` | `/usr/bin/pc-cleanup-cli` |
| Other Linux distributions, x86-64 | `pc-cleanup-0.3.0-linux-x64.AppImage` | the AppImage itself with `--cli` |
| macOS, Apple silicon and Intel | `pc-cleanup-0.3.0-macos-universal.dmg` | `/Applications/PC Cleanup.app/Contents/MacOS/pc-cleanup-cli` |

**Check the file** against `SHA256SUMS.txt` in the same release: `Get-FileHash <file> -Algorithm SHA256` (PowerShell), `sha256sum <file>` (Linux), `shasum -a 256 <file>` (macOS).

**Windows.** The files are not code-signed, so SmartScreen may warn about an unknown publisher.

**Python (Linux and macOS).** Python 3.9 or later is required. The app looks only in standard system locations, not in your home folder (pyenv, conda). When Python is missing it shows how to install it and never installs it itself. On a Mac, run `xcode-select --install` or use the installer from [python.org](https://www.python.org/downloads/macos/).

**Linux.**
- deb: `sudo apt install ./pc-cleanup-0.3.0-linux-x64.deb`. Python, GTK 3 and WebKitGTK 4.1 are installed as dependencies.
- AppImage: `chmod 755 pc-cleanup-0.3.0-linux-x64.AppImage`, then run it. (With `chmod +x`, some systems leave the file writable by your group, and the app then refuses to add it to Claude Desktop.) The AppImage needs glibc 2.35 or later, the graphics libraries `libEGL.so.1` and `libGLESv2.so.2` (present on normal desktops; packages `libegl1` and `libgles2` on Debian and Ubuntu) and FUSE; without FUSE, add `--appimage-extract-and-run`. In that mode it cannot be added to Claude Desktop automatically, because its location is temporary.
- Keep the AppImage in a fixed place that other users cannot write to. If you move it later, connect Claude Desktop again.

**macOS: first start.** The app has only a free ad-hoc signature and is not notarized by Apple, so macOS blocks it the first time ([Apple's instructions](https://support.apple.com/guide/mac-help/mh40616/mac)):
1. Open the dmg and drag **PC Cleanup** to **Applications**. Do not run it from the dmg.
2. Open it once. macOS says it cannot be opened; close the message.
3. Open **System Settings → Privacy & Security** and scroll down to **Security**.
4. Click **Open** next to the message about PC Cleanup, then **Open Anyway**. The button is available for about an hour after step 2.
5. Enter your login password.

The ad-hoc signature is different in every version. After an update, macOS may ask again whether PC Cleanup may read the API key saved in your keychain.

### Upgrading from "Windows PC Cleanup"

Version 0.2.0 was called "Windows PC Cleanup". Windows treats the new name as a different program: installing 0.3.0 does not replace the old version, and you would have two entries, two shortcuts and two folders (`%LOCALAPPDATA%\Windows PC Cleanup` and `%LOCALAPPDATA%\PC Cleanup`).

1. Quit the app, and quit Claude Desktop and other MCP clients that are using it.
2. In **Settings → Apps → Installed apps**, uninstall **Windows PC Cleanup**. Leave "Delete the application data" unchecked.
3. Install 0.3.0.
4. If you had added the app to Claude Desktop, open **Settings** in PC Cleanup and choose **Reconnect**. The MCP server is now called `pc-cleanup`; the old entry `windows-pc-cleanup` is renamed in place. For other MCP clients, change the name and the path yourself; tool permissions saved under the old name have to be granted again.

Settings (`%APPDATA%\WindowsPcCleanup`), API keys and sessions (`%USERPROFILE%\PCCleanup`) are kept; the old folder and credential names are used on purpose. For the portable version, just replace the exe and choose Reconnect.

## Differences between systems

| | Windows | Linux | macOS |
|---|---|---|---|
| Scans, tiered cleanup, health check, report | Yes | Yes | Yes |
| Permanent deletion | Cache and temp folders found by the scan | Only caches on a checked list | Only caches on a checked list |
| Move a scanned item to the Trash (`move_to_trash`) | No | Yes | Yes |
| File organization and undo | Yes | No | No |
| Move large folders to another drive, and back | Yes | No | No |
| Installed programs, git project list, general-rule scan | Yes (the last two through MCP and the command line) | No | No |
| Dry run before the confirmation dialog, so a refused item is reported without asking you | No | Yes | Yes |

Tools that a system does not have are not listed in the app, MCP or the command line.

## Safety model

- Every action that changes the computer (`apply: true`) shows a **native confirmation dialog** from the backend. The UI, the built-in AI, and MCP clients can only *request* an action; only a click on OK runs it. Cancel is the default button. On Linux and macOS, OK can be clicked only after about one second, and nothing is run when the dialog is closed, gets no answer for 5 minutes or cannot be shown.
- `clear_folder` / `clean_old_files` only accept folders listed by the latest `scan_cleanup_targets` with a matching `Action`. `clean_old_files` always excludes `Temp\claude`.
- (Windows) `organize_apply` only accepts plan files inside the current session; `organize_plan` never passes `-AllowUnsafeRoot`.
- (Windows) `relocate_apply` only accepts folders that the latest `relocate_scan` marked `candidate`; `relocate_undo` only accepts move records inside the sessions folder. Every file is verified before the copy on C: is permanently removed. Calls with a record do a dry run first, the dialog describes what that run found, and the script stops if the situation has changed by the time you confirm. External drives are always refused.
- With **Redact** on (the default), paths under your user folder and the computer name are masked before anything is sent to a cloud model. Local models (localhost) receive the raw text.
- Redaction applies only to the built-in AI chat. In MCP and CLI mode, tool results are returned unredacted to the MCP client or calling program.
- Scripts are embedded in the program and re-extracted before every run, so an edited copy on disk is overwritten: to `%LOCALAPPDATA%\WindowsPcCleanup\runtime-<version>` on Windows, `~/.local/share/pc-cleanup` on Linux and `~/Library/Application Support/pc-cleanup` on macOS. On Linux and macOS, unexpected extra files in that folder stop the run.

## Build

Requirements: Rust (stable), Node.js 22+, pnpm, and the [system packages Tauri needs](https://v2.tauri.app/start/prerequisites/) (on Linux also `libdbus-1-dev`).

```bash
cd app
pnpm install
pnpm tauri dev      # development
pnpm tauri build    # release: NSIS installer (Windows), deb and AppImage (Linux), app and dmg (macOS)
pnpm test           # front-end unit tests (vitest)
cd src-tauri && cargo test
```

## Release

1. Raise the version everywhere (`python3 -m unittest discover -s tests/unix -t tests/unix -p test_version.py` lists the places) and write `docs/releases/<version>.md`. Never publish different contents under the same version: the extracted scripts are kept per version, and a file removed later would be treated as an unexpected extra file.
2. Push a tag such as `app-v0.3.0`. `.github/workflows/release-app.yml` checks the versions, packages all three systems, checks the packaged files on clean machines, writes `SHA256SUMS.txt`, and creates a **draft** release with `docs/releases/<version>.md` as its text.
3. A maintainer reviews the draft and publishes it.

`.github/workflows/package-app.yml` does the packaging and the checks without a release. It runs on pull requests that change packaging-related files, and can be started manually.

## Code signing

Windows releases are currently unsigned, so SmartScreen may warn about an unknown publisher. The plan is to apply for free open-source signing from the [SignPath Foundation](https://signpath.org/); once approved, add their signing step to `package-app.yml` after packaging.

macOS releases have an ad-hoc signature (`signingIdentity: "-"` in `src-tauri/tauri.macos.conf.json`). Notarization needs a paid Apple Developer account and can be added later ([Tauri's guide](https://v2.tauri.app/distribute/sign/macos/)).

## Sponsorship

Set your account names in `src/funding.ts` (desktop app) and `.github/FUNDING.yml` (GitHub Sponsor button).

---

## 繁體中文

這是 Windows、Linux、macOS 的桌面程式（Tauri 2 + React），和這個 repo 的 Claude Code skill 共用同一套腳本：Windows 用 PowerShell，Linux 與 macOS 用 Python。

**Linux 與 macOS 是預覽版。** 在這兩個系統上只在 GitHub 的虛擬機執行過，還沒有人在實際的 Linux 桌面或 Mac 上按過「確定」並完成清理。

- **不接 AI 也能用**：「清理精靈」可以獨立完成「掃描 → 勾選 → 確認 → 清理 → 報告」。
- **自選模型**：「AI 助理」可以連 Anthropic Claude、OpenAI、Google Gemini、xAI Grok、Ollama、LM Studio，或任何 OpenAI 相容端點。API key 存在 Windows 認證管理員、macOS 鑰匙圈或 Linux 的 Secret Service（GNOME Keyring、KWallet 等），不會寫進檔案；沒有這種儲存區時就不儲存。
- **MCP server**：`pc-cleanup --mcp` 會以 stdio 提供同一套工具，給 Claude Desktop、Claude Code、Cursor、LM Studio、Gemini CLI 等 MCP 用戶端使用。「設定 → MCP」有可以直接貼上的設定片段。
- **命令列**：`pc-cleanup-cli list-tools`／`pc-cleanup-cli <工具名> --json-file args.json`（同一個 crate 建置的主控台程式）不開視窗執行同一套工具並輸出 JSON，給不支援 MCP 的 agent 使用。`pc-cleanup --cli ...` 也能用；在 Windows 上，PowerShell 不會等視窗版結束，也拿不到結束代碼。各 agent 的設定方式見 [docs/agent-integration.zh-TW.md](../docs/agent-integration.zh-TW.md)。
- **一鍵連結**（設定頁）：
  - 「用 OpenRouter 登入」：在瀏覽器登入（OAuth PKCE），一個帳號就能用 Claude、GPT、Gemini、Grok，費用由 OpenRouter 額度支付。
  - 「加入 Claude Desktop」：跳確認視窗並備份後，把 MCP 項目寫進 `claude_desktop_config.json`，讓你用自己的 Claude 訂閱。
  - 「偵測地端模型」：Ollama、LM Studio。
  - Claude Pro/Max 訂閱不能直接給第三方程式使用（Anthropic 條款只允許在 Anthropic 自家程式裡使用），所以提供 Claude Desktop 這條路。

### 安裝

從 [0.3.0 的 Release](https://github.com/ChiJiun/pc-cleanup-skill/releases/tag/app-v0.3.0) 下載。

| 系統 | 檔案 | 命令列工具 |
|---|---|---|
| Windows 10／11，安裝檔（只裝給目前使用者，不需要系統管理員權限） | `pc-cleanup-0.3.0-windows-x64-setup.exe` | 安裝資料夾 `%LOCALAPPDATA%\PC Cleanup` 裡的 `pc-cleanup-cli.exe` |
| Windows，免安裝（需要 WebView2，Windows 11 已內建） | `pc-cleanup-0.3.0-windows-x64-portable.exe` | `pc-cleanup-0.3.0-windows-x64-cli.exe` |
| Debian 12、Ubuntu 22.04 以上，x86-64 | `pc-cleanup-0.3.0-linux-x64.deb` | `/usr/bin/pc-cleanup-cli` |
| 其他 Linux 發行版，x86-64 | `pc-cleanup-0.3.0-linux-x64.AppImage` | AppImage 本身加 `--cli` |
| macOS，Apple 晶片與 Intel 共用 | `pc-cleanup-0.3.0-macos-universal.dmg` | `/Applications/PC Cleanup.app/Contents/MacOS/pc-cleanup-cli` |

**核對檔案**：和同一個 Release 的 `SHA256SUMS.txt` 比對。PowerShell 用 `Get-FileHash <檔名> -Algorithm SHA256`，Linux 用 `sha256sum <檔名>`，macOS 用 `shasum -a 256 <檔名>`。

**Windows**：檔案沒有程式碼簽章，SmartScreen 可能會警告「未知的發行者」。

**Python（Linux 與 macOS）**：需要 3.9 以上。只找系統標準位置，不找家目錄裡的 pyenv 或 conda。沒有時會顯示安裝方法，不會自動安裝。Mac 請執行 `xcode-select --install`，或用 [python.org](https://www.python.org/downloads/macos/) 的安裝程式。

**Linux**
- deb：`sudo apt install ./pc-cleanup-0.3.0-linux-x64.deb`，會一起安裝 Python、GTK 3 與 WebKitGTK 4.1。
- AppImage：先 `chmod 755 pc-cleanup-0.3.0-linux-x64.AppImage` 再執行（用 `chmod +x` 的話，有些系統會讓同群組的人仍可修改這個檔案，程式就會拒絕把它加入 Claude Desktop）。需要 glibc 2.35 以上、顯示用的 `libEGL.so.1` 與 `libGLESv2.so.2`（一般桌面都有；Debian、Ubuntu 的套件是 `libegl1`、`libgles2`）與 FUSE；沒有 FUSE 時加上 `--appimage-extract-and-run`，但這樣執行時位置是暫時的，不能一鍵加入 Claude Desktop。
- AppImage 請放在固定、其他使用者不能寫入的位置；之後搬動的話要重新連結 Claude Desktop。

**macOS 第一次開啟**：程式只有免費的 ad-hoc 簽章，沒有經過 Apple 公證，所以第一次會被 macOS 擋下（[Apple 的說明](https://support.apple.com/zh-tw/guide/mac-help/mh40616/mac)）：
1. 打開 dmg，把 **PC Cleanup** 拖到「**應用程式**」。不要直接從 dmg 執行。
2. 打開一次。macOS 會說無法打開，關掉那個訊息。
3. 打開「**系統設定 → 隱私權與安全性**」，往下捲到「**安全性**」。
4. 在 PC Cleanup 的訊息旁按「**打開**」，再按「**強制打開**」。第 2 步之後約一小時內才有這個按鈕。
5. 輸入登入密碼。

ad-hoc 簽章每一版都不同，更新後 macOS 可能會再次詢問是否允許 PC Cleanup 讀取鑰匙圈裡的 API key。

### 從 Windows PC Cleanup 升級

0.2.0 的名稱是「Windows PC Cleanup」。改名後 Windows 會當成另一個程式：安裝 0.3.0 不會取代舊版，清單、捷徑與資料夾都會有兩份（`%LOCALAPPDATA%\Windows PC Cleanup` 與 `%LOCALAPPDATA%\PC Cleanup`）。

1. 關閉程式，以及正在使用它的 Claude Desktop 等 MCP 用戶端。
2. 到「**設定 → 應用程式 → 已安裝的應用程式**」移除 **Windows PC Cleanup**，不要勾選刪除應用程式資料。
3. 安裝 0.3.0。
4. 加入過 Claude Desktop 的話，在 PC Cleanup 的「**設定**」按「**重新連結**」。MCP server 現在叫 `pc-cleanup`，舊項目 `windows-pc-cleanup` 會在原位置改名。其他 MCP 用戶端請自己改名稱與路徑；以舊名稱儲存的工具權限要重新允許。

設定（`%APPDATA%\WindowsPcCleanup`）、API key 與工作階段（`%USERPROFILE%\PCCleanup`）都會保留，資料夾與認證的舊名稱是刻意沿用的。免安裝版只要換掉 exe，再按「重新連結」。

### 各系統的差異

| | Windows | Linux | macOS |
|---|---|---|---|
| 掃描、分級清理、健康檢查、報告 | 有 | 有 | 有 |
| 永久刪除 | 掃描找到的快取與暫存資料夾 | 只限查證過的快取名單 | 只限查證過的快取名單 |
| 把掃描到的項目移到垃圾桶（`move_to_trash`） | 沒有 | 有 | 有 |
| 檔案整理與還原 | 有 | 沒有 | 沒有 |
| 把大資料夾搬到其他磁碟與搬回 | 有 | 沒有 | 沒有 |
| 已安裝程式、git 專案清單、通則掃描 | 有（後兩項透過 MCP 與命令列） | 沒有 | 沒有 |
| 跳確認視窗前先試跑，會被拒絕的項目直接回報 | 沒有 | 有 | 有 |

該系統沒有的工具，不會出現在畫面、MCP 與命令列。

### 安全設計

- **確認視窗**：任何會改動電腦的動作（`apply: true`），都由後端跳出**原生確認視窗**。介面、內建 AI、MCP 用戶端都只能「提出」要求，使用者按「確定」才會執行；預設按鈕是「取消」。Linux 與 macOS 的「確定」約 1 秒後才能按；視窗被關閉、5 分鐘沒有回應或開不起來，都不會執行。
- **清理範圍**：`clear_folder`／`clean_old_files` 只接受最近一次 `scan_cleanup_targets` 列出、而且 `Action` 相符的資料夾。`clean_old_files` 一定排除 `Temp\claude`。
- **整理檔案**（Windows）：`organize_apply` 只接受目前工作階段內的計畫檔；`organize_plan` 不會加 `-AllowUnsafeRoot`。
- **搬到其他磁碟**（Windows）：`relocate_apply` 只接受最近一次 `relocate_scan` 標示為 `candidate` 的資料夾；`relocate_undo` 只接受工作階段資料夾內的搬移紀錄。逐檔核對內容相同後，才永久移除 C 槽那份；帶搬移紀錄的呼叫會先試跑，確認視窗依試跑的結果說明，確認之後情況變了腳本就不執行；外接磁碟一律拒絕。
- **遮蔽**：開啟「遮蔽」時（預設開啟），送到雲端模型前會把使用者資料夾底下的路徑和電腦名稱遮蔽掉。地端模型（localhost）收到的是原文。
- **MCP／CLI 不遮蔽**：遮蔽只在內建 AI 聊天中生效。MCP 與 CLI 模式下，工具結果會原樣交給 MCP 用戶端或呼叫的程式。
- **腳本來源**：腳本內嵌在程式裡，每次執行前都會重新解壓，磁碟上的副本被改過也會被覆寫。位置：Windows 是 `%LOCALAPPDATA%\WindowsPcCleanup\runtime-<版本>`，Linux 是 `~/.local/share/pc-cleanup`，macOS 是 `~/Library/Application Support/pc-cleanup`。Linux 與 macOS 上，資料夾裡有多出來的檔案時會拒絕執行。

### 建置

需要的工具：Rust（stable）、Node.js 22 以上、pnpm，以及 [Tauri 需要的系統套件](https://v2.tauri.app/start/prerequisites/)（Linux 另外要 `libdbus-1-dev`）。指令見上方英文段落。

### 發佈

1. 各處版本號一起改（`python3 -m unittest discover -s tests/unix -t tests/unix -p test_version.py` 會列出位置），並寫好 `docs/releases/<版本>.md`。同一個版本不可以發佈不同的內容：解壓後的腳本依版本保存，之後移除的檔案會被當成多餘檔案。
2. 推送 `app-v0.3.0` 這類標籤。`.github/workflows/release-app.yml` 會檢查版本、打包三個系統、在乾淨的機器上檢查打包後的檔案、產生 `SHA256SUMS.txt`，再用 `docs/releases/<版本>.md` 當內文建立**草稿** Release。
3. 由維護者檢查草稿後發佈。

`.github/workflows/package-app.yml` 只打包與檢查，不建立 Release。PR 改到和打包有關的檔案時會執行，也可以手動執行。

### 程式碼簽章

Windows 目前發佈的是未簽章版本，所以 SmartScreen 可能會警告「未知的發行者」。預計申請 [SignPath Foundation](https://signpath.org/) 的免費開源簽章；通過後，在 `package-app.yml` 打包之後加上簽章步驟。

macOS 用 ad-hoc 簽章（`src-tauri/tauri.macos.conf.json` 的 `signingIdentity: "-"`）。公證需要付費的 Apple 開發者帳號，之後可以再補（[Tauri 的說明](https://v2.tauri.app/distribute/sign/macos/)）。

### 贊助

- 桌面版：在 `src/funding.ts` 填入帳號名稱。
- GitHub 的 Sponsor 按鈕：在 `.github/FUNDING.yml` 填入帳號名稱。
