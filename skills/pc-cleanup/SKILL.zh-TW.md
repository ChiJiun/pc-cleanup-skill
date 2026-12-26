---
name: pc-cleanup
description: 在 Windows 電腦、Mac 或 Linux 電腦上做完整掃描、分級清理與軟硬體健康檢查，Windows 另有檔案整理與把大資料夾搬到其他磁碟，最後產生可溯源的 HTML 總整報告。每一個會改動電腦的步驟都要先取得使用者確認，並留下紀錄，能還原的附還原方式。當使用者說「清理電腦」「清理 Mac」「清理 Linux」「釋放磁碟空間」「電腦變慢」「記憶體不夠」「整理下載資料夾／桌面」「檢查電腦健康」「看工作管理員／活動監視器有沒有異常」，或要求 disk cleanup / PC cleaner / Mac cleaner 時使用。不適用於伺服器。
---

[English](SKILL.md) | 繁體中文

> 這是 `SKILL.md`（英文版）的繁體中文對照版，兩者內容一一對應。Claude Code 實際載入的是 `SKILL.md`。

# 電腦清理與健康檢查（Windows、macOS、Linux）

目標：讓電腦回到乾淨、順暢的狀態，同時**不弄壞任何東西、不刪掉使用者還要的資料**，而且事後能說清楚做了什麼、怎麼還原。

## 第一步：先看是哪個系統

開始之前先確認作業系統（看環境資訊，或執行 `uname -s`：`Darwin` 是 macOS，`Linux` 是 Linux）。只用該系統的腳本，執行第一個指令之前先讀它的指南：

| 系統 | 腳本 | 先讀 |
|---|---|---|
| Windows 10／11 | `scripts/windows/*.ps1`（PowerShell） | [references/zh-TW/windows-guide.md](references/zh-TW/windows-guide.md) |
| macOS、Linux | `scripts/unix/pc_cleanup.py <子命令>`（Python 3.9 以上） | [references/zh-TW/unix-guide.md](references/zh-TW/unix-guide.md) |

- 下面指令裡的路徑都是相對於本 skill 資料夾；目前目錄不同時請改用完整路徑。
- 在 WSL 裡，Linux 腳本只清理 Linux 那一側，清出來的空間不會馬上出現在 Windows。使用者要清的是 Windows 電腦時，改在 Windows 執行 Windows 的腳本。不清楚就先問。
- **macOS、Linux 沒有 Python 3.9 以上時：停下來告訴使用者。** 絕對不要替使用者安裝。在 Mac 上，執行 `python3` 之前先跑 `xcode-select -p`：沒有開發工具時，執行 `python3` 會跳出安裝視窗。見 Unix 指南的「Python」。
- 不適用於伺服器。

## 最高原則（每個系統、每一步都適用）

1. **先看、後問、再動。** 掃描一律唯讀，不執行 git，也不讀 `.git` 裡的任何檔案。任何刪除、搬移、解除安裝、結束程序、改設定之前，都要先列出「要做什麼、影響多大、能不能還原」，等使用者明確同意。前一輪的同意不能延伸到下一批。
2. **預設試跑。** 會改動檔案的腳本，不加 `-Apply`（Windows）或 `--apply`（macOS、Linux）只會列出結果。先跑一次試跑，把數字給使用者看，同意後才實際執行。
3. **能進資源回收筒或垃圾桶就不要永久刪除。** 永久刪除使用者資料（清空資源回收筒或垃圾桶、刪虛擬機、不經資源回收筒或垃圾桶刪除檔案）要另外單獨確認，並明講「無法復原」。
   - **唯一的例外是 A 類的暫存與快取**（暫存舊檔、應用程式快取、套件管理器快取）：它們會自動重建、沒有還原價值，所以在每個系統上 `clean-old-files` 和 `clear-folder` 都會直接刪除。詢問 A 類時必須明講「這些會直接刪除、不進資源回收筒／垃圾桶」，使用者同意 A 類即視為同意這一點；沒講就不算同意。
   - 永久刪除 **B 類**項目（例如用 `clear-folder` 清掉下載的模型或 Xcode DerivedData）不在例外之內，要單獨確認。
   - 不能進資源回收筒或垃圾桶的項目（太大，或在別的磁碟）會保留原處並記為失敗。要回報使用者並重新詢問，不可以自己改成永久刪除。
4. **每個動作都要記錄。** 用本 skill 腳本做的動作會自動寫進 `actions.jsonl`；用其他指令做的（`conda clean`、`docker builder prune`、官方解除安裝程式、手動刪虛擬機），包括使用者自己執行的指令，要立刻用 `log-action` 補記，釋放量用前後 `measure-free` 的實測差值。使用者決定「不做」或「之後再說」的項目，也記成 `skipped`／`pending`。
5. **數字要誠實。** 估計值和實測值分開說。實測比預期少時要找原因並更正之前的說法（常見原因：硬連結重複計算、junction 或符號連結讓空間其實在別的磁碟、項目還在垃圾桶、macOS 的本機快照、同時有其他程式在寫入）。
6. **不碰不屬於這次任務的東西。** 其他 AI session、開發伺服器、使用者正在用的程式，就算看起來是殘留，也只回報、不結束，除非使用者明確指示。
7. **敏感檔只看檔名。** 密碼、復原碼、證件、存摺這類檔案不要打開，不要把內容或檔名送到外部服務；只提醒使用者改存到密碼管理器或安全位置。
8. **不提權。** 不使用 `sudo`、「以系統管理員身分執行」或其他取得更高權限的方式。把官方指令給使用者，由使用者自己執行。

詳細規則見 [references/zh-TW/safety-rules.md](references/zh-TW/safety-rules.md)。

## 語言

- **用使用者的語言回答。** 建立工作階段時，對 `new-session` 傳入對應的語言（使用者用中文就傳 `zh-TW`，其他語言傳 `en`）。語言會記錄在 `baseline.json`，之後同一個工作階段的指令會自動沿用。
- 每個指令都接受 `-Lang`（Windows）或 `--lang`（macOS、Linux），值是 `zh-TW` 或 `en`。沒有指定時依序採用：環境變數 `PCC_LANG`、工作階段的語言、系統語言。如果設了 `PCC_LANG` 而它和使用者的語言不同，就每次都明確指定語言。

## 流程

下面的表格每一步各列一個指令，選項與細節在各系統的指南裡。

### 0. 建立工作階段

Windows：

```powershell
$S = powershell -ExecutionPolicy Bypass -File scripts/windows/new-session.ps1 -Lang zh-TW   # 印出工作階段資料夾路徑；英文使用者改用 -Lang en
```

macOS、Linux：

```bash
S="$(python3 scripts/unix/pc_cleanup.py new-session --lang zh-TW)"   # 印出工作階段資料夾路徑；英文使用者改用 --lang en
```

之後每個指令都要帶 `-SessionDir $S` 或 `--session-dir "$S"`；例外是 `measure-free.ps1` 與 `organize-undo.ps1`，它們沒有 `-SessionDir`。如果變數不會保留到下一次工具呼叫，就直接貼上印出的路徑。`baseline.json` 會記下開始時的磁碟空間，報告用它比較前後差異。

### 1. 唯讀掃描

依序（可平行）執行。Windows：`powershell -ExecutionPolicy Bypass -File scripts/windows/<腳本> -SessionDir $S`。macOS、Linux：`python3 scripts/unix/pc_cleanup.py <子命令> --session-dir "$S"`。

| 內容 | Windows | macOS、Linux |
|---|---|---|
| 硬體、磁碟、記憶體 | `scan-overview.ps1` | `scan-overview` |
| 快取、暫存、資源回收筒／垃圾桶、Docker | `scan-cleanup-targets.ps1` | `scan-cleanup-targets` |
| 自動啟動項目與排程 | `scan-startup.ps1` | `scan-startup` |
| 大型檔案與資料夾（要數分鐘，**放背景執行**） | `scan-large-items.ps1` | `scan-large-items` |
| 系統層項目（全部是 C 類） | `scan-system-items.ps1` | `scan-system-items` |
| 開發產物、AI 工作區、大型映像（要數分鐘，**放背景執行**） | `scan-dev-artifacts.ps1` | `scan-dev-artifacts` |
| 已安裝程式 | `scan-installed-apps.ps1` | 沒有 |
| 依通則找到的快取與程式舊版本 | `scan-app-data.ps1`（在 `scan-cleanup-targets.ps1` 之後） | 沒有；不認得的快取由 `scan-cleanup-targets` 列出 |
| git 專案（不執行 git） | `scan-git-projects.ps1` | 沒有 |
| 健康檢查 | `health-check.ps1` | `health-check` |
| 記憶體元兇 | `scan-memory.ps1` | `scan-memory` |

使用者說電腦很慢或記憶體不夠時，先跑記憶體掃描。結果裡的命令列已依樣式遮蔽常見的機密，但可能漏掉，把命令列轉給別人之前先看過。

掃描期間不要對使用者說「可以清 X GB」，等全部結果出來、去掉重複計算後再說。

### 2. 分級報告，請使用者決定

把結果分成三級，用表格呈現（項目、大小、實際位置、怎麼清、能不能還原）：

- **A 類（低風險）**：刪了會自動重建的快取與暫存。例如超過 7 天的暫存檔、瀏覽器與編輯器快取（程式要先關）、套件管理器快取（用官方指令）。
- **B 類（要使用者判斷）**：腳本不認得的快取、程式舊版本與大型資料夾、下載的模型、git 專案與它的專案產物（使用者自己用 git 確認已推送之後）、舊的環境、虛擬機、模擬器、遊戲、下載資料夾裡的安裝檔與重複檔、AI 工具的舊 session 暫存。對每一項提供判斷依據（最後使用時間、用途推測、設定檔內容），不要只丟一個大小。
- **C 類（只能使用者自己做或需要權限）**：`scan-system-items` 列出的所有項目、系統暫存與更新快取、虛擬硬碟壓縮、換電池、更新驅動。給出官方做法，讓使用者自己做。分頁檔與交換檔只列出供參考，絕對不要建議刪除。

`scan-dev-artifacts` 的結果同樣依每一項的 `Risk` 分級，但要另外整理成一組（「開發產物與 AI 工作區」），並列出 `InUse`、最後寫入時間與 `CheckBefore`，因為每個專案、session 是否已經結束，只有使用者能判斷。

用 `AskUserQuestion`（可多選）讓使用者勾選。使用者問「這是什麼」時，先唯讀調查再回答，不要猜。

各位置的清理方式：[references/zh-TW/cleanup-catalog.md](references/zh-TW/cleanup-catalog.md)（Windows），以及 [references/zh-TW/unix-guide.md](references/zh-TW/unix-guide.md) 的「清理位置」（macOS、Linux）。

### 3. 執行使用者同意的項目

先試跑，把數字給使用者看，取得同意後，再用同一個指令加上 `-Apply`／`--apply` 執行。

| 工作 | Windows | macOS、Linux |
|---|---|---|
| 清暫存舊檔（永久刪除） | `clean-old-files.ps1 -Path $env:TEMP -OlderThanDays 7 -ExcludeTopLevel claude` | `clean-old-files --path <資料夾> --older-than-days 7` |
| 清空一個快取資料夾（永久刪除） | `clear-folder.ps1 -Path <路徑> -ProcessNames <程式>` | `clear-folder --path <路徑> --process-names <程式>` |
| 移到資源回收筒／垃圾桶 | `clean-old-files.ps1 ... -Recycle`；整個資料夾由使用者在檔案總管處理 | `trash --path <路徑>` |
| 量可用空間 | `measure-free.ps1` | `measure-free` |
| 記錄用其他方式做的動作 | `log-action.ps1` | `log-action` |

- 每個項目執行前，再確認一次相關程式沒有在執行；執行中就跳過並記錄 `skipped`。
- 腳本會拒絕系統資料夾、個人資料夾與其他受保護的位置。被拒絕時不要想辦法繞過，把原因告訴使用者，由使用者自己處理。
- macOS、Linux：`clear-folder` 與 `clean-old-files` 只接受查證過的快取名單與暫存位置。腳本不認得的快取只會列出，可以用 `trash` 移到垃圾桶，絕不永久刪除。
- 套件管理器與 Docker：用官方指令（掃描結果每一項都有寫）。執行前後各跑一次 `measure-free`，再記錄實測差值。
- 軟體：一律用官方解除安裝程式或套件管理器，不要直接刪程式資料夾，並由使用者自己操作。
- 處理 `scan-dev-artifacts` 列出的項目之前，先讀 [references/zh-TW/windows-guide.md](references/zh-TW/windows-guide.md) 的「開發產物與 AI 工作區」，或 [references/zh-TW/unix-guide.md](references/zh-TW/unix-guide.md) 的「清理」與「清理位置」。下面三條只是最低要求。
- **`InUse = true` 的項目不能動。** 只回報，即使看起來已經沒用也不要碰。
- 開發產物與 AI 工作區：每一項都要問使用者，不要整類一次同意，並和使用者逐條確認 `CheckBefore`。
- 絕不用腳本刪除 git 專案或 worktree，也不要替使用者在他的專案裡執行 git 來做判斷。由使用者自己確認已推送，再自己刪除。在 macOS、Linux 上，裡面有 git 專案的快取資料夾要加 `--allow-git-repos`，只有使用者確認都不需要之後才能加。
- 資源回收筒或垃圾桶：清空就是**永久刪除**。可以建議，但要單獨確認；macOS、Linux 由使用者自己清空。

### 4. 檔案整理（例如 Downloads）

**目前只有 Windows 有。** 順序是：產生計畫、和使用者確認整理方式、給預覽（敏感檔要特別點出來）、使用者同意後執行 `organize-apply.ps1 -Plan <計畫> -Apply`、驗證，要還原就用 `organize-undo.ps1`。照 [references/zh-TW/windows-guide.md](references/zh-TW/windows-guide.md) 的「檔案整理」進行。

在 macOS、Linux 上，告訴使用者目前還沒有這個功能，不要自己大量搬移檔案來代替。可以用 `scan-large-items --roots <資料夾>` 列出那裡占空間的東西，再用 `trash` 移走使用者挑的個別項目。

#### 把大資料夾搬到其他磁碟

**目前只有 Windows 有。** C 槽空間不足、而且電腦有另一顆內接磁碟時，可以把使用者資料夾裡的大資料夾（`.cargo`、`.rustup`、conda、VirtualBox VMs 等）搬過去，原位置留下連結（junction），原本的路徑照常可用。這是搬移，不是刪除，不要算進「刪除」的合計。

1. `relocate-scan.ps1`（唯讀）列出可以搬的、已經搬走的、可用的磁碟與沒有完成的搬移。項目有官方的改位置方式時，優先建議官方方式。
2. `relocate-apply.ps1 -Path <資料夾> -DestinationParent <另一顆磁碟上的資料夾>` 先試跑。把結果給使用者看，請他關閉相關程式，並明講：**核對內容相同後才移除 C 槽那份（永久移除）**。同意後再加 `-Apply` 執行。
3. 要還原，或處理中斷的搬移：`relocate-undo.ps1 -Record <relocate-*.json>`。

細節與會拒絕的情況見 [references/zh-TW/windows-guide.md](references/zh-TW/windows-guide.md) 的「把大資料夾搬到其他磁碟」。macOS、Linux 沒有這個功能，不要自己複製檔案、建連結來代替。

### 5. 軟硬體健康檢查

1. 執行 `health-check`，它會產生 findings（嚴重／注意／資訊），每一項都附建議。記憶體問題另外跑 `scan-memory`，依 `findings` 的順序向使用者說明「是誰、佔多少、為什麼是問題、建議做法」，預估可釋放量要標明是估計值。
2. 解讀規則與常見誤判：[references/zh-TW/health-check-guide.md](references/zh-TW/health-check-guide.md)（Windows），以及 [references/zh-TW/unix-guide.md](references/zh-TW/unix-guide.md) 的「健康檢查與記憶體」（macOS、Linux）。
3. **結束任何程序之前**（包括孤兒程序、殘留的 bash／node／python）：先確認是誰的、是否有人在用。AI agent session、開發伺服器、編輯器可能是使用者或其他 agent 正在用的。只把命令列、啟動時間、可能來源列給使用者，由使用者決定並自己結束；不要替使用者結束程序，也不要執行 `wsl --shutdown` 或修改 `.wslconfig`、分頁檔、交換空間的設定。

### 6. HTML 總整報告

Windows：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/build-report.ps1 -SessionDir $S
```

macOS、Linux：

```bash
python3 scripts/unix/pc_cleanup.py build-report --session-dir "$S"
```

產生 `report.html`：單一檔案、完全離線、支援深色模式和列印。內容包括清理前後的磁碟空間、每個動作（時間、指令、實測釋放量、結果、還原方式）、略過與待決定的項目、健康檢查的發現、檔案整理的去向（Windows）、掃描摘要，以及每個紀錄檔的 SHA256。

用瀏覽器打開報告確認能正常顯示後，把路徑告訴使用者。報告含本機路徑與檔名，提醒使用者分享前先檢查。

### 7. 收尾回報

用使用者的語言說明：

- 做了哪些事（指令、檔案），各釋放多少（實測）。
- 為什麼這樣做；哪些估計和實際不同，原因是什麼。
- 還沒做的、被跳過的、需要使用者自己處理的事（附步驟）。
- 報告與紀錄檔的位置，以及怎麼還原。

## 參考資料

- [references/zh-TW/windows-guide.md](references/zh-TW/windows-guide.md)：Windows：每支腳本的細節
- [references/zh-TW/unix-guide.md](references/zh-TW/unix-guide.md)：macOS、Linux：Python、子命令、清理位置、結束代碼、中斷後怎麼看
- [references/zh-TW/safety-rules.md](references/zh-TW/safety-rules.md)：所有系統：確認關卡與禁止事項
- [references/zh-TW/cleanup-catalog.md](references/zh-TW/cleanup-catalog.md)：Windows：各清理位置的風險、方法與陷阱
- [references/zh-TW/health-check-guide.md](references/zh-TW/health-check-guide.md)：Windows：健檢項目的解讀
- [references/zh-TW/powershell-pitfalls.md](references/zh-TW/powershell-pitfalls.md)：Windows：撰寫與執行腳本時的陷阱
- [references/zh-TW/prior-art.md](references/zh-TW/prior-art.md)：參考過的開源專案與官方文件
