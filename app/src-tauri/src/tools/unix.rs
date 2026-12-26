//! Linux／macOS 的工具：呼叫 skill 的 Python 腳本（scripts/unix/pc_cleanup.py）。工具名稱與參數盡量和 Windows 相同。
//! 安全規則（由這裡強制，不依賴呼叫端；腳本自己還有一層檢查）：
//! - apply = true 的動作一律先試跑（腳本會拒絕的就不用問使用者），再跳原生確認視窗；沒有同意、視窗開不起來或逾時都不執行。
//! - clear_folder／clean_old_files 只能處理最近一次 scan_cleanup_targets 列出、且標示可自動處理的資料夾。
//! - move_to_trash 只能處理掃描結果列出的單一項目，不接受使用中的項目與系統檔。
//! - 不認得的參數一律拒絕：例如 Windows 才有的 recycle=true 如果默默忽略，會變成永久刪除。
//! - Windows 的 scan_installed_apps、scan_git_projects、scan_app_data、organize_*、relocate_* 在這裡沒有對應的腳本，所以不列出。

use super::*;
use crate::confirm::{self, Decision, one_line};

pub fn specs() -> Vec<ToolSpec> {
    let apply = json!({ "type": "boolean", "description": "false (default) = dry run only. true = actually run it; the user must approve a confirmation dialog on this computer first." });
    let git = json!({ "type": "boolean", "description": "true only after the user confirms that the git repositories inside are not needed; the confirmation dialog also warns about them." });
    let strings = json!({ "type": "array", "items": { "type": "string" } });
    vec![
        ToolSpec { name: "start_session", zh: "建立新的工作階段（記錄目前磁碟空間，之後的動作與報告都記在這裡）。", en: "Start a new session (records current free space; later actions and the report are stored in it).", schema: obj(json!({}), &[]) },
        ToolSpec { name: "scan_overview", zh: "掃描系統概況：作業系統、硬體、記憶體、各磁碟空間、記憶體用量前幾名的程式。唯讀。", en: "Scan system overview: OS, hardware, memory, disk space, top processes by memory. Read-only.", schema: obj(json!({ "top": { "type": "integer" } }), &[]) },
        ToolSpec { name: "scan_cleanup_targets", zh: "掃描可清理的快取與暫存（風險 A＝刪除後會自動重建；B＝需要使用者判斷），並列出垃圾桶與 Docker 的大小。唯讀。之後 clear_folder／clean_old_files 只能處理這裡列出、Action 相符的項目；Action 是 trash 的用 move_to_trash；manual 的只提供建議。", en: "Scan caches and temp files that can be cleaned (risk A = rebuilt automatically; B = needs the user's judgment) and the size of the Trash and Docker data. Read-only. clear_folder/clean_old_files can only act on items listed here with a matching Action; use move_to_trash for Action trash; for manual items only give advice.", schema: obj(json!({ "olderThanDays": { "type": "integer" } }), &[]) },
        ToolSpec { name: "scan_large_items", zh: "找出大型檔案與大型資料夾（預設掃家目錄與本機磁碟）。可能要數分鐘。唯讀。roots 必須是 / 開頭的完整路徑，不能含 . 或 .. 片段，否則整個呼叫失敗；不存在或不在本機磁碟的位置會略過並列出。", en: "Find large files and folders (the home folder and local disks by default). May take several minutes. Read-only. roots must be absolute paths starting with / without . or .. segments, otherwise the whole call fails; places that are missing or not on a local disk are skipped and listed.", schema: obj(json!({ "roots": strings, "minSizeMB": { "type": "integer" }, "top": { "type": "integer" } }), &[]) },
        ToolSpec { name: "scan_system_items", zh: "盤點系統層的大項目（套件管理工具的快取、系統紀錄、舊核心、快照等），附官方指令。全部只能由使用者用官方方式處理，不能用 clear_folder／clean_old_files／move_to_trash 清理。唯讀。", en: "Inventory large system items (package manager caches, system logs, old kernels, snapshots, ...) with the official commands. The user handles them the official way; they cannot be cleaned with clear_folder/clean_old_files/move_to_trash. Read-only.", schema: obj(json!({}), &[]) },
        ToolSpec { name: "scan_dev_artifacts", zh: "找出 AI 工具工作區、大型映像／封存檔與開發建置產物（Rust target、node_modules、Python venv 等），標出是否看起來正在使用、風險等級、建議清理方式與刪除前要確認的事。使用中的不能動；裡面有 git 專案（containsGitRepos）時要先請使用者確認已推送。使用者同意後可以用 move_to_trash 移到垃圾桶。可能要數分鐘。唯讀。", en: "Find AI tool workspaces, large images/archives and build artifacts (Rust target, node_modules, Python venvs, ...), with whether each looks in use, risk level, suggested method and what to check before deleting. Items in use must not be touched; if an item contains git repositories (containsGitRepos), have the user confirm they are pushed first. After the user agrees, items can be moved to the Trash with move_to_trash. May take several minutes. Read-only.", schema: obj(json!({ "roots": strings, "maxDepth": { "type": "integer" }, "recentHours": { "type": "integer" } }), &[]) },
        ToolSpec { name: "scan_startup", zh: "列出自動啟動項目與排程（Linux：systemd 使用者服務、autostart、cron；macOS：LaunchAgents 等）。唯讀。", en: "List startup items and scheduled jobs (Linux: systemd user units, autostart, cron; macOS: LaunchAgents and similar). Read-only.", schema: obj(json!({}), &[]) },
        ToolSpec { name: "health_check", zh: "軟硬體健康檢查：CPU、記憶體、磁碟健康與剩餘空間、電池、系統紀錄、異常程序等；只檢查不修改。約數秒到數分鐘。唯讀。", en: "Hardware/software health check: CPU, memory, disk health and free space, battery, system logs, abnormal processes and more; checked, never changed. From a few seconds to a few minutes. Read-only.", schema: obj(json!({}), &[]) },
        ToolSpec { name: "scan_memory", zh: "依應用程式彙總記憶體用量，並可間隔取樣找出持續成長的程式（sampleSeconds，預設 30，0 = 不取樣）。只讀取，不會結束程序；結束任何程序前必須先確認是誰的、是否有人在用。", en: "Total memory use per application, optionally sampling twice to find programs that keep growing (sampleSeconds, default 30, 0 = off). Read-only, never ends a process; before ending any process, confirm whose it is and whether it is in use.", schema: obj(json!({ "sampleSeconds": { "type": "integer" } }), &[]) },
        ToolSpec { name: "measure_free", zh: "量測各磁碟目前可用空間。唯讀。", en: "Measure current free space on each disk. Read-only.", schema: obj(json!({}), &[]) },
        ToolSpec { name: "clear_folder", zh: "清空一個快取資料夾的內容（保留資料夾本身；永久刪除，不進垃圾桶）。path 必須是 scan_cleanup_targets 結果中 Action 為 clear-folder 的 Path 或 RealPath。相關程式執行中時會中止。", en: "Empty a cache folder (keeps the folder; deletes permanently, not to the Trash). path must be the Path or RealPath of a scan_cleanup_targets item whose Action is clear-folder. Aborts if related apps are running.", schema: obj(json!({ "path": { "type": "string" }, "processNames": strings, "allowGitRepos": git, "apply": apply }), &["path"]) },
        ToolSpec { name: "clean_old_files", zh: "刪除快取或暫存資料夾中超過 N 天沒有變動的檔案（預設 7 天；永久刪除，不進垃圾桶）。path 必須是 scan_cleanup_targets 結果中 Action 為 clean-old-files 或 clear-folder 的 Path 或 RealPath。相關程式執行中時會中止。", en: "Delete files unchanged for more than N days in a cache or temp folder (7 days by default; permanent, not to the Trash). path must be the Path or RealPath of a scan_cleanup_targets item whose Action is clean-old-files or clear-folder. Aborts if related apps are running.", schema: obj(json!({ "path": { "type": "string" }, "olderThanDays": { "type": "integer" }, "excludeTopLevel": strings, "allowGitRepos": git, "apply": apply }), &["path"]) },
        ToolSpec { name: "move_to_trash", zh: "把一個檔案或資料夾移到垃圾桶（可以還原；清空垃圾桶後才會釋放空間）。path 必須是目前工作階段的掃描結果列出的項目：scan_cleanup_targets 中 Action 為 trash 的、scan_dev_artifacts 的 items，或 scan_large_items 的 largeFiles；使用中的項目與系統檔不接受。安全檢查只允許三種位置：快取與暫存、認得出的開發產物（node_modules、target、venv 等），以及下載、桌面、文件、圖片、音樂、影片資料夾裡面的個別項目；其他位置、雲端同步資料夾，以及和垃圾桶不在同一個磁碟的項目都會被拒絕，請使用者自己處理。一次一個。", en: "Move one file or folder to the Trash (can be restored; space is freed only after the Trash is emptied). path must be an item listed by a scan in the current session: scan_cleanup_targets items whose Action is trash, scan_dev_artifacts items, or scan_large_items largeFiles; items in use and system files are refused. The safety check allows only three kinds of places: caches and temp files, recognized build artifacts (node_modules, target, venv, ...), and single items inside the Downloads, Desktop, Documents, Pictures, Music and Movies/Videos folders. Anything else, cloud sync folders, and items that are not on the same disk as the Trash are refused; the user handles those. One item per call.", schema: obj(json!({ "path": { "type": "string" }, "processNames": strings, "allowGitRepos": git, "apply": apply }), &["path"]) },
        ToolSpec { name: "build_report", zh: "產生這個工作階段的 HTML 總整報告（清理成果、健檢、待決定事項、溯源與還原方式）。", en: "Build the HTML report for this session (results, health, pending items, traceability and undo).", schema: obj(json!({}), &[]) },
        ToolSpec { name: "log_action", zh: "記錄一筆動作到工作階段（例如使用者決定略過或待決定的項目），會出現在報告中。", en: "Record an action in the session (e.g. items the user skipped or left pending); it appears in the report.", schema: obj(json!({ "category": { "type": "string" }, "action": { "type": "string" }, "target": { "type": "string" }, "result": { "type": "string", "enum": RESULTS }, "reversible": { "type": "string", "enum": REVERSIBLE }, "note": { "type": "string" }, "undoHint": { "type": "string" }, "evidence": { "type": "string" }, "command": { "type": "string" }, "bytesFreed": { "type": "integer" } }), &["category", "action"]) },
    ]
}

const RESULTS: [&str; 5] = ["done", "partial", "skipped", "failed", "pending"];
const REVERSIBLE: [&str; 5] = ["yes", "recycle-bin", "undo-script", "reinstall", "no"];

// ---- 給模型看的說明 ----

/// 內建 AI 聊天的系統提示
pub(crate) fn system_prompt(lang: &str) -> String {
    let os = if cfg!(target_os = "macos") { "macOS" } else { "Linux" };
    if lang == "en" {
        format!(
            r#"You are the assistant inside the PC Cleanup desktop app, running on {os}. You help the user scan the computer, clean up unnecessary files, and check hardware/software health.
Rules:
1. Look, then ask, then act. Scan with read-only tools first, explain findings and recommendations (size, risk, whether it can be undone), and act only after the user agrees.
2. Tools that change the computer always run as a dry run first (apply=false); summarize the result for the user, and use apply=true only after they agree. apply=true shows a confirmation dialog and runs only if the user clicks OK. If the user cancels, or the dialog cannot be shown, respect it: do not retry or work around it.
3. clear_folder and clean_old_files delete permanently and can only act on items listed by scan_cleanup_targets with a matching Action. move_to_trash can be undone and only accepts items listed by a scan in this session. For anything else (system items, package caches, startup items, folders the user chooses) give advice and the official method, and let the user do it. This platform has no file organizing feature.
4. A result that is only partly complete is not a success: tell the user what was and was not done, based on the output.
5. Do not open, read, or ask to see personal sensitive files (IDs, passwords, financial documents, recovery codes). If you see such file names, only remind the user to handle them.
6. Do not suggest ending programs the user is using. If a process looks abnormal, explain why and let the user decide.
7. Record items the user skips or leaves pending with log_action; finish with build_report.
8. Reply in English, concise, with bullet points and units on numbers. ~ in paths stands for the user's home folder, and <user> and <computer> stand for the redacted user name and computer name; all of them can be used directly in tool arguments. <other-user> and <email> cannot be restored; do not use them in tool arguments."#
        )
    } else {
        format!(
            r#"你是 PC Cleanup 桌面程式裡的助理，在 {os} 上執行，幫使用者掃描電腦、清理不必要的檔案，並檢查軟硬體健康。
規則：
1. 先看、後問、再動。先用唯讀工具掃描，向使用者說明發現與建議（大小、風險、可不可以還原），使用者同意後才執行。
2. 會改動電腦的工具一律先試跑（apply=false），把結果摘要給使用者看；使用者同意後才用 apply=true。apply=true 會跳出確認視窗，使用者按「確定」才會真的執行；如果使用者取消，或視窗無法顯示，就尊重結果，不要重試或換方式繞過。
3. clear_folder 與 clean_old_files 是永久刪除，只能處理 scan_cleanup_targets 列出、且 Action 相符的項目。move_to_trash 可以還原，只接受這個工作階段的掃描列出的項目。其他項目（系統層項目、套件快取、自動啟動、使用者自己指定的資料夾等）只提供建議與官方做法，請使用者自己處理。這個平台沒有檔案整理功能。
4. 只完成一部分不算成功：依照輸出告訴使用者哪些做了、哪些沒做。
5. 不要打開、讀取或要求查看個人敏感檔案（證件、密碼、金融、復原碼等）；看到這類檔名只提醒使用者自行處理。
6. 不要建議結束使用者正在使用的程式；若有異常程序，說明原因並讓使用者決定。
7. 使用者決定略過或待決定的項目，用 log_action 記下來；最後用 build_report 產生報告。
8. 用繁體中文（台灣用語）回答，簡潔、條列，數字要附單位。路徑中的 ~ 是使用者的家目錄，<user>、<computer> 是遮蔽後的使用者名稱與電腦名稱，都可以直接用在工具參數裡；<other-user> 與 <email> 無法還原，不要用在工具參數中。"#
        )
    }
}

/// MCP initialize 回應裡的 instructions
pub(crate) fn mcp_instructions(lang: &str) -> &'static str {
    if lang == "en" {
        "PC Cleanup tools for this Linux or macOS computer. Look, then ask, then act: scan with read-only tools first, explain findings to the user, and only call tools with apply=true after the user agrees. Every apply=true call shows a confirmation dialog on this computer; if the user cancels, or the dialog cannot be shown, nothing is run: do not retry or work around it. clear_folder/clean_old_files delete permanently and only accept items from scan_cleanup_targets; move_to_trash only accepts items listed by a scan. isError is also true when an action was only partly completed (_meta.outcome is incomplete): read the output before telling the user what happened. Never open personal sensitive files. scan_large_items, scan_dev_artifacts and health_check can take several minutes; tell the user before calling them. Results contain local paths and are returned unredacted."
    } else {
        "這台 Linux 或 macOS 電腦的清理工具。先看、後問、再動：先用唯讀工具掃描並向使用者說明，使用者同意後才用 apply=true。每個 apply=true 都會在這台電腦跳出確認視窗；使用者取消或視窗無法顯示時不會執行，不要重試或繞過。clear_folder／clean_old_files 是永久刪除，只接受 scan_cleanup_targets 列出的項目；move_to_trash 只接受掃描列出的項目。動作只完成一部分時 isError 也是 true（_meta.outcome 是 incomplete），要先看輸出再告訴使用者結果。不要開啟個人敏感檔案。scan_large_items、scan_dev_artifacts、health_check 可能要數分鐘，呼叫前先告訴使用者。結果含本機路徑，不會遮蔽。"
    }
}

// ---- 參數與路徑 ----

/// 展開開頭的 ~，並把遮蔽後的 <user>／<computer> 換回真實名稱。不展開 $變數
pub(crate) fn expand(s: &str) -> String {
    let s = s.trim();
    let out = match (s.strip_prefix('~'), dirs::home_dir()) {
        (Some(rest), Some(h)) if rest.is_empty() || rest.starts_with('/') => format!("{}{rest}", h.to_string_lossy().trim_end_matches('/')),
        _ => s.to_string(),
    };
    crate::llm::Redactor::shared().restore(&out)
}

/// 只看字串：/ 開頭的完整路徑，不含控制字元，也沒有 . 、.. 或空的片段（結尾的 / 除外）
pub(crate) fn is_abs_path(s: &str) -> bool {
    let Some(rest) = s.strip_prefix('/') else { return false };
    let rest = rest.strip_suffix('/').unwrap_or(rest);
    !s.chars().any(char::is_control) && (rest.is_empty() && s.len() == 1 || rest.split('/').all(|x| !matches!(x, "" | "." | "..")))
}

/// 還原 <user> 時用來挑出實際存在的路徑。上層可以是連結：macOS 的 /tmp、/var 本來就是，查本機檔案也不會連到網路
pub(crate) fn local_path_exists(s: &str) -> bool {
    is_abs_path(s) && std::fs::symlink_metadata(s).is_ok()
}

pub fn canonical(p: &Path) -> Option<PathBuf> {
    std::fs::canonicalize(p).ok()
}

/// 逐位元組比較（結尾的 / 不算）。macOS 的檔案系統通常不分大小寫，這裡仍然要求完全相同，只會比較嚴格
pub(crate) fn same_path(a: &Path, b: &Path) -> bool {
    a.components().eq(b.components())
}

pub(crate) fn is_inside(child: &Path, parent: &Path) -> bool {
    child.starts_with(parent) && !same_path(child, parent)
}

/// 開啟呼叫端給的檔案之前，先只用字串確認它在 dirs 其中一個資料夾底下
pub(crate) fn string_inside_any(p: &str, dirs: &[&Path], direct: bool) -> bool {
    let c = Path::new(p);
    is_abs_path(p) && dirs.iter().any(|d| if direct { c.parent().is_some_and(|x| same_path(x, d)) } else { is_inside(c, d) })
}

/// 執行任何東西之前先檢查參數；不合格就整個呼叫失敗
fn check_args(name: &str, args: &Value, zh: bool) -> Result<(), String> {
    let schema = specs().into_iter().find(|t| t.name == name).ok_or_else(|| format!("unknown tool: {name}"))?.schema;
    // 桌面版畫面會多傳 label；清單裡的名稱才會用到，所以忽略它
    let unknown: Vec<String> = args.as_object().into_iter().flatten().map(|(k, _)| k).filter(|k| schema["properties"].get(k.as_str()).is_none() && !(name == "clear_folder" && *k == "label")).map(|k| one_line(k)).collect();
    if !unknown.is_empty() {
        return Err(msg(zh, &format!("這個平台的 {name} 沒有這些參數，沒有執行：{}", short_list(&unknown, zh)), &format!("{name} does not have these arguments on this platform; nothing was run: {}", short_list(&unknown, zh))));
    }
    let bad: Vec<String> = arg_arr(args, "roots").iter().map(|r| expand(r)).chain(arg_s(args, "path")).filter(|p| !is_abs_path(p)).map(|p| one_line(&p)).collect();
    if !bad.is_empty() {
        return Err(msg(
            zh,
            &format!("路徑參數不合格，沒有執行：只接受 / 開頭的完整路徑，不能含控制字元，也不能有 .、.. 或重複的 /。被拒絕的路徑：{}", short_list(&bad, zh)),
            &format!("Path argument rejected; nothing was run. Only absolute paths starting with / are accepted, without control characters, . or .. segments or repeated slashes. Rejected: {}", short_list(&bad, zh)),
        ));
    }
    Ok(())
}

// ---- 掃描結果裡的項目 ----

fn text<'a>(v: &'a Value, k: &str) -> &'a str {
    v.get(k).and_then(Value::as_str).unwrap_or("")
}

fn list<'a>(v: &'a Value, k: &str) -> impl Iterator<Item = &'a Value> {
    v.get(k).and_then(Value::as_array).into_iter().flatten()
}

fn strings(v: &Value, k: &str) -> Vec<String> {
    list(v, k).filter_map(Value::as_str).map(String::from).collect()
}

fn listed_as(t: &Value, requested: &str) -> bool {
    ["RealPath", "Path"].iter().any(|k| !text(t, k).is_empty() && same_path(Path::new(text(t, k)), Path::new(requested)))
}

/// 確認視窗會把路徑整理成單行並限制長度；整理後和原本不同時，使用者看到的就不是實際要處理的路徑，所以拒絕
fn must_be_shown_exactly(p: &str, zh: bool) -> Result<(), String> {
    if one_line(p) == p {
        return Ok(());
    }
    Err(msg(
        zh,
        &format!("路徑太長或含有看不見的字元，確認視窗無法完整顯示，所以沒有執行。請使用者自己在檔案管理員處理：{}", one_line(p)),
        &format!("The path is too long or contains invisible characters, so the confirmation dialog cannot show it exactly; nothing was run. The user should handle it in the file manager: {}", one_line(p)),
    ))
}

/// 找出 scan_cleanup_targets 中路徑相符、且 Action 相符的項目，回傳解析後的實際位置與那一筆資料
fn catalog_target(session: &Path, args: &Value, actions: &[&str], zh: bool) -> Result<(String, Value), String> {
    let data = read_json(&session.join("cleanup-targets.json"));
    if data.get("targets").is_none_or(|t| !t.is_array()) {
        return Err(msg(zh, "請先執行 scan_cleanup_targets。", "Run scan_cleanup_targets first."));
    }
    let requested = arg_s(args, "path").ok_or_else(|| msg(zh, "缺少 path。", "Missing path."))?;
    let shown = one_line(&requested);
    // 先只用字串比對清單，符合才查檔案系統
    let Some(t) = list(&data, "targets").find(|t| actions.contains(&text(t, "Action")) && listed_as(t, &requested)) else {
        let a = actions.join(" / ");
        return Err(msg(
            zh,
            &format!("這個路徑不在可自動清理的清單裡（只能處理 scan_cleanup_targets 中 Action 為 {a} 的項目）：{shown}"),
            &format!("This path is not on the list of folders that can be cleaned automatically (only scan_cleanup_targets items whose Action is {a}): {shown}"),
        ));
    };
    let real = canonical(Path::new(text(t, "RealPath"))).ok_or_else(|| msg(zh, &format!("找不到路徑：{shown}"), &format!("Path not found: {shown}")))?;
    // 掃描之後位置被換成連結時，實際位置會和清單不同
    if canonical(Path::new(&requested)).is_none_or(|c| c != real) {
        return Err(msg(zh, &format!("掃描之後位置變了，請重新執行 scan_cleanup_targets：{shown}"), &format!("The location changed after the scan; run scan_cleanup_targets again: {shown}")));
    }
    let real = real.to_string_lossy().into_owned();
    must_be_shown_exactly(&real, zh)?;
    Ok((real, t.clone()))
}

/// 可以移到垃圾桶的項目：回傳清單裡的路徑與那一筆資料
fn trash_item(session: &Path, args: &Value, zh: bool) -> Result<(String, Value), String> {
    let requested = arg_s(args, "path").ok_or_else(|| msg(zh, "缺少 path。", "Missing path."))?;
    let read = |f: &str| read_json(&session.join(f));
    let (targets, dev, large) = (read("cleanup-targets.json"), read("dev-artifacts.json"), read("large-items.json"));
    let is = |t: &Value, k: &str| t.get(k).and_then(Value::as_bool).unwrap_or(false);
    let found = list(&targets, "targets")
        .filter(|t| text(t, "Action") == "trash")
        .chain(list(&dev, "items"))
        .chain(list(&large, "largeFiles").filter(|t| !is(t, "SystemFile")))
        .find(|t| listed_as(t, &requested));
    let shown = one_line(&requested);
    let Some(t) = found else {
        return Err(msg(
            zh,
            &format!("這個路徑不在掃描結果裡，沒有執行。只接受這個工作階段中 scan_cleanup_targets（Action 為 trash）、scan_dev_artifacts 或 scan_large_items（largeFiles，系統檔除外）列出的項目：{shown}"),
            &format!("This path is not in the scan results; nothing was run. Only items listed in this session by scan_cleanup_targets (Action trash), scan_dev_artifacts or scan_large_items (largeFiles, except system files) are accepted: {shown}"),
        ));
    };
    if is(t, "InUse") {
        return Err(msg(zh, &format!("這個項目看起來正在使用，沒有執行：{shown}（{}）", one_line(&strings(t, "InUseReasons").join("、"))), &format!("This item looks in use; nothing was run: {shown} ({})", one_line(&strings(t, "InUseReasons").join(", ")))));
    }
    must_be_shown_exactly(&requested, zh)?;
    Ok((requested, t.clone()))
}

/// move_to_trash 實際要搬的位置：解析上層的連結；最後一層本身是連結時要搬的是連結，不跟進。
/// 確認視窗顯示它，確認後傳給腳本的也是它：上層的連結之後被改指到別處，也不會處理到別的檔案
fn trash_location(path: &str) -> Option<PathBuf> {
    let p = Path::new(path);
    Some(canonical(p.parent()?)?.join(p.file_name()?))
}

fn size_text(bytes: u64) -> String {
    let mut n = bytes as f64;
    for u in ["B", "KB", "MB", "GB"] {
        if n < 1024.0 {
            return if u == "B" { format!("{n} B") } else { format!("{n:.1} {u}") };
        }
        n /= 1024.0;
    }
    format!("{n:.1} TB")
}

// ---- 執行 ----

/// 依腳本的結束代碼加上分類與說明。腳本的約定：0 成功；1 部分完成或失敗；
/// 2 用法錯誤或安全規則拒絕（也可能是已經處理、但紀錄寫不進去）；3 相關程式執行中；130 收到中斷。負數是被訊號結束。
fn finish_script(out: RunOutput, data: Value, apply: bool, zh: bool) -> ToolResult {
    let (outcome, note) = match (out.exit_code, apply) {
        (0, _) => (None, String::new()),
        (1, true) => ("incomplete".into(), msg(zh, "[沒有全部完成] 只處理了一部分，或處理失敗。請看下面的輸出確認哪些已經處理。", "[not fully done] Only part of it was done, or it failed. See the output below for what was done.")),
        (1, false) => ("incomplete".into(), msg(zh, "[沒有全部完成] 執行時發生錯誤，結果可能不完整。", "[not fully done] An error occurred; the result may be incomplete.")),
        (2, true) => ("refused".into(), msg(zh, "[沒有完成] 安全檢查不通過，或結果無法記錄。請看下面的輸出。", "[not done] A safety check refused it, or the result could not be recorded. See the output below.")),
        (2, false) => ("refused".into(), msg(zh, "[沒有執行] 安全檢查不通過，或參數不正確。", "[not run] A safety check refused it, or an argument was wrong.")),
        (3, _) => ("busy".into(), msg(zh, "[沒有執行] 相關程式正在執行。請使用者先關閉它再試一次；不要替使用者結束程式。", "[not run] A related app is running. The user should close it and try again; do not end it for them.")),
        (130, true) => ("interrupted".into(), msg(zh, "[已中斷] 執行到一半被中斷。已經處理的部分記在工作階段的紀錄裡。", "[interrupted] It was interrupted before it finished. What was already done is recorded in the session log.")),
        (130, false) => ("interrupted".into(), msg(zh, "[已中斷] 執行到一半被中斷，結果不完整。", "[interrupted] It was interrupted before it finished; the result is incomplete.")),
        (c, true) if c < 0 => ("killed".into(), msg(zh, "[異常結束] 腳本被強制結束，可能已經處理了一部分，也可能沒有寫入紀錄。", "[ended abnormally] The script was killed. Part of it may already be done, and it may not be recorded.")),
        (c, false) if c < 0 => ("killed".into(), msg(zh, "[異常結束] 腳本被強制結束，結果不完整。", "[ended abnormally] The script was killed; the result is incomplete.")),
        (c, _) => ("failed".into(), msg(zh, &format!("[失敗] 腳本以代碼 {c} 結束。"), &format!("[failed] The script exited with code {c}."))),
    };
    let mut r = finish(out, data);
    if outcome.is_some() {
        r.output = format!("{note}\n{}", r.output).trim_end().to_string();
        r.outcome = outcome;
    }
    r
}

/// 沒有同意時回傳要給呼叫端的結果；同意時回傳 None
fn not_approved(d: Decision, zh: bool) -> Option<ToolResult> {
    match d {
        Decision::Approved => None,
        Decision::Cancelled => Some(ToolResult { outcome: Some("cancelled"), ..cancelled(zh) }),
        Decision::NotConfirmed(why) => Some(ToolResult { outcome: Some("not-confirmed"), output: why, ..cancelled(zh) }),
    }
}

fn new_session(core: &Core, root: &Path, lang: &str) -> Result<PathBuf, String> {
    let sroot = sessions_root();
    let out = scripts::run(root, "new-session", &[format!("--root={}", sroot.to_string_lossy())], lang)?;
    let dir = out.output.lines().map(str::trim).rfind(|l| !l.is_empty()).map(PathBuf::from).unwrap_or_default();
    // 腳本印出的是解析過連結的位置（macOS 的 /tmp 是 /private/tmp 的連結）
    let inside = canonical(&sroot).is_some_and(|r| canonical(&dir).is_some_and(|d| is_inside(&d, &r)));
    if out.exit_code != 0 || !dir.is_dir() || !inside {
        return Err(format!("new-session failed: {}", out.output));
    }
    *core.session.lock().map_err(|e| e.to_string())? = Some(dir.clone());
    Ok(dir)
}

/// 清理類工具共用的參數：相關程式與 git 專案。登記在清單裡的相關程式一定要檢查，呼叫端只能再加，不能拿掉
fn cleaning_args(args: &Value, target: &Value) -> Vec<String> {
    let mut procs = arg_arr(args, "processNames");
    for p in strings(target, "Procs") {
        if !procs.iter().any(|x| x.eq_ignore_ascii_case(&p)) {
            procs.push(p);
        }
    }
    let mut a: Vec<String> = procs.into_iter().map(|p| format!("--process-names={p}")).collect();
    if arg_b(args, "allowGitRepos") {
        a.push("--allow-git-repos".into());
    }
    a
}

/// 檔案系統上的身分：同一個路徑換成別的項目時會不同。不跟進最後一層的連結
fn identity(p: &Path) -> Option<(u64, u64)> {
    use std::os::unix::fs::MetadataExt;
    std::fs::symlink_metadata(p).ok().map(|m| (m.dev(), m.ino()))
}

/// 會改動電腦的腳本都從這裡執行。apply = false 只試跑；apply = true 時先試跑，腳本會拒絕（系統資料夾、相關程式執行中等）
/// 就直接回報，不要讓使用者按了「確定」才失敗。item 是視窗顯示、也是傳給腳本的那個項目；
/// 視窗開著時它被換成別的東西，就不執行。
fn run_confirmed(root: &Path, sub: &str, mut a: Vec<String>, apply: bool, lang: &str, item: &Path, ask: impl FnOnce() -> Decision) -> Result<ToolResult, String> {
    let zh = lang != "en";
    let before = identity(item);
    let dry = scripts::run(root, sub, &a, lang)?;
    if !apply || dry.exit_code != 0 {
        return Ok(finish_script(dry, Value::Null, false, zh));
    }
    if let Some(r) = not_approved(ask(), zh) {
        return Ok(r);
    }
    if before.is_none() || identity(item) != before {
        let shown = one_line(&item.to_string_lossy());
        return Err(msg(zh, &format!("確認視窗開著的期間，這個位置的項目被換掉了，沒有執行。請重新掃描：{shown}"), &format!("The item at this location was replaced while the confirmation dialog was open; nothing was run. Scan again: {shown}")));
    }
    a.push("--apply".into());
    Ok(finish_script(scripts::run(root, sub, &a, lang)?, Value::Null, true, zh))
}

/// 掃描時在項目裡找到的 git 專案（清理目標與開發產物的欄位位置不同）
fn git_repos(item: &Value) -> Vec<String> {
    let mut r = strings(item, "GitRepos");
    r.extend(item.get("Extra").map(|e| strings(e, "containsGitRepos")).unwrap_or_default());
    r
}

/// allowGitRepos=true 時，在確認視窗加上裡面的 git 專案與警告
fn git_details(args: &Value, target: &Value, details: &mut Vec<String>, warning: &mut String, zh: bool) {
    if !arg_b(args, "allowGitRepos") {
        return;
    }
    let repos = git_repos(target);
    if !repos.is_empty() {
        details.push(msg(zh, &format!("裡面的 git 專案：{}", short_list(&repos, zh)), &format!("Git repositories inside: {}", short_list(&repos, zh))));
    }
    warning.push_str(&msg(zh, "\n呼叫端要求連同裡面的 git 專案一起處理。沒有推送的內容會跟著不見，請先確認都不需要。", "\nThe caller asked to include git repositories inside. Anything not pushed goes with them; make sure none of it is needed."));
}

pub fn run_tool(core: &Core, name: &str, args: &Value, origin: &Origin) -> Result<ToolResult, String> {
    let zh = core.lang() != "en";
    run_tool_asking(core, name, args, &|action, details, warning| confirm::decide(origin, zh, action, details, warning))
}

/// run_tool 的內容。ask 顯示確認視窗並回傳使用者的決定；只有測試會換成別的，讓沒有人按的環境也能檢查按下之後的流程
fn run_tool_asking(core: &Core, name: &str, args: &Value, ask: &dyn Fn(&str, &[String], &str) -> Decision) -> Result<ToolResult, String> {
    let lang = core.lang();
    let zh = lang != "en";
    check_args(name, args, zh)?;
    let apply = arg_b(args, "apply");
    // 只能處理掃描清單裡的項目：還沒有工作階段時清單一定不存在，不要為此建立空的工作階段
    if matches!(name, "clear_folder" | "clean_old_files" | "move_to_trash") && current_session(core)?.is_none() {
        return Err(msg(zh, "請先執行 scan_cleanup_targets（或 scan_dev_artifacts、scan_large_items）。", "Run scan_cleanup_targets (or scan_dev_artifacts, scan_large_items) first."));
    }
    let root = scripts::ensure_extracted()?;
    match name {
        "start_session" => {
            let dir = new_session(core, &root, &lang)?;
            return Ok(ToolResult { ok: true, output: dir.to_string_lossy().into(), data: json!({ "sessionDir": dir }), ..Default::default() });
        }
        "measure_free" => return Ok(finish_script(scripts::run(&root, "measure-free", &[], &lang)?, Value::Null, false, zh)),
        _ => {}
    }

    let session = match current_session(core)? {
        Some(s) => s,
        None => new_session(core, &root, &lang)?,
    };
    let mut a = vec![format!("--session-dir={}", session.to_string_lossy())];
    let int = |a: &mut Vec<String>, key: &str, flag: &str, min: i64, max: i64| {
        if let Some(v) = arg_i(args, key) {
            a.push(format!("--{flag}={}", v.clamp(min, max)));
        }
    };
    let roots = |a: &mut Vec<String>| {
        let r: Vec<String> = arg_arr(args, "roots").iter().map(|r| expand(r)).collect();
        if !r.is_empty() {
            // 後面接的值都以 / 開頭（check_args 檢查過），不會被當成選項
            a.push("--roots".into());
            a.extend(r);
        }
    };
    let scan = |a: Vec<String>, sub: &str, file: &str| -> Result<ToolResult, String> {
        // 這次沒有寫出新的結果時，不要把上一次掃描的內容當成這次的
        let path = session.join(file);
        let stamp = |p: &Path| std::fs::metadata(p).and_then(|m| m.modified()).ok();
        let before = stamp(&path);
        let out = scripts::run(&root, sub, &a, &lang)?;
        let data = if out.exit_code != 0 && stamp(&path) == before { Value::Null } else { read_json(&path) };
        Ok(finish_script(out, data, false, zh))
    };

    match name {
        "scan_overview" => {
            int(&mut a, "top", "top", 1, 100);
            scan(a, "scan-overview", "overview.json")
        }
        "scan_cleanup_targets" => {
            int(&mut a, "olderThanDays", "older-than-days", 1, 3650);
            scan(a, "scan-cleanup-targets", "cleanup-targets.json")
        }
        "scan_large_items" => {
            int(&mut a, "minSizeMB", "min-size-mb", 1, 1_000_000);
            int(&mut a, "top", "top", 1, 500);
            roots(&mut a);
            scan(a, "scan-large-items", "large-items.json")
        }
        "scan_system_items" => scan(a, "scan-system-items", "system-items.json"),
        "scan_dev_artifacts" => {
            int(&mut a, "maxDepth", "max-depth", 1, 64);
            int(&mut a, "recentHours", "recent-hours", 1, 24 * 365);
            roots(&mut a);
            scan(a, "scan-dev-artifacts", "dev-artifacts.json")
        }
        "scan_startup" => scan(a, "scan-startup", "startup.json"),
        "health_check" => scan(a, "health-check", "health.json"),
        "scan_memory" => {
            // 腳本預設不取樣；這裡和 Windows 一樣預設 30 秒
            a.push(format!("--sample-seconds={}", arg_i(args, "sampleSeconds").unwrap_or(30).clamp(0, 120)));
            scan(a, "scan-memory", "memory.json")
        }
        "clear_folder" => {
            let (path, target) = catalog_target(&session, args, &["clear-folder"], zh)?;
            // 確認視窗與紀錄用掃描清單裡的名稱，不用呼叫端提供的文字（避免誤導使用者）
            let label = text(&target, "Name").to_string();
            a.extend([format!("--path={path}"), format!("--label={label}")]);
            a.extend(cleaning_args(args, &target));
            run_confirmed(&root, "clear-folder", a, apply, &lang, Path::new(&path), || {
                let mut details = vec![path.clone()];
                let mut warning = msg(zh, "資料夾內容會永久刪除，不會進垃圾桶；快取會由程式自動重建。", "The folder contents are deleted permanently, not moved to the Trash; apps rebuild their caches automatically.");
                git_details(args, &target, &mut details, &mut warning, zh);
                ask(&msg(zh, &format!("清空快取資料夾：{label}"), &format!("Empty cache folder: {label}")), &details, &warning)
            })
        }
        "clean_old_files" => {
            let (path, target) = catalog_target(&session, args, &["clean-old-files", "clear-folder"], zh)?;
            let days = arg_i(args, "olderThanDays").unwrap_or(7).clamp(1, 3650);
            // 執行中的 AI 工具暫存一定保留（Linux 是 claude-<uid>，所以用萬用字元）
            let mut exclude = arg_arr(args, "excludeTopLevel");
            if !exclude.iter().any(|x| x == "claude*") {
                exclude.push("claude*".into());
            }
            a.extend([format!("--path={path}"), format!("--older-than-days={days}")]);
            a.extend(exclude.iter().map(|x| format!("--exclude-top-level={x}")));
            a.extend(cleaning_args(args, &target));
            run_confirmed(&root, "clean-old-files", a, apply, &lang, Path::new(&path), || {
                let mut details = vec![path.clone(), msg(zh, &format!("排除：{}", exclude.join("、")), &format!("Excluded: {}", exclude.join(", ")))];
                let mut warning = msg(zh, "檔案會永久刪除，不會進垃圾桶。", "Files are deleted permanently, not moved to the Trash.");
                git_details(args, &target, &mut details, &mut warning, zh);
                ask(&msg(zh, &format!("刪除超過 {days} 天沒有變動的檔案"), &format!("Delete files unchanged for more than {days} days")), &details, &warning)
            })
        }
        "move_to_trash" => {
            let (path, item) = trash_item(&session, args, zh)?;
            let real = trash_location(&path).ok_or_else(|| msg(zh, &format!("找不到路徑：{path}"), &format!("Path not found: {path}")))?;
            let shown = real.to_string_lossy().into_owned();
            must_be_shown_exactly(&shown, zh)?;
            a.push(format!("--path={shown}"));
            a.extend(cleaning_args(args, &item));
            run_confirmed(&root, "trash", a, apply, &lang, &real, || {
                let mut details = vec![path.clone()];
                // 上層是連結時，實際搬走的位置和路徑字面不同，要讓使用者看到
                if !same_path(&real, Path::new(&path)) {
                    details.push(msg(zh, &format!("實際位置：{shown}"), &format!("Actual location: {shown}")));
                }
                let size = size_text(item.get("Bytes").and_then(Value::as_u64).unwrap_or(0));
                details.push(msg(zh, &format!("掃描時的大小：{size}"), &format!("Size when scanned: {size}")));
                let mut warning = msg(zh, "可以從垃圾桶還原；清空垃圾桶後才會釋放空間。", "It can be restored from the Trash; space is freed only after the Trash is emptied.");
                git_details(args, &item, &mut details, &mut warning, zh);
                ask(&msg(zh, "移到垃圾桶", "Move to the Trash"), &details, &warning)
            })
        }
        "build_report" => {
            let out = scripts::run(&root, "build-report", &a, &lang)?;
            let rp = session.join("report.html");
            let data = if out.exit_code == 0 && rp.is_file() { json!({ "reportPath": rp }) } else { Value::Null };
            Ok(finish_script(out, data, false, zh))
        }
        "log_action" => {
            a.push(format!("--category={}", arg_raw(args, "category").ok_or_else(|| msg(zh, "缺少 category。", "Missing category."))?));
            a.push(format!("--action={}", arg_raw(args, "action").ok_or_else(|| msg(zh, "缺少 action。", "Missing action."))?));
            for (k, flag) in [("target", "target"), ("note", "note"), ("undoHint", "undo-hint"), ("evidence", "evidence"), ("command", "command")] {
                if let Some(v) = arg_raw(args, k) {
                    a.push(format!("--{flag}={v}"));
                }
            }
            for (k, allowed) in [("result", RESULTS), ("reversible", REVERSIBLE)] {
                if let Some(v) = arg_raw(args, k).filter(|v| allowed.contains(&v.as_str())) {
                    a.push(format!("--{k}={v}"));
                }
            }
            int(&mut a, "bytesFreed", "bytes-freed", 0, i64::MAX);
            Ok(finish_script(scripts::run(&root, "log-action", &a, &lang)?, Value::Null, false, zh))
        }
        _ => Err(format!("unknown tool: {name}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Tmp(PathBuf);
    impl Tmp {
        fn new(name: &str) -> Self {
            let p = canonical(&std::env::temp_dir()).unwrap().join(format!("pcc-tools-{name}-{}", std::process::id()));
            std::fs::create_dir(&p).unwrap();
            Tmp(p)
        }
        fn dir(&self, rel: &str) -> String {
            let p = self.0.join(rel);
            std::fs::create_dir_all(&p).unwrap();
            p.to_string_lossy().into_owned()
        }
        fn write(&self, rel: &str, v: Value) {
            std::fs::write(self.0.join(rel), v.to_string()).unwrap();
        }
    }
    impl Drop for Tmp {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn windows_only_tools_are_not_offered() {
        let names: Vec<&str> = specs().iter().map(|t| t.name).collect();
        assert_eq!(names.len(), 15);
        for n in ["organize_plan", "organize_apply", "organize_undo", "relocate_scan", "relocate_apply", "relocate_undo", "scan_installed_apps", "scan_git_projects", "scan_app_data"] {
            assert!(!names.contains(&n), "{n}");
            assert!(run_tool(&Core::new(), n, &json!({}), &Origin::Mcp).is_err(), "{n}");
        }
    }

    #[test]
    fn paths_and_arguments_are_checked_as_text_first() {
        for ok in ["/", "/a", "/a/b/", "/a b/中文", "/a/.cache", "/a/..b"] {
            assert!(is_abs_path(ok), "{ok}");
        }
        for bad in ["", "a", "./a", "//a", "/a//b", "/a/../b", "/a/.", "/..", "/a\nb", "~", "//"] {
            assert!(!is_abs_path(bad), "{bad:?}");
        }
        assert!(is_inside(Path::new("/a/b"), Path::new("/a")) && !is_inside(Path::new("/ab"), Path::new("/a")) && !is_inside(Path::new("/a/"), Path::new("/a")));
        // Windows 才有的 recycle=true 不能默默忽略（會變成永久刪除）
        let e = run_tool(&Core::new(), "clean_old_files", &json!({ "path": "/x", "recycle": true }), &Origin::Mcp).err().unwrap();
        assert!(e.contains("recycle"), "{e}");
        assert!(check_args("clear_folder", &json!({ "path": "/x", "label": "y" }), true).is_ok());
        assert!(check_args("scan_large_items", &json!({ "roots": ["/x", "--apply"] }), true).is_err());
        assert!(check_args("move_to_trash", &json!({ "path": "/x/../y" }), true).is_err());
        // 沒有工作階段時直接拒絕，不建立
        let core = Core::new();
        assert!(run_tool(&core, "clear_folder", &json!({ "path": "/x" }), &Origin::Mcp).is_err());
        assert!(core.session.lock().unwrap().is_none());
    }

    #[test]
    fn exit_codes_are_never_reported_as_success() {
        for apply in [true, false] {
            for (code, want) in [(1, "incomplete"), (2, "refused"), (3, "busy"), (130, "interrupted"), (-9, "killed"), (77, "failed")] {
                for zh in [true, false] {
                    let r = finish_script(RunOutput { exit_code: code, output: "line".into() }, Value::Null, apply, zh);
                    assert_eq!((r.ok, r.cancelled, r.exit_code, r.outcome), (false, false, code, Some(want)));
                    assert!(r.output.starts_with('[') && r.output.ends_with("\nline"), "{}", r.output);
                }
            }
        }
        let r = finish_script(RunOutput { exit_code: 0, output: "line".into() }, Value::Null, true, true);
        assert_eq!((r.ok, r.outcome, r.output.as_str()), (true, None, "line"));
        // 代碼 2 可能是已經刪除、只是紀錄寫不進去：不能說沒有執行
        let r = finish_script(RunOutput { exit_code: 2, output: String::new() }, Value::Null, true, true);
        assert!(!r.output.contains("沒有執行"), "{}", r.output);
    }

    #[test]
    fn refusals_say_why() {
        assert!(not_approved(Decision::Approved, true).is_none());
        let r = not_approved(Decision::Cancelled, true).unwrap();
        assert_eq!((r.ok, r.cancelled, r.outcome), (false, true, Some("cancelled")));
        let r = not_approved(Decision::NotConfirmed("why".into()), true).unwrap();
        assert_eq!((r.ok, r.cancelled, r.outcome, r.output.as_str()), (false, true, Some("not-confirmed"), "why"));
    }

    #[test]
    fn only_listed_folders_can_be_cleaned() {
        let t = Tmp::new("catalog");
        let (a, b, c) = (t.dir("cache a"), t.dir("manual"), t.dir("other"));
        let link = t.0.join("link");
        std::os::unix::fs::symlink(&a, &link).unwrap();
        let link = link.to_string_lossy().into_owned();
        t.write("cleanup-targets.json", json!({ "targets": [
            { "Name": "A", "Path": link, "RealPath": a, "Action": "clear-folder" },
            { "Name": "B", "Path": b, "RealPath": b, "Action": "manual" },
        ] }));
        let get = |p: &str, actions: &[&str]| catalog_target(&t.0, &json!({ "path": p }), actions, true);
        assert_eq!(get(&a, &["clear-folder"]).unwrap().0, a);
        assert_eq!(get(&link, &["clear-folder"]).unwrap().0, a, "確認視窗顯示實際位置");
        assert!(get(&b, &["clear-folder"]).is_err() && get(&c, &["clear-folder"]).is_err() && get(&format!("{a}/sub"), &["clear-folder"]).is_err());
        assert!(get(&a, &["clean-old-files"]).is_err());
        // 掃描之後連結改指到別的地方
        std::fs::remove_file(&link).unwrap();
        std::os::unix::fs::symlink(&c, &link).unwrap();
        assert!(get(&link, &["clear-folder"]).unwrap_err().contains("位置變了"));
    }

    #[test]
    fn only_scanned_items_can_go_to_the_trash() {
        let t = Tmp::new("trash");
        t.write("cleanup-targets.json", json!({ "targets": [{ "Path": "/t/cache", "RealPath": "/t/cache", "Action": "clear-folder" }, { "Path": "/t/old", "RealPath": "/t/old", "Action": "trash" }] }));
        t.write("dev-artifacts.json", json!({ "items": [{ "Path": "/t/target", "InUse": false }, { "Path": "/t/busy", "InUse": true, "InUseReasons": ["x"] }] }));
        t.write("large-items.json", json!({ "largeFiles": [{ "Path": "/t/big.iso", "SystemFile": false }, { "Path": "/usr/big", "SystemFile": true }], "rootFolders": [{ "Path": "/t/Documents" }] }));
        let get = |p: &str| trash_item(&t.0, &json!({ "path": p }), true).map(|x| x.0);
        for ok in ["/t/old", "/t/target", "/t/big.iso"] {
            assert_eq!(get(ok).unwrap(), ok);
        }
        for bad in ["/t/cache", "/t/busy", "/usr/big", "/t/Documents", "/t", "/etc/passwd"] {
            assert!(get(bad).is_err(), "{bad}");
        }
        assert!(must_be_shown_exactly("/a\u{202E}b", true).is_err() && must_be_shown_exactly(&format!("/{}", "x".repeat(500)), true).is_err());
    }

    #[test]
    fn registered_apps_are_always_checked() {
        let target = json!({ "Procs": ["Chrome", "code"] });
        let a = cleaning_args(&json!({ "processNames": ["chrome", "x"], "allowGitRepos": true }), &target);
        assert_eq!(a, ["--process-names=chrome", "--process-names=x", "--process-names=code", "--allow-git-repos"]);
        // --apply 只能由 run_confirmed 在確認之後加上
        assert!(cleaning_args(&json!({ "apply": true }), &Value::Null).is_empty());
    }

    #[test]
    fn only_the_parent_folders_of_a_trash_item_are_resolved() {
        let t = Tmp::new("location");
        let (a, b) = (t.dir("a"), t.dir("b"));
        let up = t.0.join("up");
        std::os::unix::fs::symlink(&a, &up).unwrap();
        std::os::unix::fs::symlink(&b, Path::new(&a).join("item")).unwrap();
        // 上層的連結解析成實際位置；項目本身是連結時留著，要搬的是連結而不是它指到的 b
        assert_eq!(trash_location(&up.join("item").to_string_lossy()).unwrap(), Path::new(&a).join("item"));
        assert_eq!(trash_location(&t.0.join("none/item").to_string_lossy()), None);
    }

    /// 在假的家目錄裡走完整個流程，包括「確定」之後。確認視窗換成固定的回答，不會真的跳出來
    #[test]
    fn move_to_trash_acts_only_on_what_was_confirmed() {
        let name = "tools::imp::tests::move_to_trash_acts_only_on_what_was_confirmed";
        let home = std::env::var_os("PCC_TEST_HOME").map(PathBuf::from);
        let Some(home) = home else {
            let t = Tmp::new("flow");
            assert!(crate::test_probe::rerun(name, |c| {
                c.env("HOME", &t.0).env("PCC_TEST_HOME", &t.0);
                for k in ["XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "PCC_SESSIONS_ROOT"] {
                    c.env_remove(k);
                }
            }));
            return;
        };
        assert_eq!(dirs::home_dir().as_deref(), Some(home.as_path()));
        let make = |rel: &str| {
            std::fs::create_dir_all(home.join(rel).parent().unwrap()).unwrap();
            std::fs::write(home.join(rel), rel).unwrap();
        };
        let trashed = |n: &str| [".local/share/Trash/files", ".Trash"].iter().any(|d| std::fs::symlink_metadata(home.join(d).join(n)).is_ok());
        let core = Core::new();
        core.settings.lock().unwrap().lang = "en".into();
        let session = PathBuf::from(run_tool(&core, "start_session", &json!({}), &Origin::Cli).unwrap().output);
        assert!(session.starts_with(&home));
        for f in ["Downloads/real/one.iso", "Downloads/other/one.iso", "Downloads/real/two.iso", "Downloads/real/three.iso", "Downloads/real/target.iso"] {
            make(f);
        }
        let up = home.join("up");
        std::os::unix::fs::symlink(home.join("Downloads/real"), &up).unwrap();
        std::os::unix::fs::symlink(home.join("Downloads/real/target.iso"), home.join("Downloads/real/link.iso")).unwrap();
        let listed: Vec<Value> = ["up/one.iso", "up/two.iso", "Downloads/real/three.iso", "Downloads/real/link.iso", "Documents"].iter().map(|p| json!({ "Path": home.join(p), "Bytes": 1 })).collect();
        std::fs::create_dir(home.join("Documents")).unwrap();
        std::fs::write(session.join("large-items.json"), json!({ "largeFiles": listed }).to_string()).unwrap();
        let args = |p: &str| json!({ "path": home.join(p), "apply": true });

        // 沒有同意：不執行
        for d in [Decision::Cancelled, Decision::NotConfirmed("x".into())] {
            let d = std::cell::Cell::new(Some(d));
            let r = run_tool_asking(&core, "move_to_trash", &args("up/one.iso"), &|_, _, _| d.take().unwrap()).unwrap();
            assert!(r.cancelled && !r.ok && home.join("Downloads/real/one.iso").is_file(), "{}", r.output);
        }
        // 腳本會拒絕的（整個個人資料夾）：不問使用者
        let r = run_tool_asking(&core, "move_to_trash", &args("Documents"), &|_, _, _| panic!("不應該問使用者")).unwrap();
        assert_eq!((r.ok, r.outcome), (false, Some("refused")), "{}", r.output);
        // 視窗開著時上層的連結被改指到別的地方：處理的仍是視窗顯示的那個檔案
        let r = run_tool_asking(&core, "move_to_trash", &args("up/one.iso"), &|_, details, _| {
            assert!(details.iter().any(|d| d.ends_with(&home.join("Downloads/real/one.iso").to_string_lossy().into_owned())), "{details:?}");
            std::fs::remove_file(&up).unwrap();
            std::os::unix::fs::symlink(home.join("Downloads/other"), &up).unwrap();
            Decision::Approved
        })
        .unwrap();
        assert!(r.ok, "{}", r.output);
        assert!(!home.join("Downloads/real/one.iso").exists() && home.join("Downloads/other/one.iso").is_file() && trashed("one.iso"));
        // 視窗開著時項目本身被換掉：不執行
        let three = home.join("Downloads/real/three.iso");
        let e = run_tool_asking(&core, "move_to_trash", &args("Downloads/real/three.iso"), &|_, _, _| {
            std::fs::rename(home.join("Downloads/real/two.iso"), &three).unwrap();
            Decision::Approved
        });
        assert!(e.err().unwrap().contains("was replaced"));
        assert_eq!(std::fs::read_to_string(&three).unwrap(), "Downloads/real/two.iso");
        // 項目本身是連結：搬走連結，指到的檔案留著
        let r = run_tool_asking(&core, "move_to_trash", &args("Downloads/real/link.iso"), &|_, _, _| Decision::Approved).unwrap();
        assert!(r.ok, "{}", r.output);
        assert!(std::fs::symlink_metadata(home.join("Downloads/real/link.iso")).is_err() && home.join("Downloads/real/target.iso").is_file() && trashed("link.iso"));
    }
}
