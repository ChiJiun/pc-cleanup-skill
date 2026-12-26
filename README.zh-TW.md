[English](README.md) | 繁體中文

# pc-cleanup-skill

給 Claude Code 使用的電腦清理與健康檢查 skill，支援 Windows、macOS 與 Linux。它會先完整掃描、分級列出建議，**每一個會改動電腦的步驟都先徵求你的確認**，所有動作都有紀錄可以溯源，最後產生一份 HTML 總整報告。移到資源回收筒或垃圾桶的項目與整理過的檔案可以還原；永久刪除的項目（例如清掉的快取）不能還原。

文件與腳本輸出都支援繁體中文與英文（見下方「語言」）。

## 支援的系統

| | Windows 10／11 | macOS | Linux |
|---|---|---|---|
| 腳本 | PowerShell | Python 3.9 以上 | Python 3.9 以上 |
| 磁碟、記憶體、自動啟動項目、大型檔案掃描 | 有 | 有 | 有 |
| 快取、暫存、Docker | 有 | 有 | 有 |
| 系統層項目（只列出，附官方做法） | Windows.old、還原點、WinSxS 等 | Time Machine 快照、模擬器、備份等 | 套件快取、系統日誌、snap、Flatpak、舊核心等 |
| 開發產物、AI 工具工作區、大型映像 | 有 | 有 | 有 |
| 健康檢查與 HTML 報告 | 有 | 有 | 有 |
| 永久刪除快取 | 有 | 只限查證過的快取名單 | 只限查證過的快取名單 |
| 移到資源回收筒／垃圾桶 | 舊檔、檔案整理時移除的檔案 | 快取、開發產物、個別檔案 | 快取、開發產物、個別檔案 |
| 檔案整理 | 有 | 還沒有 | 還沒有 |
| 把大資料夾搬到其他磁碟（留下連結，可以還原） | 有 | 還沒有 | 還沒有 |
| 已安裝程式、通則掃描、git 專案清單 | 有 | 還沒有 | 還沒有 |
| 桌面版、MCP server、命令列程式 | 有 | 預覽 | 預覽 |

macOS 版只在 GitHub 的虛擬機測過，**沒有在實際的 Mac 上測過**。Linux 的腳本在 Ubuntu 測過（GitHub 的虛擬機與 WSL）。不支援伺服器。

**Linux 與 macOS 的桌面版是預覽版**：只在 GitHub 的虛擬機執行過，還沒有人在實際的電腦上按過確認視窗的「確定」並完成清理。

## 功能

這張表說明的是 Windows 版。macOS 與 Linux 請看上面的表格與 [macOS 與 Linux 指南](skills/pc-cleanup/references/zh-TW/unix-guide.md)。

| 階段 | 內容 |
|---|---|
| 掃描（唯讀） | 磁碟與記憶體概況、暫存／快取（涵蓋所有瀏覽器設定檔、通訊軟體與開發工具；npm／pip／uv／pnpm／go 用官方指令查實際位置；會辨識 junction 實際所在磁碟、程式是否使用中）、所有固定磁碟（含 C 槽）的大型檔案與資料夾大小、系統層項目（Windows.old、休眠檔／分頁檔、還原點、WinSxS、當機傾印等，需要管理員的值標成「需要管理員才能查看」而不會失敗）、已安裝程式與最後使用線索、開機啟動項與排程；用通則找快取、程式舊版本與大型資料（不需要逐一記住每個程式）；git 專案的大小、可重建的專案產物與最後修改時間（只看檔案系統，完全不執行 git、不讀 `.git` 裡的內容，是否已推送由你自己用 git 確認；預設只掃常見的開發資料夾，不掃下載、桌面、OneDrive、暫存、AppData） |
| 分級建議 | A 類低風險快取、B 類要你判斷（虛擬機、模擬器、遊戲、舊環境、程式舊版本、自己用 git 確認過的 git 專案與專案產物）、C 類需系統管理員或只能你自己做 |
| 清理 | 試跑 → 確認 → 執行；能進資源回收筒就不永久刪除；用官方指令與官方解除安裝程式 |
| 檔案整理 | 依類型＋主題產生預覽、敏感檔集中並提醒、重複檔以 SHA256 判斷；附還原腳本 |
| 搬到其他磁碟 | 把使用者資料夾裡的大資料夾（`.cargo`、`.rustup`、conda、VirtualBox VMs 等）從 C 槽搬到另一顆內接磁碟，原位置留下連結，原本的路徑照常可用。每個檔案都以 SHA256 核對過，才移除 C 槽那份；中斷的搬移可以復原或接續。工具有自己的改位置設定時會提示優先使用 |
| 健康檢查 | CPU 拆解到程式層級、記憶體、SSD 健康、系統磁碟剩餘空間過低、效能設定（電源計畫、儲存空間感知、非微軟服務、TRIM、磁碟最佳化排程、背景應用程式；只給建議，不修改設定）、電池健康度、裝置、Defender、非預期關機、藍色畫面、Windows Update 錯誤碼解讀、重複啟動的殘留程序；可搭配 computer use 檢視工作管理員 |
| HTML 總整報告 | 清理前後磁碟空間、每個動作的指令／實測釋放量／還原方式、健檢發現、整理統計、所有紀錄檔的 SHA256 |

## 桌面版（預覽）

[`app/`](app/README.md) 是用同一套腳本做成的獨立程式，可以在 Windows、Linux、macOS 使用，包含三種用法：
- 不需要 AI 的清理精靈。
- 可選的 AI 助理：Claude、ChatGPT、Gemini、Grok、Ollama、LM Studio。
- MCP server 模式（`pc-cleanup --mcp`）。

任何改動仍然要在原生確認視窗按下「確定」。git 專案掃描與通則掃描還沒有放進桌面版的畫面；在 Windows 上可以透過 skill、腳本，或讓 agent 經 MCP／命令列呼叫（`scan_git_projects`、`scan_app_data`）使用。

從 [0.3.0 的 Release](https://github.com/ChiJiun/pc-cleanup-skill/releases/tag/app-v0.3.0) 下載（[發布說明](docs/releases/0.3.0.md)）：

| 系統 | 檔案 |
|---|---|
| Windows 10／11 | `pc-cleanup-0.3.0-windows-x64-setup.exe`（安裝檔）或 `pc-cleanup-0.3.0-windows-x64-portable.exe`（免安裝） |
| Windows，只要命令列 | `pc-cleanup-0.3.0-windows-x64-cli.exe` |
| Debian 12、Ubuntu 22.04 以上 | `pc-cleanup-0.3.0-linux-x64.deb` |
| 其他 Linux 發行版（x86-64） | `pc-cleanup-0.3.0-linux-x64.AppImage` |
| macOS（Apple 晶片與 Intel） | `pc-cleanup-0.3.0-macos-universal.dmg` |

安裝步驟、macOS 第一次開啟的方法、核對檔案的方法，以及從「Windows PC Cleanup」升級的步驟，見 [app/README.md](app/README.md#安裝)。

## 安裝

**方法一：Claude Code plugin marketplace**

```
/plugin marketplace add ChiJiun/pc-cleanup-skill
/plugin install pc-cleanup@pc-cleanup-skill
```

**方法二：手動複製**

把 `skills/pc-cleanup` 整個資料夾複製到 `%USERPROFILE%\.claude\skills\`（Windows）或 `~/.claude/skills/`（macOS、Linux）。

### 從 windows-pc-cleanup 升級

這個專案原本叫 `windows-pc-cleanup-skill`，現在 plugin 和 skill 都改名為 `pc-cleanup`。裝過舊 plugin 的話，先移除舊 plugin 與舊 marketplace，再安裝新的。在終端機執行：

```
claude plugin uninstall windows-pc-cleanup@windows-pc-cleanup-skill
claude plugin marketplace remove windows-pc-cleanup-skill
claude plugin marketplace add ChiJiun/pc-cleanup-skill
claude plugin install pc-cleanup@pc-cleanup-skill
```

- 第一個指令如果說 plugin 沒有安裝，直接執行第二個：移除舊 marketplace 時會一併移除從它安裝的 plugin。當初安裝在專案範圍（project 或 local）的話，第一個和最後一個指令都要加 `--scope project`（或 `--scope local`），並在那個專案裡執行；最後一個指令沒加的話，會安裝給所有專案使用。
- 如果指令說找不到 marketplace，先執行 `claude plugin marketplace list`，用它列出的名稱。
- 完成後重新啟動 Claude Code，或在已經開著的工作階段執行 `/reload-plugins`。
- 手動複製的話，刪除 `%USERPROFILE%\.claude\skills\windows-pc-cleanup`，改複製 `skills/pc-cleanup`。兩個資料夾都在時，兩個 skill 都會載入。
- `%USERPROFILE%\PCCleanup` 裡的工作階段資料夾與紀錄會保留，仍可使用。桌面版也改名了，[升級步驟另外說明](app/README.md#從-windows-pc-cleanup-升級)。

### 其他 AI agent（MCP／命令列）

桌面版也可以當成 MCP server（`pc-cleanup --mcp`），給 Claude Desktop、Claude Code、OpenAI Codex CLI、Cursor、VS Code／GitHub Copilot 等 MCP 用戶端使用；不支援 MCP 的 agent 可以用輸出 JSON 的主控台命令列工具（`pc-cleanup-cli`）。各 agent 與各系統的設定方式、逾時設定與安全說明見 [docs/agent-integration.zh-TW.md](docs/agent-integration.zh-TW.md)。

任何改動都要在這台電腦的確認視窗按下「確定」。MCP 與 CLI 模式的工具結果**不會遮蔽**：本機路徑與檔名會原樣交給 MCP 用戶端。

## 使用

在 Claude Code 中直接說，例如：

- 「幫我清理電腦（或 Mac），釋放磁碟空間，動工前先跟我確認」
- 「整理我的下載資料夾」
- 「檢查電腦健康，看工作管理員有沒有異常」

也可以在 `skills/pc-cleanup` 資料夾裡單獨執行腳本。

Windows（都在 `scripts/windows/`）：

```powershell
$S = powershell -ExecutionPolicy Bypass -File scripts\windows\new-session.ps1 -Lang zh-TW
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-cleanup-targets.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-large-items.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-system-items.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-installed-apps.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-app-data.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-git-projects.ps1 -SessionDir $S   # 只看檔案系統，不執行 git
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-dev-artifacts.ps1 -SessionDir $S  # 建置產物、AI 工具工作區、大型映像；不執行 git
powershell -ExecutionPolicy Bypass -File scripts\windows\health-check.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\build-report.ps1 -SessionDir $S
```

會改動檔案的腳本（`clean-old-files.ps1`、`clear-folder.ps1`、`organize-apply.ps1`、`organize-undo.ps1`、`relocate-apply.ps1`、`relocate-undo.ps1`）**不加 `-Apply` 只會試跑**。沒有任何 Windows 腳本會刪除整個 git 專案。

macOS、Linux：

```bash
S="$(python3 scripts/unix/pc_cleanup.py new-session --lang zh-TW)"
python3 scripts/unix/pc_cleanup.py scan-overview --session-dir "$S"
python3 scripts/unix/pc_cleanup.py scan-cleanup-targets --session-dir "$S"
python3 scripts/unix/pc_cleanup.py scan-large-items --session-dir "$S"
python3 scripts/unix/pc_cleanup.py scan-dev-artifacts --session-dir "$S"   # 不執行 git
python3 scripts/unix/pc_cleanup.py scan-system-items --session-dir "$S"    # 不執行 sudo
python3 scripts/unix/pc_cleanup.py health-check --session-dir "$S"
python3 scripts/unix/pc_cleanup.py build-report --session-dir "$S"
```

`clear-folder`、`clean-old-files`、`trash` **不加 `--apply` 只會試跑**。前兩個是永久刪除，`trash` 可以還原。git 專案的根目錄一律拒絕；裡面有 git 專案的資料夾，不加 `--allow-git-repos` 也會拒絕。選項用 `python3 scripts/unix/pc_cleanup.py <子命令> --help` 查看。

## 語言

- Claude 會用你的語言回答，並在建立工作階段時對 `new-session.ps1` 傳入對應的 `-Lang`；之後同一個工作階段的腳本會自動沿用。
- 所有腳本都接受 `-Lang zh-TW` 或 `-Lang en`（macOS、Linux 是 `--lang`），控制腳本輸出訊息與 HTML 報告的語言。沒有指定時，依序採用：
  1. 環境變數 `PCC_LANG`（例如 `$env:PCC_LANG = 'en'`）
  2. 工作階段 `baseline.json` 裡記錄的語言（由 `new-session.ps1 -Lang` 寫入）
  3. 系統介面語言（`zh*` 用 `zh-TW`，其他用 `en`）
- 檔案整理規則（Windows）有兩份：`assets/organize-rules.default.json`（中文資料夾名稱，例如「文件」「圖片」）和 `assets/organize-rules.en.json`（英文資料夾名稱，例如 Documents、Images）。沒有用 `-RulesFile` 指定時依語言自動選擇。
- skill 本身以英文的 `SKILL.md` 為主，繁中對照版是 [SKILL.zh-TW.md](skills/pc-cleanup/SKILL.zh-TW.md)；參考文件的繁中版在 [`references/zh-TW/`](skills/pc-cleanup/references/zh-TW/)。

## 溯源與還原

- 每個工作階段的資料都在 `%USERPROFILE%\PCCleanup\<時間>\`（Windows）或 `~/PCCleanup/<時間>/`（macOS、Linux）。
- `actions.jsonl`：每個動作一行，記錄時間、指令、對象、實測釋放量、結果、還原方式。
- `clean-old-files-*.log`、`organize-plan-*.csv`、`organize-log-*.csv`：逐檔明細。（檔案整理只有 Windows 有。）
- `relocate-*.json`、`relocate-*-files.csv`（Windows）：資料夾搬到哪裡、進行到哪一步，以及每個檔案的大小與 SHA256。`relocate-undo.ps1` 使用其中的 JSON；新位置旁邊也留有一份，工作階段資料夾被刪掉時可以用。
- 檔案整理另外在整理目標底下留一份紀錄資料夾（含 `organize-undo.ps1`；資料夾名稱由規則檔的 `logFolder` 決定，中文規則為 `_整理紀錄`，英文規則為 `_organize-logs`），工作階段資料夾被刪也能還原。
- 整理紀錄 CSV 中送進資源回收筒的項目，`Final` 欄標記為語言無關的 `(RecycleBin)`；`organize-undo.ps1` 仍可讀取舊版紀錄的 `(資源回收筒)` 標記。
- `report.html` 列出所有紀錄檔的 SHA256，可以用來確認紀錄沒有被改過。

> 報告與紀錄含本機路徑和檔名，分享前請先檢查。

## 需求

- Windows 10 / 11，搭配 Windows PowerShell 5.1 或 PowerShell 7
- macOS 或 Linux，搭配 Python 3.9 以上；不必安裝任何套件。Mac 上沒有 Python 時，請自己先安裝 Xcode 命令列工具（`xcode-select --install`）或到 [python.org](https://www.python.org/downloads/) 下載 Python；skill 不會替你安裝
- 大部分功能不需要系統管理員權限，skill 也不會使用 `sudo`

## 開發

```powershell
powershell -ExecutionPolicy Bypass -File tests\run-tests.ps1
```

測試只在暫存資料夾中進行，不會動到你的檔案。腳本必須存成 **UTF-8 with BOM**（測試會檢查）。測試也會檢查 skill、外掛與桌面版的版本號一致（`common.ps1`、`pcclib/__init__.py`、`.claude-plugin/plugin.json`、`app/package.json`，以及 `app/src-tauri/` 的 `tauri.conf.json`、`Cargo.toml`、`Cargo.lock`），改版時要一起改。`tests/unix/test_version.py` 另外檢查有沒有 `docs/releases/<版本>.md`，以及兩份 README 有沒有列出該版本的檔名。

桌面版前端另有單元測試：`cd app && pnpm test`。

macOS 與 Linux 腳本：`python3 -m unittest discover -s tests/unix -t tests/unix`。測試使用暫存的家目錄。

## 參考

設計時參考了 BleachBit、WinDirStat、FluentCleaner、sifty、kondo、npkill、幾個 macOS 清理 skill，以及 Playwright、JetBrains、Ollama 與 Microsoft 的官方清理說明，詳見 [prior-art.md](skills/pc-cleanup/references/zh-TW/prior-art.md)。

## 授權

MIT
