//! Tauri 桌面程式進入點與前端可呼叫的 command。合約見 app/src/api.ts。

mod cli;
mod confirm;
mod connect;
mod llm;
mod mcp;
mod platform;
mod scripts;
mod settings;
#[cfg(all(test, unix))]
mod test_probe;
mod tools;

use serde::Serialize;
use serde_json::Value;
use std::path::Path;
use std::sync::Arc;
use tauri::State;
use tools::{Core, ToolResult};

type St<'a> = State<'a, Arc<Core>>;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct AppInfo {
    version: String,
    scripts_dir: String,
    sessions_root: String,
    lang: String,
    /// windows、linux 或 macos
    platform: &'static str,
    /// 這個平台提供的工具；畫面依此決定顯示哪些功能
    tools: Vec<&'static str>,
    /// 執行腳本需要的 Python（Windows 用 PowerShell，沒有這個值）
    python: Option<scripts::PythonStatus>,
    is_admin: bool,
    exe_path: String,
    current_session: Option<String>,
}

#[tauri::command]
async fn app_info(state: St<'_>) -> Result<AppInfo, String> {
    let root = scripts::ensure_extracted()?;
    Ok(AppInfo {
        version: env!("CARGO_PKG_VERSION").into(),
        scripts_dir: scripts::scripts_dir(&root).to_string_lossy().into(),
        sessions_root: tools::sessions_root().to_string_lossy().into(),
        lang: state.lang(),
        platform: platform::PLATFORM,
        tools: tools::specs().iter().map(|t| t.name).collect(),
        python: tauri::async_runtime::spawn_blocking(scripts::python_status).await.map_err(|e| e.to_string())?,
        is_admin: platform::is_admin(),
        exe_path: std::env::current_exe().map(|p| p.to_string_lossy().into_owned()).unwrap_or_default(),
        current_session: state.session.lock().map_err(|e| e.to_string())?.as_ref().map(|p| p.to_string_lossy().into_owned()),
    })
}

#[tauri::command]
async fn run_tool(window: tauri::WebviewWindow, state: St<'_>, name: String, args: Value) -> Result<ToolResult, String> {
    let hwnd = platform::window_handle(&window);
    let core = state.inner().clone();
    tauri::async_runtime::spawn_blocking(move || tools::run_tool(&core, &name, &args, &confirm::Origin::Gui(hwnd)))
        .await
        .map_err(|e| e.to_string())?
}

#[tauri::command]
async fn get_settings(state: St<'_>) -> Result<settings::Settings, String> {
    Ok(state.settings.lock().map_err(|e| e.to_string())?.clone())
}

#[tauri::command]
async fn save_settings(state: St<'_>, settings: settings::Settings) -> Result<(), String> {
    let mut s = settings;
    s.sanitize();
    settings::save(&s)?;
    *state.settings.lock().map_err(|e| e.to_string())? = s;
    Ok(())
}

#[tauri::command]
async fn provider_presets() -> Result<Vec<llm::Preset>, String> {
    Ok(llm::presets())
}

fn known_provider(p: &str) -> Result<(), String> {
    if llm::presets().iter().any(|x| x.id == p) { Ok(()) } else { Err(format!("unknown provider: {p}")) }
}

#[tauri::command]
async fn set_api_key(state: St<'_>, provider: String, key: String) -> Result<(), String> {
    known_provider(&provider)?;
    settings::set_key(&provider, &key, state.lang() != "en")
}

#[tauri::command]
async fn has_api_key(state: St<'_>, provider: String) -> Result<bool, String> {
    known_provider(&provider)?;
    Ok(settings::get_key(&provider, state.lang() != "en")?.is_some())
}

#[tauri::command]
async fn delete_api_key(state: St<'_>, provider: String) -> Result<(), String> {
    known_provider(&provider)?;
    settings::delete_key(&provider, state.lang() != "en")
}

fn current_settings(state: &St<'_>) -> Result<(settings::Settings, Option<String>), String> {
    let s = state.settings.lock().map_err(|e| e.to_string())?.clone();
    // 地端模型不需要 key：金鑰儲存區無法使用時（例如 Linux 沒有 Secret Service）仍然要能用
    let local = llm::presets().iter().any(|p| p.id == s.provider && p.local);
    let key = if local { None } else { settings::get_key(&s.provider, s.lang != "en")? };
    Ok((s, key))
}

#[tauri::command]
async fn list_models(state: St<'_>) -> Result<Vec<String>, String> {
    let (s, key) = current_settings(&state)?;
    llm::list_models(&s, key).await
}

#[tauri::command]
async fn chat(state: St<'_>, messages: Vec<llm::ChatMessage>) -> Result<llm::ChatMessage, String> {
    let (s, key) = current_settings(&state)?;
    llm::chat(&s, key, messages).await
}

/// 只允許開啟工作階段根資料夾底下的檔案或資料夾
#[tauri::command]
async fn open_session_path(path: String) -> Result<(), String> {
    let sroot = tools::sessions_root();
    let root = tools::canonical(&sroot).ok_or("sessions folder not found")?;
    // 開啟前先只用字串確認在工作階段根資料夾底下（UNC 或外部路徑不會被存取）
    let dirs = [sroot.as_path(), root.as_path()];
    let same_as_root = dirs.iter().any(|d| tools::same_path(Path::new(path.trim_end_matches(['\\', '/'])), d));
    if !tools::is_abs_path(&path) || !(same_as_root || tools::string_inside_any(&path, &dirs, false)) {
        return Err("only files inside the sessions folder can be opened".into());
    }
    let p = tools::canonical(Path::new(&path)).ok_or("path not found")?;
    if !(tools::same_path(&p, &root) || tools::is_inside(&p, &root)) {
        return Err("only files inside the sessions folder can be opened".into());
    }
    let ext = p.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    if platform::is_launchable_dir(&p) || p.is_file() && !["html", "csv", "json", "jsonl", "log", "txt", "xml"].contains(&ext.as_str()) {
        return Err("this file type cannot be opened from the app".into());
    }
    platform::open_external(&p.to_string_lossy())
}

#[tauri::command]
async fn open_url(url: String) -> Result<(), String> {
    if !url.starts_with("https://") || url.chars().any(|c| c.is_whitespace() || c == '"') {
        return Err("only https URLs are allowed".into());
    }
    platform::open_external(&url)
}

/// 用 OpenRouter 登入：開瀏覽器 → 使用者登入並同意 → 本機接收授權碼 → 換成 API key 存進系統的金鑰儲存區，並切換到 OpenRouter
#[tauri::command]
async fn openrouter_login(state: St<'_>) -> Result<(), String> {
    let zh = state.lang() != "en";
    settings::check_key_store(zh)?;
    let _guard = connect::LoginGuard::acquire(zh)?;
    let pending = connect::start_login()?;
    platform::open_external(&pending.auth_url)?;
    let (pending, code) = tauri::async_runtime::spawn_blocking(move || {
        let c = connect::wait_for_code(&pending, zh);
        (pending, c)
    })
    .await
    .map_err(|e| e.to_string())?;
    let key = connect::exchange_code(&pending, &code?, zh).await?;
    settings::set_key("openrouter", &key, zh)?;
    let mut s = state.settings.lock().map_err(|e| e.to_string())?.clone();
    if s.provider != "openrouter" {
        s.provider = "openrouter".into();
        s.model = String::new();
        s.base_url = String::new();
    }
    if s.model.is_empty() {
        s.model = llm::presets().into_iter().find(|p| p.id == "openrouter").map(|p| p.default_model.to_string()).unwrap_or_default();
    }
    s.sanitize();
    settings::save(&s)?;
    *state.settings.lock().map_err(|e| e.to_string())? = s;
    Ok(())
}

#[tauri::command]
async fn openrouter_cancel() -> Result<(), String> {
    connect::cancel_login();
    Ok(())
}

#[tauri::command]
async fn claude_desktop_status() -> Result<connect::ClaudeDesktopStatus, String> {
    Ok(connect::claude_status())
}

/// 加入或移除 Claude Desktop 的 MCP 設定（會跳原生確認視窗）。回傳 false 代表使用者取消。
#[tauri::command]
async fn claude_desktop_connect(window: tauri::WebviewWindow, state: St<'_>, add: bool) -> Result<bool, String> {
    let hwnd = platform::window_handle(&window);
    let zh = state.lang() != "en";
    tauri::async_runtime::spawn_blocking(move || connect::claude_set(&confirm::Origin::Gui(hwnd), zh, add))
        .await
        .map_err(|e| e.to_string())?
}

#[tauri::command]
async fn detect_local_models(state: St<'_>) -> Result<Vec<connect::LocalServer>, String> {
    // 以已儲存的設定為準：目前用的是地端供應商且填了自訂位址時，也偵測那個位址
    let (provider, base_url) = {
        let s = state.settings.lock().map_err(|e| e.to_string())?;
        (s.provider.clone(), s.base_url.clone())
    };
    Ok(connect::detect_local(&provider, &base_url).await)
}

#[tauri::command]
async fn mcp_config(state: St<'_>) -> Result<String, String> {
    serde_json::to_string_pretty(&connect::mcp_config(state.lang() != "en")?).map_err(|e| e.to_string())
}

/// 無視窗模式共用：載入設定，再套用命令列的 --lang en|zh-TW（只影響這次執行，不寫回設定）
fn headless_core(args: &[String]) -> Core {
    let core = Core::new();
    if let Some(l) = args.iter().position(|a| a == "--lang").and_then(|i| args.get(i + 1))
        && let Ok(mut s) = core.settings.lock()
    {
        s.lang = if l == "en" { "en".into() } else { "zh-TW".into() };
    }
    core
}

/// pc-cleanup.exe --mcp：stdio MCP server
pub fn run_mcp(args: &[String]) {
    mcp::serve(headless_core(args));
}

/// pc-cleanup.exe --cli ...：args 是 --cli 之後的參數，回傳結束代碼。standalone：目前執行的是主控台版 pc-cleanup-cli
pub fn run_cli(args: &[String], standalone: bool) -> i32 {
    if standalone {
        connect::set_standalone_cli();
    }
    platform::restore_current_dir();
    cli::run(&headless_core(args), args)
}

/// 唯一的參數是 --version 時印出版本並回傳結束代碼
pub fn print_version(args: &[String]) -> Option<i32> {
    if args != ["--version"] {
        return None;
    }
    platform::attach_parent_console();
    println!("pc-cleanup {}", env!("CARGO_PKG_VERSION"));
    Some(0)
}

/// Linux／macOS 用同一個執行檔再開一個行程顯示確認視窗（見 confirm/unix.rs）。
/// 是那個行程時顯示視窗並回傳結束代碼；其他情況（以及 Windows）回傳 None
pub fn confirm_dialog_helper(args: &[String]) -> Option<i32> {
    confirm::helper_main(args)
}

/// 參數擺放錯誤時：輸出 JSON 錯誤並回傳結束代碼 2（不載入設定、不開視窗）
pub fn cli_usage_error(message: &str) -> i32 {
    cli::print_usage_error(message)
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .manage(Arc::new(Core::new()))
        .invoke_handler(tauri::generate_handler![
            app_info,
            run_tool,
            get_settings,
            save_settings,
            provider_presets,
            set_api_key,
            has_api_key,
            delete_api_key,
            list_models,
            chat,
            open_session_path,
            open_url,
            mcp_config,
            openrouter_login,
            openrouter_cancel,
            claude_desktop_status,
            claude_desktop_connect,
            detect_local_models
        ])
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}
