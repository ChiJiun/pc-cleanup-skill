[English](../unix-guide.md) | 繁體中文

# macOS 與 Linux 指南

**只適用 macOS 與 Linux**（`scripts/unix/pc_cleanup.py`）。Windows 請看 [windows-guide.md](windows-guide.md)。流程、最高原則與確認規則在 [SKILL.zh-TW.md](../../SKILL.zh-TW.md)。

macOS 的部分只在 GitHub 的虛擬機測過，沒有在實際的 Mac 上測過。在 Mac 上請更仔細檢查每一次試跑的結果。

## Python

腳本只需要 Python 3.9 以上，不必安裝任何套件。先檢查：

```bash
command -v python3    # 會執行到哪一個 python3；沒有就什麼都不印
xcode-select -p       # 只有 macOS：有安裝 Apple 的開發工具時會印出路徑
python3 --version     # macOS 要先做完下面的判斷才執行
```

- **macOS**：`/usr/bin/python3` 是 Apple 開發工具的一部分（[Python 官方說明](https://docs.python.org/3/using/mac.html)）。如果 `command -v python3` 印出 `/usr/bin/python3`，而且 `xcode-select -p` 失敗，執行 `python3` 只會跳出安裝視窗，所以不要執行。印出其他路徑（Homebrew、python.org）時，代表是另外安裝的 Python，可以執行。
- 沒有 Python 3.9 以上時，停下來請使用者自己安裝：macOS 用 `xcode-select --install`（Xcode 命令列工具）或到 [python.org](https://www.python.org/downloads/) 下載；Linux 用發行版的套件管理器。**絕對不要替使用者安裝。** 較新的版本可能已經在，只是名稱不同，例如 `python3.12`。
- 在那之前可以用 `df -h` 之類的唯讀指令看狀況，但不要改用手動清理來代替腳本。

Python 太舊時，腳本會印出訊息並以代碼 1 結束。

## 執行方式

```bash
S="$(python3 scripts/unix/pc_cleanup.py new-session --lang zh-TW)"
python3 scripts/unix/pc_cleanup.py scan-overview --session-dir "$S"
python3 scripts/unix/pc_cleanup.py clear-folder --help
```

- 工作階段放在 `~/PCCleanup/<時間>`（只有使用者自己能讀）。`new-session --root <資料夾>` 可以改放別處。
- 不要用 root 執行，也不要用 `sudo`。以 root 執行時，`clear-folder`、`clean-old-files`、`trash` 一律拒絕。
- 每個子命令都可以加 `--lang zh-TW` 或 `--lang en`。

## 子命令

除了 `new-session`（由它建立）與 `measure-free`（可省略），其他都要 `--session-dir`。

| 子命令 | 常用選項 | 結果檔 |
|---|---|---|
| `scan-overview` | `--top 15` | `overview.json` |
| `scan-cleanup-targets` | `--older-than-days 7`、`--min-size-mb 50`（不認得的快取小於這個大小時只算合計）、`--tool-queries` | `cleanup-targets.json` |
| `scan-large-items` | `--roots <資料夾> ...`、`--min-size-mb 200`、`--max-depth 4`、`--max-seconds 600` | `large-items.json` |
| `scan-dev-artifacts` | `--roots <資料夾> ...`（預設是家目錄）、`--recent-hours 24`、`--max-seconds 600` | `dev-artifacts.json` |
| `scan-system-items` | | `system-items.json` |
| `scan-startup` | | `startup.json` |
| `scan-memory` | `--sample-seconds 30`（找出持續成長的程式；預設 0，不取樣） | `memory.json` |
| `health-check` | `--sample-seconds 3` | `health.json` |
| `clear-folder` | `--path`、`--label`、`--process-names`、`--allow-git-repos`、`--apply` | `actions.jsonl`；有略過的項目時另有 `clear-folder-*.log` |
| `clean-old-files` | `--path`、`--older-than-days 7`、`--exclude-top-level <名稱>`、`--process-names`、`--allow-git-repos`、`--apply` | `actions.jsonl`、`clean-old-files-*.log` |
| `trash` | `--path`（可重複）、`--process-names`、`--allow-git-repos`、`--apply` | `actions.jsonl` |
| `measure-free` | | |
| `log-action` | `--category`、`--action`（這兩個必填）、`--target`、`--command`、`--bytes-freed`、`--result`、`--reversible`、`--undo-hint`、`--evidence`、`--note` | `actions.jsonl` |
| `build-report` | `--title` | `report.html` |

- 掃描不跟進符號連結，也不進入網路磁碟、掃描位置底下的其他掛載點，以及 WSL 裡的 Windows 磁碟。讀不到的會計數，這時大小是下限。
- `--tool-queries` 會問 pip、npm、go 等工具實際的快取位置。預設不執行，因為這些工具可能寫自己的紀錄檔。
- **macOS、Linux 目前沒有**：檔案整理、已安裝程式清單、通則掃描、git 專案清單、桌面版。

## 怎麼看 `scan-cleanup-targets`

終端機只顯示簡短的清單。JSON 裡每一項另有 `Risk`、`Action`、`ActionReason`、`Method`、`GitRepos`、`RunningApps`。提出建議之前先看 `Method`：有些快取的注意事項寫在那裡。

| `Action` | 意思 |
|---|---|
| `clear-folder` | 在查證過可以重建的快取名單裡：可以永久清空 |
| `clean-old-files` | 暫存資料夾：只能刪除舊檔 |
| `trash` | **不認得的快取。** 只列出；使用者確認是哪個程式的之後，才能移到垃圾桶 |
| `manual` | 腳本不處理。把 `Method` 裡的官方指令給使用者 |

查證過的名單與每一條的依據在 `scripts/unix/pcclib/allowlist.py`。不要繞過它：有些程式會把無法重建的東西放在 `~/.cache` 或 `~/Library/Caches`，例如自動化工具的瀏覽器登入狀態、IDE 的本機歷程。

## 清理

一定先試跑，把數字給使用者看，使用者同意後才加上 `--apply`。

```bash
# 認得的快取：永久刪除，資料夾本身會留著（macOS 上 pip 的快取在 ~/Library/Caches/pip）
python3 scripts/unix/pc_cleanup.py clear-folder --session-dir "$S" --path "$HOME/.cache/pip" --process-names pip
# 暫存資料夾裡的舊檔：永久刪除
python3 scripts/unix/pc_cleanup.py clean-old-files --session-dir "$S" --path "/tmp/my-tool" --older-than-days 7
# 使用者希望之後能還原的項目
python3 scripts/unix/pc_cleanup.py trash --session-dir "$S" --path "$HOME/Downloads/old.iso" --path "$HOME/.cache/some-app"
```

- **`clear-folder` 和 `clean-old-files` 是永久刪除。** 詢問時要講明。B 類項目要單獨確認。
- **`trash`** 只處理三種項目：快取與暫存、認得出的開發產物（`node_modules`、`target`、venv 等），以及下載、桌面、文件、圖片、音樂、影片資料夾裡面的項目。macOS 的「桌面」與「文件」看起來有開啟 iCloud 同步時，裡面的項目會被拒絕；腳本無法確定時會印出提醒，請使用者先確認。和垃圾桶不在同一個磁碟的項目會拒絕，不會改成複製或刪除。清空垃圾桶之前不會釋放空間；清空由使用者自己做，而且無法復原。
- **暫存檔**：不接受整個 `/tmp`，只接受裡面屬於使用者的個別資料夾。macOS 上也可以清使用者的暫存資料夾：`clean-old-files --path "$TMPDIR" --exclude-top-level 'claude*'`。檔案的修改時間或變更時間（ctime）只要有一個是最近的，`clean-old-files` 就會保留，所以剛解壓縮或剛搬進來的檔案不會被刪。
- **Claude Code 暫存**（`/tmp/claude-<uid>`）：只能處理已結束的單一 session 資料夾 `/tmp/claude-<uid>/<專案>/<session id>`。
- `--process-names` 指定的程式正在執行時會中止。認得的快取即使沒有指定，也會檢查擁有它的程式；工作目錄在目標裡面的程式也會檢查。
- 資料夾裡有 git 專案時要加 `--allow-git-repos`，而且只有在使用者確認都不需要之後才能加。git 專案的根目錄一律拒絕。
- 指令拒絕時，把它印出的原因告訴使用者。不要搬動資料夾、建立連結或手動刪除來繞過。

官方指令（npm、uv、go、brew、docker 等）：前後各量一次，再記錄。

```bash
python3 scripts/unix/pc_cleanup.py measure-free --session-dir "$S"
python3 scripts/unix/pc_cleanup.py log-action --session-dir "$S" --category "清理" --action "npm 快取" --command "npm cache clean --force" --bytes-freed 1200000 --reversible no
```

## 清理位置

風險等級：**A** = 快取／暫存，會自動重建；**B** = 需要使用者判斷；**C** = 只能使用者自己做。掃描會印出每一項的做法，和下表不同時以掃描結果為準。

| 位置 | 等級 | 做法 |
|---|---|---|
| pip、Yarn、Go 建置、Homebrew、Composer、golangci-lint、Coursier、sccache、Corepack、node-gyp、Electron 下載檔、pnpm 套件索引；CocoaPods（macOS）；縮圖、Fontconfig、Mesa 著色器（Linux） | A | `clear-folder`，或工具自己的指令 |
| Chrome、Chromium、Brave、Firefox、VS Code、VSCodium、Slack、Discord、Claude Desktop 的快取 | A | 關閉程式後用 `clear-folder`。只列快取資料夾，不列設定檔 |
| npm、uv、pnpm store、Cargo registry、Go 模組、Gradle | A | `Method` 裡的官方指令 |
| 使用者暫存資料夾（`$TMPDIR`，macOS） | A | `clean-old-files` |
| Hugging Face 的 `hub` 與 `xet`、Cypress、Puppeteer；Xcode DerivedData（macOS） | B | 單獨確認後用 `clear-folder`。模型要重新下載。不要單獨清 `hub/blobs`。DerivedData 裡舊的建置紀錄與測試結果不會重新產生 |
| Maven 套件庫、JetBrains 快取、Playwright 瀏覽器；Xcode Archives、裝置支援檔、模擬器、`~/Library/Logs`（macOS） | B | `Method` 裡的官方做法。JetBrains 快取裡可能有本機歷程 |
| `~/.cache` 或 `~/Library/Caches` 裡的其他資料夾，包括 Flatpak 與 snap 程式的 | B | 只列出，或用 `trash` |
| `node_modules`、`.next`、`build`、venv 等開發產物 | A／B | `trash`；Rust 的 `target` 用 `cargo clean`。venv 先執行 `pip freeze > requirements.txt` |
| 大型映像與封存（`.iso`、`.dmg`、`.qcow2`、`.zip` 等） | B | `trash`。可能是虛擬機的磁碟，先在虛擬機軟體裡確認 |
| Linux：APT／DNF／pacman／zypper 快取、systemd 日誌、舊的 snap 版本、沒用到的 Flatpak runtime、core dump、舊核心、Docker 資料 | C | `scan-system-items` 會印出官方指令，由使用者執行。舊核心只提示 |
| macOS：Time Machine 本機快照、`/Library/Caches`、系統紀錄檔、模擬器執行環境、iPhone／iPad 備份、core dump | C | `scan-system-items` 會印出官方做法，由使用者自己做 |
| 交換檔、macOS 睡眠映像 | C | 只供參考，絕對不要建議刪除 |

## 健康檢查與記憶體

- `health-check` 檢查 CPU、磁碟空間（剩不到 50 GB 時才判斷：可用低於 10% 是注意，低於 5% 是嚴重）、電池（低於 80% 是注意，低於 60% 是嚴重）、開機時間與記憶體。Linux 另有啟動失敗的 systemd 服務、因記憶體不足被結束的程序、等待重新開機的更新。SMART 狀態只有 macOS 會讀；Linux 需要 root，把指令給使用者。
- 同一個工作階段已經跑過 `scan-memory` 時，會沿用 `memory.json`。
- macOS 的記憶體數字是常駐記憶體，共用的部分會重複計算，和「活動監視器」不同。可用記憶體少、但交換空間用得不多，是正常的。
- 短時間取樣看到的成長不一定是洩漏。列為「可能殘留」的程序可能是刻意在背景執行的，由使用者決定並自己結束。
- macOS 的登入項目要有額外權限才能列出，請使用者自己到「系統設定 > 一般 > 登入項目與延伸功能」查看。

## 結束代碼

| 代碼 | 意思 | 怎麼處理 |
|---|---|---|
| 0 | 成功，或試跑完成 | |
| 1 | 部分完成或失敗，包括永久刪除到一半被中斷（記為 `partial`） | 看訊息與 `actions.jsonl`，告訴使用者還剩哪些 |
| 2 | 選項錯誤，或被安全規則拒絕；那一項沒有任何改動。唯一的例外：檔案已經刪除，但之後紀錄寫不進去；這時訊息開頭是「已刪除」 | 修正選項，或告訴使用者為什麼被拒絕。遇到例外時，把訊息寫的刪除內容告訴使用者 |
| 3 | 相關程式正在執行或正在使用這個資料夾；這一項沒有任何改動 | 請使用者關閉程式，再從試跑重新開始 |
| 130 | 被中斷（Ctrl+C、`kill`、關閉終端機）。通常什麼都沒刪；`trash` 已經移走的會留在垃圾桶。以 `actions.jsonl` 為準 | 再執行之前先看 `actions.jsonl` |

`trash` 一次給多個路徑時只有一個結束代碼，所以要看每一項的訊息。

## 中斷之後

- `clear-folder`／`clean-old-files` 被 Ctrl+C 或一般的 `kill` 停下：已經刪除的無法還原。紀錄裡有一筆 `partial` 和已刪除的量，畫面也會說明被中斷。
- `trash` 每次搬移前會先寫一筆 `pending`，`note` 裡是垃圾桶裡的位置，`undoHint` 裡是還原指令。正常情況下，後面會有同一個 `target` 的 `done`、`partial` 或 `failed`。**如果後面什麼都沒有，代表搬到一半時程式被強制結束或斷電**：檢查項目還在 `target`，還是已經在 `note` 寫的位置，告訴使用者，再用 `log-action` 記錄結果。
- `clear-folder` 被 `kill -9` 結束或斷電時，完全不會有紀錄。重新掃描一次，看還剩什麼。
- 用 `log-action` 記的 `pending` 只是使用者想之後再處理的項目。

## 還原

執行下面的 `mv -n` 指令之前，先確認原位置沒有東西（`ls -ld <原路徑>` 必須失敗）。如果原位置又有了資料夾，`mv` 會把項目搬**進那個資料夾裡**；先問使用者要怎麼處理。

- Linux 的 `trash`：在檔案管理員的垃圾桶按「還原」，或執行 `undoHint` 裡的 `mv -n` 指令。
- macOS 的 `trash`：執行 `undoHint` 裡的 `mv -n` 指令。Finder 的「放回原處」不能用在這些項目。
- `clear-folder` 與 `clean-old-files` 無法還原；快取會由程式自動重建。

## 常見問題

- **macOS 顯示「Operation not permitted」，或讀不到垃圾桶**：終端機需要「完整磁碟取用權限」（系統設定 > 隱私權與安全性）。要不要允許由使用者決定；不允許時掃描仍然能用，讀不到的會標示出來。
- **可用空間沒有變多**：項目還在垃圾桶、別處還有硬連結，或 macOS 暫時把資料留在本機快照裡（見 `scan-system-items`）。
- **WSL**：清出來的空間留在虛擬硬碟檔裡。壓縮虛擬硬碟由使用者在 Windows 那一側做。
- **Docker**：只有在本機已經啟動時才查詢，掃描不會去啟動它。
