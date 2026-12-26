//! Windows 的平台差異。

use super::KeyAction;
use regex::Regex;
use std::borrow::Cow;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::LazyLock;

pub const PLATFORM: &str = "windows";
pub const APP_NAME: &str = "PC Cleanup";
/// 0.2.0 以前的產品名稱是 Windows PC Cleanup。這個服務名稱、下面的設定資料夾與 scripts/windows.rs 的資料夾沿用當時的名稱，
/// 改掉的話使用者的 API key 與設定就會不見
pub const KEYRING_SERVICE: &str = "windows-pc-cleanup";
/// 金鑰儲存區在 Windows 一定存在，不用先檢查
pub const CHECK_KEY_STORE_FIRST: bool = false;
/// 命令列程式的檔名，以及確認視窗裡說明來源時用的兩種寫法
pub const CLI_EXE: &str = "pc-cleanup-cli.exe";
pub const CLI_SOURCES: (&str, &str) = ("pc-cleanup-cli.exe 或 pc-cleanup.exe --cli", "pc-cleanup-cli.exe or pc-cleanup.exe --cli");
/// 說明文字裡怎麼稱呼這個執行檔
pub const THIS_EXE: (&str, &str) = ("這個 exe", "this exe");

/// 放設定檔的資料夾
pub fn config_dir() -> Option<PathBuf> {
    Some(dirs::config_dir().unwrap_or_else(std::env::temp_dir).join("WindowsPcCleanup"))
}

pub fn is_admin() -> bool {
    // SAFETY：沒有參數的查詢函式
    unsafe { windows_sys::Win32::UI::Shell::IsUserAnAdmin() != 0 }
}

/// 系統介面語言是中文就用 zh-TW，其他用 en（與腳本的判斷一致）
pub fn system_lang() -> &'static str {
    // SAFETY：沒有參數的查詢函式
    let id = unsafe { windows_sys::Win32::Globalization::GetUserDefaultUILanguage() };
    if id & 0x3ff == 0x04 { "zh-TW" } else { "en" }
}

/// 主視窗的 HWND，讓確認視窗成為它的子視窗
pub fn window_handle(w: &tauri::WebviewWindow) -> isize {
    w.hwnd().map(|h| h.0 as isize).unwrap_or(0)
}

/// 開啟資料夾會不會變成執行程式（只有 macOS 的 .app 等套件會）
pub fn is_launchable_dir(_p: &Path) -> bool {
    false
}

/// 遮蔽用：把任何磁碟上的 X:\Users\<名稱>（含 JSON 跳脫的 \\ 與 /）換成 %USERPROFILE%
pub fn mask_home_paths(s: &str) -> Cow<'_, str> {
    static PROFILE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"(?i)\b[A-Z]:(\\\\|\\|/)Users(\\\\|\\|/)[^\\/"\r\n\t<>|]+"#).expect("valid regex"));
    PROFILE.replace_all(s, "%USERPROFILE%")
}

/// 遮蔽用：登入名稱與電腦名稱
pub fn login_name() -> Option<String> {
    std::env::var("USERNAME").ok()
}
pub fn computer_name() -> Option<String> {
    std::env::var("COMPUTERNAME").ok()
}

/// release 版是 Windows 視窗程式（沒有主控台）：從終端機直接執行、沒有導向 stdout 時，附加到上層的主控台才看得到輸出。
/// 被 agent 以管線呼叫時 stdout 已經是管線，不做任何事。
pub fn attach_parent_console() {
    use windows_sys::Win32::System::Console::{ATTACH_PARENT_PROCESS, AttachConsole, GetStdHandle, STD_OUTPUT_HANDLE};
    // SAFETY：只查詢與附加主控台，沒有傳入指標
    unsafe {
        let h = GetStdHandle(STD_OUTPUT_HANDLE);
        if h.is_null() || h == windows_sys::Win32::Foundation::INVALID_HANDLE_VALUE {
            AttachConsole(ATTACH_PARENT_PROCESS);
        }
    }
}

/// 只有 Linux／macOS 需要（見 unix.rs）
pub fn leave_interrupts_to_the_script() {}

/// 金鑰存取失敗的說明
pub fn key_error(e: &keyring::Error, action: KeyAction, zh: bool) -> String {
    match (action, zh) {
        (KeyAction::Read, true) => format!("無法讀取 Windows 認證管理員，不知道有沒有存過 API key：{e}"),
        (KeyAction::Read, false) => format!("Windows Credential Manager could not be read, so it is unknown whether an API key is saved: {e}"),
        _ => e.to_string(),
    }
}

// ---- 命令列的 --json-file ----

/// UNC（\\主機、//主機）、\\?\、\\.\、\??\ 開頭的路徑。只看字串
pub(crate) fn is_unc_like(s: &str) -> bool {
    let t = s.trim_start().replace('/', "\\");
    t.starts_with("\\\\") || t.starts_with("\\??\\")
}

/// --json-file：UNC 類的形式直接拒絕；其他以目前資料夾補成完整路徑後交給 tools::local_path_exists
/// （本機磁碟區、逐段不跟進連結）。目前資料夾本身是 UNC 時，相對路徑也會被拒
pub fn json_file_ok(f: &Path) -> bool {
    let s = f.to_string_lossy();
    if is_unc_like(&s) {
        return false;
    }
    let full = if crate::tools::is_abs_path(&s) {
        s.replace('/', "\\")
    } else if s.starts_with(['\\', '/']) || s.get(1..2) == Some(":") {
        return false; // \x（目前磁碟的根目錄）與 C:x（磁碟代號後接相對路徑）不接受，避免依賴各磁碟的目前資料夾
    } else {
        match std::env::current_dir() {
            Ok(d) => d.join(s.replace('/', "\\").as_str()).to_string_lossy().into_owned(),
            Err(_) => return false,
        }
    };
    crate::tools::local_path_exists(&full)
}

pub const JSON_FILE_RULE: &str = "--json-file must be an existing file on a local drive, not UNC, \\\\?\\ forms, a network drive or a path through a link";

// ---- Claude Desktop 的設定檔 ----

/// Microsoft Store（MSIX）版 Claude Desktop 的套件資料夾名稱
const MSIX_PACKAGE: &str = "Claude_pzs8sxrjxfjjc";

/// Claude Desktop 設定檔位置：Microsoft Store（MSIX）版在套件的 LocalCache 裡，一般安裝版在 %APPDATA%\Claude。
/// 已有設定檔的位置優先；都沒有時，有 MSIX 套件就用 MSIX 的位置，否則用 %APPDATA%\Claude（資料夾要存在）。
pub fn claude_config_path(config_file: &str) -> Option<PathBuf> {
    let mut candidates = Vec::new();
    if let Some(local) = dirs::data_local_dir()
        && let Ok(rd) = std::fs::read_dir(local.join("Packages"))
    {
        for e in rd.flatten() {
            // 只比對 Claude Desktop 的完整套件名稱（名稱後半是發行者雜湊），不會誤選其他以 Claude_ 開頭的套件
            if e.file_name().to_string_lossy().eq_ignore_ascii_case(MSIX_PACKAGE) && e.path().is_dir() {
                candidates.push(e.path().join(r"LocalCache\Roaming\Claude"));
            }
        }
    }
    if let Some(roaming) = dirs::config_dir() {
        candidates.push(roaming.join("Claude"));
    }
    if let Some(c) = candidates.iter().find(|d| d.join(config_file).is_file()) {
        return Some(c.join(config_file));
    }
    // MSIX 套件存在時，設定資料夾可能還沒建立，直接用它
    if let Some(c) = candidates.iter().find(|d| d.to_string_lossy().contains(r"\Packages\")) {
        return Some(c.join(config_file));
    }
    candidates.into_iter().find(|d| d.is_dir()).map(|d| d.join(config_file))
}

/// 設定檔要改寫的實際位置（Linux／macOS 會先解析連結，見 unix.rs）
pub fn config_write_target(path: &Path) -> std::io::Result<PathBuf> {
    Ok(path.to_path_buf())
}

/// 建立新檔（已存在就失敗）。Linux／macOS 會限制成只有自己能讀寫
pub fn create_new_private(path: &Path) -> std::io::Result<std::fs::File> {
    std::fs::OpenOptions::new().write(true).create_new(true).open(path)
}

/// 寫入暫存檔（之後改名成設定檔）；已存在就覆寫
pub fn write_private(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    std::fs::File::create(path)?.write_all(bytes)
}

/// 要寫進其他程式設定檔的執行檔位置（Linux／macOS 有些打包方式的執行位置是暫時的，見 unix.rs）
pub fn lasting_exe(exe: &Path, _zh: bool) -> Result<PathBuf, String> {
    Ok(exe.to_path_buf())
}

/// 命令列模式的目前資料夾；只有 Linux 的 AppImage 需要換回來
pub fn restore_current_dir() {}

/// 用系統預設的程式開啟網址或檔案
pub fn open_external(target: &str) -> Result<(), String> {
    tauri_plugin_opener::open_url(target, None::<&str>).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 改名後設定、API key 與 WebView 資料都要沿用：這些名稱不能跟著產品名稱改
    #[test]
    fn renaming_the_app_keeps_settings_keys_and_webview_data() {
        assert_eq!(APP_NAME, "PC Cleanup");
        assert_eq!(KEYRING_SERVICE, "windows-pc-cleanup");
        assert!(config_dir().unwrap().ends_with("WindowsPcCleanup"));
        assert!(crate::scripts::app_data_dir().ends_with("WindowsPcCleanup"));
        let conf: serde_json::Value = serde_json::from_str(include_str!("../../tauri.conf.json")).unwrap();
        assert_eq!(conf["productName"], APP_NAME);
        // WebView2 的資料在 %LOCALAPPDATA%\<identifier>，和產品名稱無關
        assert_eq!(conf["identifier"], "io.github.chijiun.pccleanup");
        assert_eq!(conf["mainBinaryName"], "pc-cleanup");
    }
}
