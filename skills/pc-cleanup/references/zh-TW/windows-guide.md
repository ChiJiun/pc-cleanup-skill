[English](../windows-guide.md) | 繁體中文

# Windows 指南

**只適用 Windows**（`scripts/windows/*.ps1`）。macOS 與 Linux 請看 [unix-guide.md](unix-guide.md)。流程、最高原則與確認規則在 [SKILL.zh-TW.md](../../SKILL.zh-TW.md)，這裡只放各腳本的細節。

## 執行環境

- 腳本在 skill 資料夾底下的 `scripts/windows/`，相容 Windows PowerShell 5.1 與 PowerShell 7。用 `powershell -ExecutionPolicy Bypass -File <腳本> ...` 執行。下面範例中的 `scripts/windows/...` 都是相對於本 skill 資料夾；目前目錄不同時請改用完整路徑（例如 `%USERPROFILE%\.claude\skills\pc-cleanup\scripts\windows\...` 或 plugin 安裝的位置）。
- 腳本檔是 **UTF-8 with BOM**（5.1 沒有 BOM 會把中文讀成亂碼）。修改後要保留 BOM。
- 從 PowerShell 7 經由其他行程（bash、cmd、node、agent）啟動 Windows PowerShell 5.1 時，可能繼承到 PowerShell 7 的 `PSModulePath`，有些內建指令（例如 `Get-FileHash`）會變成找不到。腳本不依賴受影響的指令；自己要用這些指令時，先確認能用。
- 大多數掃描不需要系統管理員權限。需要權限的項目（Windows Update 快取、系統 Temp、`Optimize-VHD`、WinSxS 分析、系統還原點用量、Minidump、Prefetch）就列為「請使用者自己做」，並附上步驟。腳本不會嘗試提權，沒有權限也不會失敗，而是把這些值標成 `needs-admin`。
- 常見的 PowerShell 陷阱見 [powershell-pitfalls.md](powershell-pitfalls.md)。
- 檔案整理規則也依語言自動選擇（沒有指定 `-RulesFile` 時）：`assets/organize-rules.default.json` 用中文資料夾名稱（例如「文件」「圖片」），`assets/organize-rules.en.json` 用英文資料夾名稱（例如 Documents、Images）。

## 唯讀掃描（第 1 步）

所有腳本都要帶 `-SessionDir $S`。

| 腳本 | 內容 | 備註 |
|---|---|---|
| `scan-overview.ps1` | 硬體、磁碟、記憶體、記憶體占用前幾名 | 數秒 |
| `scan-cleanup-targets.ps1` | 暫存、快取（Chrome／Edge／Brave 的每個設定檔、Firefox、Teams、VS Code、Slack、Spotify、Zoom、Steam 著色器快取、套件管理器含 Cargo、Go、Maven、pnpm）、資源回收筒、Docker、使用者資料夾的 junction | 會標出實際所在磁碟與「程式使用中」。npm／pip／uv／pnpm／yarn／Go 有安裝時用它們自己的指令（例如 `npm config get cache`）查實際位置；加 `-SkipToolQueries` 可略過這些指令。查詢用的程式只有從 `PATH` 裡的完整路徑項目（`X:\`、`X:/` 或 `\\主機\` 開頭）找到時才執行。`PATH` 含 `.`、相對路徑或不完整的項目（`node_modules\.bin`、`C:foo`、`\foo`、`/foo`），而程式是經由這種項目找到時，就不執行：記在 `toolQueriesSkipped`、輸出會註明，該項目改用預設位置。`dockerStatus` 說明 Docker 的查詢結果：`ok`（用量在 `docker`）、`no-result`（有安裝，但沒有啟動或查詢失敗；不是掃描錯誤）、`not-installed`（沒有安裝）、`not-run`（沒有執行，見 `toolQueriesSkipped`） |
| `scan-startup.ps1` | 開機啟動項目（含是否已停用）、登入時執行的排程工作 | |
| `scan-large-items.ps1` | 大型檔案；各磁碟根目錄（**含系統磁碟**）、使用者資料夾、`AppData\Local`、Windows 資料夾底下的資料夾大小 | 每顆磁碟只用快速走訪器走一次，整顆磁碟通常數分鐘。**放背景執行。** 一般權限讀不到的資料夾記在 `rootTotals.UnreadableDirs`（大小是下限）。刻意不掃的位置與原因在 `skippedRoots` |
| `scan-system-items.ps1` | 系統層項目：`Windows.old`、`$WINDOWS.~BT`／`~WS`、`hiberfil.sys`、`pagefile.sys`／`swapfile.sys`、系統還原點與陰影複製、WinSxS、傳遞最佳化快取、Windows 錯誤報告、Minidump／`MEMORY.DMP`、縮圖快取 | 全部是 C 類。需要管理員才能取得的值（WinSxS 分析、陰影複製用量、Minidump）標成 `needs-admin`，`AdminSteps` 附使用者自己查看的步驟；不要嘗試提權 |
| `scan-installed-apps.ps1` | 已安裝程式（Uninstall 登錄機碼：HKLM 64／32 位元與 HKCU）：發行者、版本、安裝日期、估計與實測大小、位置、有沒有 `UninstallString`、最後使用的線索 | 只列出，不解除安裝。約 2～4 分鐘（主要花在量測安裝資料夾大小；加 `-SkipFolderSize` 不到 1 分鐘） |
| `scan-dev-artifacts.ps1` | AI 工具工作區（Claude Code `Temp\claude` 各 session 與對應的專案、標題、scratchpad 裡最大的資料夾；Codex `文件\Codex` 各任務；Claude／ChatGPT／Codex 的 Microsoft Store 版在 `Packages` 裡的快取）、大型映像與封存（`.img`、`.iso`、`.vhd(x)`、`.vmdk`、`.qcow2`、`.wim`、大型 `.zip`／`.7z`；稀疏檔用實際佔用），以及開發建置產物（Rust `target`、最外層的 `node_modules`、Python `.venv`／`venv`、`__pycache__`、`.next`／`.nuxt`／`.turbo`、專案的 `.gradle`、旁邊有專案檔的 `build`／`dist`、`.pytest_cache`、`.mypy_cache`，以及 `scan-git-projects.ps1` 認得的其他種類（用同一份規則）：.NET 的 `bin`／`obj`、Maven 的 `target`、Unity 的 `Library`／`Temp`、Flutter 的 `build`、PHP 的 `vendor` 等，`Kind` 是 `project-artifact`、種類在 `Extra.artifactKind`、風險 B） | 唯讀，不執行任何外部工具，結果寫進 `dev-artifacts.json`。每一項都有 `InUse`（附原因）、`Risk`、`Method`、`CheckBefore`。走訪所有固定磁碟（或 `-Roots`），排除 Windows、Program Files、`$Recycle.Bin`、System Volume Information，不跟隨 junction；`-MaxDepth` 預設 12。整顆磁碟要數分鐘，**放背景執行**。git 專案與 worktree 裡的產物也會列出，標 `InGitRepo` 與 `GitRepo`（最外層的專案資料夾），`gitRepoArtifacts` 列出全部。`scan-git-projects.ps1` 可能也列出其中一部分：`build-report.ps1` 會把完整路徑相同的合併成一筆、大小只算一次，不要自己把兩支的數字相加。程式自己管理的位置（暫存以外的 `AppData`、`~\.vscode`、`.cargo`、`~\.codex`、`~\go`、`site-packages` 等）不列出；但裡面若有 git 專案（例如 `~\.codex\worktrees` 的 Codex worktree、`~\go\src\...`），專案裡的產物會列出，標 `Extra.toolManagedLocation`，風險至少 B；這可能是其他程式或外掛自己的 git clone，刪除後該程式可能要重新安裝，要告訴使用者。`-Roots`、`-CodexDirs`、`-ClaudeTempDir`、`-ClaudeProjectsDir` 必須在本機固定磁碟上（UNC、網路磁碟機會略過並記在 `skippedPaths`；`-Roots` 指到不存在的資料夾也會記在這裡）。session 或任務裡有 git 專案時標在 `Extra.containsGitRepos`，只依名稱判斷（`.git` 資料夾、`.git` 檔案、`.git` 連結，或有 HEAD＋`objects`＋`refs` 且沒有 `index` 的 bare 專案）；和 `scan-git-projects.ps1` 一樣不執行 git，也不開啟 `.git` 裡的檔案。AI 工作區的大小是實際佔用（稀疏映像只算實際配置的空間）。WSL／Docker／掛載中的虛擬磁碟另列在 `excludedImages` |
| `scan-app-data.ps1` | 用**通則**找空間，不需要逐一記住每個程式：依名稱找快取資料夾（`AppData` 裡任何位置的 `Code Cache`、`GPUCache`、`ShaderCache`、`DXCache`、`Cache`…，以及 `~\.cache` 底下每個工具的資料夾）；同一層有較新版本、而且 90 天沒有任何檔案變動的舊版本（例如 `IntelliJIdea2026.3` 旁的 `IntelliJIdea2024.1`、`chromium-1140` 旁的 `chromium-1091`）；大型資料夾（`~\.ollama`、`~\.android`、`AppData` 裡的大資料夾）與其中多少比例很久沒動 | 在 `scan-cleanup-targets.ps1` 之後執行，已列過的位置不會重複列。已知程式在 `Hint` 附上官方清理方式（Playwright、JetBrains、Ollama、DirectX 著色器快取、編輯器擴充功能、Android、Docker、LM Studio、Hugging Face）。項目是 A 類（瀏覽器核心與顯示卡快取）或 B 類 |
| `scan-git-projects.ps1` | 常見開發資料夾（使用者資料夾底下的 `source`、`repos`、`Code`、`Projects`、`dev`、`GitHub`，`文件\GitHub`，以及各磁碟根目錄的 `Code`、`src`、`repos`、`Projects`、`dev`、`GitHub`；不找 `Downloads`、`Desktop`、OneDrive、暫存、`AppData`）底下的 git 專案，只看檔案系統：路徑、總大小、可重建的專案產物大小（`node_modules`、`target`、`.venv`、`bin`／`obj`…，依資料夾名稱與同層的專案檔判斷）、檔案的最後修改時間，以及 `.git` 是資料夾、檔案（另外建立的 worktree 或子模組）還是連結（未展開） | **完全不執行 git，也不讀 `.git` 裡任何檔案**（不讀 `HEAD`、設定、`FETCH_HEAD`、`.git` 檔的內容），只列舉名稱、大小與時間，不跟進任何 junction／符號連結。所以不知道有沒有未提交或未推送的內容，也不給保留／可移除的判斷。要告訴使用者「本工具不對 repo 執行 git，是否已推送請自行確認」（例如 `git status`、`git stash list`、`git log --branches --not --remotes`）。原因：專案可能來自別人，它的設定或指標檔可以讓 git（或讀檔的 PowerShell）經 SMB 連到其他電腦，或執行 repo 裡指定的指令。`-Roots` 可改掃本機固定磁碟上的其他位置；不要指到下載資料夾等放來路不明檔案的地方。輸出會列出實際掃描的資料夾 |
| `health-check.ps1` | CPU 拆解、記憶體、磁碟健康與剩餘空間（系統磁碟門檻較嚴）、電池、裝置、Defender、事件紀錄、Windows Update 錯誤、重複／殘留程序、效能設定（電源計畫／電源模式、儲存空間感知、非微軟自動啟動服務、SSD TRIM、磁碟最佳化排程、背景應用程式） | 見下方「健康檢查」。設定只讀取、不修改 |
| `scan-memory.ps1` | 記憶體元兇：已認可（commit）／上限、分頁檔、Standby／Modified、壓縮記憶體、核心集區；依應用程式彙總（子程序歸到根應用）、父程序已結束的殘留程序與可能來源、取樣期間持續成長的程序、WSL 用量與 `.wslconfig` | 預設取樣 30 秒（`-SampleSeconds 0` 不取樣）。使用者說「記憶體不夠」「電腦很卡」時優先跑。只讀取，結果寫進 `memory.json`。結果裡的命令列會把使用者名稱、電腦名稱與常見形式的機密（`--token x`、`PASSWORD=x`、`-u 帳號:密碼`、`Authorization:`／`Cookie:` 標頭、已知格式的 token）換掉；這是樣式比對，可能漏掉，把命令列轉給別人之前先看過 |

`scan-system-items.ps1` 另外回報 Compact OS 是否開啟（`compact-os`，附系統磁碟剩餘空間）；這是可以建議的設定，不是要刪除的東西。

**不走訪 Windows 沙箱／容器的資料。** 啟用 Windows 沙箱或容器功能的電腦，`%ProgramData%\Microsoft\Windows\Containers\Layers` 底下有很多 layer。每開啟或列舉 layer 裡的一個資料夾，Windows 的驅動程式 `wcifs.sys` 就洩漏一份核心記憶體，只有重新啟動才會釋放（[microsoft/Windows-Containers#646](https://github.com/microsoft/Windows-Containers/issues/646)）；掃整顆系統磁碟一次可能漏掉約 0.6～1 GB。所以這裡的腳本都不進入任何 `...\Microsoft\Windows\Containers` 資料夾，`-Roots` 直接或經由連結指到它或它裡面時也一樣。掃描遇到時用代碼 `container-layers` 記下來（`large-items.json` 的 `skippedRoots`、`dev-artifacts.json` 的 `skippedPaths`、`git-projects.json` 的 `scope.skippedRoots`、`cleanup-targets.json`／`app-data.json`／`installed-apps.json` 的 `skippedRoots`），文字輸出與報告也會說明。要告訴使用者這個位置是刻意沒掃，大小沒有計入，所以包含它的大小都是下限。判斷依據是資料夾的位置，所以擋不到 Docker 的 `windowsfilter` 資料夾（Windows 容器映像），以及 `Containers` 用 junction 搬到別處後的目標；不要掃描這些位置或它們所在的整顆磁碟。確認不了路徑的實際位置時（路徑上的資料夾或連結讀不到），掃描也不接受：代碼是 `not-local`，文字輸出會寫出真正的原因。

**不要自己遞迴列舉 `C:\` 或 `C:\ProgramData`** 而不排除這個資料夾（`Get-ChildItem -Recurse`、`dir /s`、`robocopy /L`、`du`、`find`、`rg`，從 WSL 經由 `/mnt/c` 也一樣），改用掃描腳本。這個資料夾由 Windows 管理，不要手動刪除裡面的東西。

## 各分類常見的項目（第 2 步）

- **A 類（低風險）**：快取與暫存，刪了會自動重建。例如超過 7 天的 Temp 檔、瀏覽器／Teams／VS Code 快取（程式要先關）、套件管理器快取（用官方指令）、當機傾印、`scan-app-data.ps1` 找到的瀏覽器核心與顯示卡快取。
- **B 類（要使用者判斷）**：`scan-app-data.ps1` 找到的一般 `Cache` 資料夾、程式舊版本與大型資料夾、git 專案與它的專案產物（使用者自己用 git 確認已推送之後）、舊的 conda 環境、虛擬機、模擬器、遊戲、Downloads 裡的安裝檔與重複檔、AI 工具的舊 session 暫存。Claude Code session、Codex 任務、Python venv、大型映像也都屬於 B 類。對每一項提供判斷依據（最後使用時間、用途推測、設定檔內容），不要只丟一個大小。
- **C 類（只能使用者自己做或需要權限）**：系統 Temp、Windows Update 快取、`scan-system-items.ps1` 列出的所有項目（Windows.old、升級暫存、休眠檔、系統還原點、WinSxS、傳遞最佳化、錯誤報告、記憶體傾印、縮圖快取）、虛擬硬碟壓縮、開啟 Compact OS、換電池、更新驅動。給出官方做法（例如「設定 > 系統 > 儲存空間 > 暫存檔案」、磁碟清理、`powercfg /h off` 與它的副作用），讓使用者自己做。分頁檔與交換檔只列出供參考，絕對不要建議刪除。

## 執行使用者同意的項目（第 3 步）

- 每個項目執行前，再確認一次相關程式沒有在執行；執行中就跳過並記錄 `skipped`。
- Temp：`clean-old-files.ps1 -Path $env:TEMP -OlderThanDays 7 -ExcludeTopLevel claude -Apply`（先不加 `-Apply` 試跑）。會直接刪除、不進資源回收筒（見 SKILL 最高原則第 3 條的例外）。
- 快取資料夾：`clear-folder.ps1 -Path <路徑> -ProcessNames <程式> -Apply`。同樣直接刪除。資料夾裡的 junction 與符號連結只會刪除連結本身，不會碰到它指向的資料。
- 這兩支腳本會拒絕系統與程式資料夾、磁碟根目錄、使用者資料夾本身、整個 `AppData`／`Local`／`Roaming`／`LocalLow`、`PCCleanup` 工作階段資料夾，以及（沒加 `-Recycle` 時）文件、桌面、下載、圖片、OneDrive 等個人資料夾。判斷用的是最終實際位置。被拒絕時不要想辦法繞過，告訴使用者，改用資源回收筒或請使用者手動處理。
- 套件管理器：`conda clean --all -y`、`npm cache clean --force`、`pip cache purge`、`uv cache clean`、`pnpm store prune`、`docker builder prune -f`。執行前後各跑一次 `measure-free.ps1`，再用 `log-action.ps1` 記錄實測差值。
- 找可以移除的軟體：`scan-installed-apps.ps1` 依大小列出程式、安裝日期與最後使用的線索。要說明線索的可靠程度：UserAssist 只記錄從開始功能表、桌面或檔案總管啟動的程式；Prefetch 需要系統管理員；資料夾修改時間只能參考。「無紀錄」不等於「沒用過」。和其他程式共用或位在其他程式資料夾裡的（Office 各元件、Steam 資料夾裡的遊戲）會標出來，避免大小重複相加。
- 軟體：一律用官方解除安裝程式（登錄檔的 `UninstallString`），不要直接刪程式資料夾。GUI 解除安裝程式要請使用者自己點完；完成後再檢查殘留（程式資料夾、`AppData`、開始功能表捷徑、開機啟動項），殘留的清除也要記錄。
- 這一版不用腳本刪除 git 專案、worktree 或專案產物。`scan-git-projects.ps1` 只列出它們；由使用者自己用 git 確認（`git status`、`git stash list`、`git log --branches --not --remotes`，產物用 `git status --ignored`），再自己刪除決定要刪的（worktree 用 `git worktree remove`，整個專案送資源回收筒）。不要替使用者在他的專案裡執行 git 來做這個判斷。
- `scan-app-data.ps1` 找到的舊版本與一般快取：優先用 `Hint` 裡程式自己的方法（例如 `npx playwright uninstall`、`ollama rm <模型>`、JetBrains 的「說明 > Delete Leftover IDE Directories」、用磁碟清理清 DirectX 著色器快取）。沒有的話先關閉程式（看 `RunningApps`）再用 `clear-folder.ps1`。模型庫等大型資料夾不要手動刪。
- 虛擬機：先用 `VBoxManage showvminfo` 確認是關機狀態，再 `VBoxManage unregistervm <名稱> --delete`。這是永久刪除。
- 資源回收筒：只有使用者明確同意「永久刪除」才清空。

### 開發產物與 AI 工作區（`scan-dev-artifacts.ps1`）

- **`InUse = true` 的項目不能動**：正在執行的 Claude Code／Codex session、有代理或編輯器正在裡面工作的資料夾、正在建置的專案。只回報，即使看起來已經沒用也不要碰（最高原則第 6 條）。「使用中」是從程序的工作目錄、命令列與最近寫入時間推測的，動手前要再確認一次。
- 每一項都要問使用者，不要整類一次同意。和使用者逐條確認 `CheckBefore`（例如分支合併了沒、scratchpad 或 `outputs` 裡還有沒有要留的東西）。
- 這些項目都不能用 `clear-folder.ps1`／`clean-old-files.ps1` 處理，桌面版也不會自動清理。有工具自己的指令就用指令：`cargo clean`、`gradlew --stop`。git 專案與 worktree 是否已推送、合併，這支腳本和 `scan-git-projects.ps1` 都不判斷（兩者都不執行 git），由使用者自己在專案裡確認（見上方 git 專案的規則）。`Extra.containsGitRepos` 不是空的 Claude session 或 Codex 任務，在使用者確認裡面每個專案都已推送、沒有要保留的東西之前，不能整個刪除；裡面的 worktree 由使用者先用 `git worktree remove` 移除（未提交的變更會遺失）。`Extra.unreadableDirs` 大於 0 時，要告訴使用者不能確定裡面沒有 git 專案。標 `Extra.toolManagedLocation` 的項目在程式自己的資料夾裡（例如 Codex worktree），刪除前要和使用者確認該程式沒有在用。`node_modules` 只有在有 lockfile 時才刪（之後用 `npm ci`／`pnpm install`／`yarn install` 重建）；刪 venv 前建議先 `pip freeze > requirements.txt`。
- Claude Code 暫存：只刪已結束的單一 session 資料夾（`Temp\claude\<專案>\<session id>`），不要刪整個 `Temp\claude`。Codex 任務：先確認 `outputs` 裡要用的成果已經搬走。
- 大型映像：除非送資源回收筒（數 GB 的映像通常放不進去），否則就是永久刪除使用者資料，要另外確認並說明無法還原。列出的大小是實際佔用（`Extra.allocatedBytes`）；稀疏映像實際能釋放的比名目大小少。
- 清完 Rust `target` 後，建議設定共用的 `CARGO_TARGET_DIR`（例如使用者環境變數指向同一個資料夾），worktree 與實驗專案就不會各自產生數 GB 的 `target`。也要說明代價：所有專案共用同一個建置鎖，在任一專案執行 `cargo clean` 會清掉全部。
- 每個動作都用 `measure-free.ps1` 前後實測，再用 `log-action.ps1` 記錄。

## 檔案整理（第 4 步）

1. `organize-plan.ps1 -Root <資料夾>` 產生計畫 CSV（不搬任何東西）。沒有指定 `-RulesFile` 時依語言自動選擇規則檔：`zh-TW` 用 `assets/organize-rules.default.json`（中文資料夾名稱），`en` 用 `assets/organize-rules.en.json`（英文資料夾名稱）。可複製一份修改後用 `-RulesFile` 指定。
   - 還在下載的檔案（`.crdownload`、`.part`、`.partial`、`.opdownload`、`.download`、`.tmp`、`.!ut`、`.bc!`、`.aria2`）和 10 分鐘內修改過的檔案、資料夾不會列入計畫（會印出數量）。時間用 `-MinAgeMinutes` 調整，副檔名用規則檔的 `inProgress.extensions` 調整。
   - 腳本會拒絕整理磁碟根目錄、使用者資料夾本身或上層、系統與程式資料夾、預設使用者設定檔、`.ssh`／`.gnupg`、`AppData`（只允許 Temp 底下的子資料夾），因為子資料夾會被整批搬走。判斷用的是最終實際位置（經過 junction、symlink、短檔名、本機系統管理共用之後），解析不出實際位置也會拒絕。只有使用者明確要求、而且了解風險時才加 `-AllowUnsafeRoot`。
2. 先跟使用者確認整理方式（依類型、類型＋主題、類型＋年份），以及安裝檔、重複檔、已解壓縮的壓縮檔、子資料夾各要怎麼處理。
3. 把預覽給使用者看：各資料夾數量、每個主題分到哪些檔案、要移除哪些檔案和原因。分錯的就調整規則重產計畫。**敏感檔要特別點出來。**
4. 使用者同意後才執行 `organize-apply.ps1 -Plan <計畫> -Apply`。紀錄和 `organize-undo.ps1` 會複製到整理目標底下的紀錄資料夾（規則檔的 `logFolder`，中文規則為 `_整理紀錄`，英文規則為 `_organize-logs`），就算工作階段資料夾被刪也能還原。
   - 移除項目預設送資源回收筒；放不進資源回收筒的會保留原檔並記為 `FAILED`。想要每一項都能用 `organize-undo.ps1` 還原，加 `-QuarantineDir <隔離資料夾>`。
   - 送進資源回收筒的項目，在整理紀錄 CSV 的 `Final` 欄標記為語言無關的 `(RecycleBin)`。`organize-undo.ps1` 仍可讀取舊版紀錄中的 `(資源回收筒)` 標記。
   - 重複檔在移除前會重新確認保留的那份還在、內容仍相同，否則略過。產生計畫時，只有和其他檔案同大小的檔案才會讀取內容來比對；其中讀不到的（例如被其他程式鎖住）不參與比對，也不列入計畫，輸出會說明有幾個。大小獨一無二的檔案不會讀取內容，所以就算被鎖住也不會算進這個數量，仍會照常列入計畫；執行時如果還鎖著，可能會記為 `FAILED`。
5. 驗證：最上層沒有散落的檔案、各資料夾數量和計畫相符、資源回收筒的數量相符。紀錄中有 `FAILED` 或 `SKIPPED` 的項目要逐一回報。
6. 還原：`organize-undo.ps1 -Log <紀錄> -Apply`。有任何項目沒有回到原位（失敗、找不到、原位置已有同名項目）時結束代碼為 1，要把這些項目告訴使用者。

`organize-plan.ps1` 只會印出敏感檔的數量和去處，不印檔名；需要確認時請使用者自己打開計畫 CSV 查看。

## 把大資料夾搬到其他磁碟

腳本：`relocate-scan.ps1`、`relocate-apply.ps1`、`relocate-undo.ps1`。資料夾會放在 `<DestinationParent>\<資料夾名稱>`，原位置變成指向它的 junction。

**有官方設定時優先用官方方式**，不必依賴連結：

| 工具 | 官方方式 |
|---|---|
| Cargo、rustup | `CARGO_HOME`、`CARGO_TARGET_DIR`（[Cargo](https://doc.rust-lang.org/cargo/reference/environment-variables.html)）、`RUSTUP_HOME`（[rustup](https://rust-lang.github.io/rustup/environment-variables.html)） |
| elan（Lean） | `ELAN_HOME`（[Lean](https://lean-lang.org/doc/reference/latest/Build-Tools-and-Distribution/Managing-Toolchains-with-Elan)） |
| Maven、Gradle、NuGet | `settings.xml` 的 `<localRepository>`（[Maven](https://maven.apache.org/guides/mini/guide-configuring-maven.html)）、`GRADLE_USER_HOME`（[Gradle](https://docs.gradle.org/current/userguide/directory_layout.html)）、`NUGET_PACKAGES`（[NuGet](https://learn.microsoft.com/en-us/nuget/consume-packages/managing-the-global-packages-and-cache-folders)） |
| Hugging Face、Ollama | `HF_HOME`（[Hugging Face](https://huggingface.co/docs/huggingface_hub/package_reference/environment_variables)）、`OLLAMA_MODELS`（[Ollama](https://docs.ollama.com/windows)） |
| npm、uv、pip | `npm config set cache <路徑>`（[npm](https://docs.npmjs.com/cli/v11/using-npm/config)）、`UV_CACHE_DIR`（[uv](https://docs.astral.sh/uv/reference/environment/)）、`PIP_CACHE_DIR`（[pip](https://pip.pypa.io/en/stable/cli/pip/)） |
| conda | `.condarc` 的 `pkgs_dirs`、`envs_dirs`（[conda](https://docs.conda.io/projects/conda/en/stable/user-guide/configuration/settings.html)） |
| Android 模擬器 | `ANDROID_AVD_HOME`（[Android](https://developer.android.com/tools/variables)） |
| VirtualBox | VirtualBox 管理員的「移動」，或 `VBoxManage movevm`（[VirtualBox](https://docs.oracle.com/en/virtualization/virtualbox/6.0/user/vboxmanage-movevm.html)） |
| OneDrive | 取消連結這台電腦，重新設定時選新的位置（[Microsoft](https://support.microsoft.com/office/change-the-location-of-your-onedrive-folder-f386fb81-1461-40a7-be2c-712676b2c4ae)） |
| Steam 遊戲 | 在 Steam「設定 > 儲存空間」新增磁碟，再移動遊戲 |
| 文件、下載、圖片等 | 資料夾的「內容 > 位置」 |

**搬移的順序。** 檢查 → 複製並逐檔核對（相對路徑、數量、大小、時間、屬性、SHA256）→ 原位置改名（裡面有任何東西開著就會失敗，搬移停止）→ 再確認複製期間原本那份沒有變動 → 建立 junction 並經由它讀一遍 → 永久移除已核對過的原本那份 → 寫紀錄。連結建立之前失敗時，不論原本那份期間有沒有變動，都會改回原名。同時只能有一個搬移或還原在執行；程序結束時（包括當掉）Windows 會自動放開鎖，不必手動處理。

**移除其中一份。** 不採信紀錄檔或逐檔清單。移除每個檔案的當下，都會開啟兩邊，確認另一邊有獨立（不是同一個檔案，也不是經由連結看到的）而且內容相同的一份。原本那份只要有任何一項對不起來，就整份都不移除：腳本會列出缺少或不同的檔案、兩份各在哪裡，結束代碼是 1。把列出的內容告訴使用者，由使用者決定；不要替使用者刪掉留下來的資料夾。

**會拒絕的情況**（都會印出原因）：

- 位置：使用者自己的資料夾以外的地方（Windows、Program Files、ProgramData、其他帳號、C 槽根目錄的其他資料夾）；整個使用者資料夾；整個 `AppData`（程式更新與沙箱可能因連結而失敗）；雲端同步資料夾；桌面、文件、下載等資料夾本身（它們的子資料夾可以）；`.ssh`、`.gnupg`、`.aws`、`.azure`、`.kube`、`.docker`；工作階段資料夾。
- 內容：裡面有任何連結（含 WSL 建立的）、內容只在雲端的檔案、稀疏檔、NTFS 壓縮、EFS 加密、讀不到的檔案、正以寫入模式開著的檔案、另一個名稱在資料夾外面的硬連結、資料夾上的替代資料流、區分大小寫的資料夾。資料夾內部的硬連結、檔案的替代資料流、唯讀與隱藏屬性、存取權限都會保留。「存取權限」只包含存取控制清單（DACL），不含擁有者與稽核設定（SACL），所以複製出來的檔案擁有者是執行腳本的帳號。
- 目的地：同一顆磁碟、網路磁碟或 UNC、NTFS／ReFS 以外的檔案系統、已經存在的資料夾、經過連結的路徑、和其他搬移重疊的位置（還沒完成，或已完成而且連結還在用）、空間不足（搬完要留 5%，最少 2 GB、最多 20 GB）。外接磁碟預設拒絕，因為拔掉後連結會失效；使用者明確接受時才加 `-AllowExternal`，桌面版不提供。
- Windows 容器資料（`...\Microsoft\Windows\Containers`）：來源在裡面、來源裡面含有它、目的地在裡面都拒絕。腳本不會進入（列舉它會洩漏核心記憶體），掃描把它列在 `skippedRoots`。
- 看起來有程式正在使用。腳本會列出名稱與 PID，由使用者自己關閉。

**中斷之後**（斷電、當機）：執行 `relocate-scan.ps1`，會列出沒有完成的搬移與狀態。先試跑 `relocate-undo.ps1 -Record <檔案>`：它會看磁碟上實際的狀況，說明會做什麼（複製回來、把原本那份改回原名，或只清理殘留）。狀態是 `removing` 代表連結已經能用，`relocate-apply.ps1 -Record <檔案> -Apply` 會重新核對新位置，再完成搬移。留下的資料夾名稱是 `<資料夾>.pcc-old-<id>` 或 `<資料夾>.pcc-restoring-<id>`，執行還原腳本之前不要自己刪除。

**還原**會把目前的內容（包括搬走之後新增的檔案）複製回來並核對，再移除連結與另一顆磁碟上那份。C 槽要有足夠空間。

紀錄是工作階段資料夾裡的 `relocate-*.json` 與 `relocate-*-files.csv`；JSON 另外在新位置旁邊留一份 `<資料夾>.pcc-relocate.json`。工作階段資料夾不見時，`-Record` 可以改給這一份（`-SessionDir` 用任何一個工作階段資料夾），還原不需要原本的逐檔清單。桌面版只接受自己工作階段資料夾內的紀錄，這種情況請用腳本。磁碟不見時，腳本會說明並且不改動任何東西。

## 健康檢查（第 5 步）

- 使用者要求「看工作管理員」時，可以用 computer use 打開工作管理員並截圖。**注意：** 系統管理員帳號下的工作管理員是以提高的權限執行，Windows 的 UIPI 會擋掉 computer use 的點擊與按鍵，所以只能看到預設畫面。這時改用效能計數器（`health-check.ps1` 已內建）補足，並告訴使用者原因。不要嘗試繞過。
- CPU 很高但工作管理員前幾名都很低時，代表負載被大量小程序分攤。看 `health.json` 的 `cpu.topProcesses`（依程式名稱合併）和 `duplicateProcesses`（同一個指令重複啟動 4 次以上）。
- 記憶體問題（已認可快滿、可用記憶體很少、電腦卡）跑 `scan-memory.ps1`。`health-check.ps1` 會沿用 30 分鐘內的 `memory.json`，沒有時會用不取樣的快速模式補跑一次（不含洩漏偵測）。依 `findings` 的順序向使用者說明「是誰、佔多少、為什麼是問題、建議做法、需要使用者做什麼」，預估可釋放量要標明是估計值。
