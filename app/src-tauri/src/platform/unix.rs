//! Linux 與 macOS 的平台差異。

use super::KeyAction;
use regex::Regex;
use std::borrow::Cow;
use std::ffi::CStr;
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitStatus};
use std::sync::LazyLock;
use std::time::{Duration, Instant};

#[path = "appimage.rs"]
mod appimage;

pub const PLATFORM: &str = if cfg!(target_os = "macos") { "macos" } else { "linux" };
pub const APP_NAME: &str = "PC Cleanup";
/// 放設定檔與解壓腳本的資料夾名稱（Linux：~/.config 與 ~/.local/share；macOS：~/Library/Application Support）
const APP_DIR: &str = "pc-cleanup";
pub const KEYRING_SERVICE: &str = "pc-cleanup";
/// Linux 可能沒有任何 Secret Service，登入前先檢查
pub const CHECK_KEY_STORE_FIRST: bool = true;
pub const CLI_EXE: &str = "pc-cleanup-cli";
pub const CLI_SOURCES: (&str, &str) = ("pc-cleanup-cli 或 pc-cleanup --cli", "pc-cleanup-cli or pc-cleanup --cli");
pub const THIS_EXE: (&str, &str) = ("這個程式", "this program");

pub fn euid() -> u32 {
    // SAFETY：沒有參數的查詢函式，不會失敗
    unsafe { libc::geteuid() }
}

/// 放設定檔的資料夾。找不到家目錄時不改用共用的暫存資料夾：別人可以先在那裡放好設定，把 API 網址指到自己的主機
pub fn config_dir() -> Option<PathBuf> {
    dirs::config_dir().map(|d| d.join(APP_DIR))
}

/// 放解壓腳本的資料夾；同樣不改用暫存資料夾
pub fn data_dir() -> Option<PathBuf> {
    dirs::data_local_dir().map(|d| d.join(APP_DIR))
}

pub fn is_admin() -> bool {
    euid() == 0
}

/// 系統介面語言是中文就用 zh-TW，其他用 en
#[cfg(target_os = "linux")]
pub fn system_lang() -> &'static str {
    // 順序依 GNU gettext：LANGUAGE、LC_ALL、LC_MESSAGES、LANG
    let first = ["LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"].iter().filter_map(|k| std::env::var(k).ok()).find(|v| !v.is_empty());
    lang_of(first.as_deref().unwrap_or(""))
}

/// 從 Finder 啟動的程式沒有 LANG，所以查系統的偏好語言
#[cfg(target_os = "macos")]
pub fn system_lang() -> &'static str {
    let first = objc2_foundation::NSLocale::preferredLanguages().firstObject().map(|s| s.to_string());
    lang_of(first.as_deref().unwrap_or(""))
}

fn lang_of(tag: &str) -> &'static str {
    if tag.to_ascii_lowercase().starts_with("zh") { "zh-TW" } else { "en" }
}

/// 確認視窗由另一個行程顯示（見 confirm/unix.rs），不需要主視窗的代號
pub fn window_handle(_w: &tauri::WebviewWindow) -> isize {
    0
}

/// 開啟資料夾會不會變成執行程式：macOS 的 .app、.workflow 等套件其實是資料夾。
/// 工作階段資料夾的名稱都沒有副檔名，所以有副檔名的一律不開
pub fn is_launchable_dir(p: &Path) -> bool {
    p.is_dir() && p.extension().is_some()
}

/// 遮蔽用：自己的家目錄換成 ~（tools::expand 會換回來）；/home、/Users 底下其他帳號的名稱也遮掉
pub fn mask_home_paths(s: &str) -> Cow<'_, str> {
    static HOME: LazyLock<Option<String>> = LazyLock::new(|| dirs::home_dir().map(|h| h.to_string_lossy().trim_end_matches('/').to_string()).filter(|h| h.len() > 1));
    Cow::Owned(mask_homes(s, HOME.as_deref()))
}

fn mask_homes(s: &str, home: Option<&str>) -> String {
    static OTHERS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"(?i)(/(?:home|Users)/)([^/\\\s"'<>|:;,()\[\]{}]+)"#).expect("valid regex"));
    let mut out = String::with_capacity(s.len());
    let mut last = 0;
    if let Some(h) = home {
        // 前後緊接著檔名字元時是別的路徑（/mnt/home/alice、/home/alice2），不能換成 ~
        let part = |c: char| c.is_alphanumeric() || matches!(c, '_' | '-' | '.');
        for (i, _) in s.match_indices(h) {
            let end = i + h.len();
            if i >= last && !s[..i].chars().next_back().is_some_and(|c| part(c) || c == '/') && !s[end..].chars().next().is_some_and(part) {
                out.push_str(&s[last..i]);
                out.push('~');
                last = end;
            }
        }
    }
    out.push_str(&s[last..]);
    let own = home.and_then(|h| h.rsplit('/').next()).unwrap_or("");
    OTHERS
        .replace_all(&out, |c: &regex::Captures| match &c[2] {
            n if n.eq_ignore_ascii_case("shared") => c[0].to_string(),
            n if n == own => format!("{}<user>", &c[1]),
            _ => format!("{}<other-user>", &c[1]),
        })
        .into_owned()
}

/// 遮蔽用：登入名稱與電腦名稱
pub fn login_name() -> Option<String> {
    ["USER", "LOGNAME"].iter().find_map(|k| std::env::var(k).ok().filter(|v| !v.is_empty()))
}
pub fn computer_name() -> Option<String> {
    let mut buf = [0u8; 256];
    // SAFETY：傳入的長度比緩衝區少 1，最後一個位元組一定是 0
    let r = unsafe { libc::gethostname(buf.as_mut_ptr().cast(), buf.len() - 1) };
    if r != 0 {
        return None;
    }
    let name = CStr::from_bytes_until_nul(&buf).ok()?.to_string_lossy().into_owned();
    // 只取第一段：macOS 是 <名稱>.local，公司網路可能帶完整網域
    name.split('.').next().map(String::from).filter(|n| !n.is_empty())
}

/// Linux／macOS 的命令列程式本來就有終端機
pub fn attach_parent_console() {}

/// 在終端機按 Ctrl+C 時，訊號會同時送給本程式與它啟動的腳本。腳本會停下來並把已經做的寫進紀錄（結束代碼 130）；
/// 本程式如果跟著立刻結束，使用者就看不到結果。命令列模式在執行工具前呼叫這裡，之後由腳本的結束代碼決定結果。
/// 用空的處理函式而不是 SIG_IGN：SIG_IGN 會被子行程繼承，腳本就收不到 Ctrl+C；處理函式在 exec 後會恢復成預設。
pub fn leave_interrupts_to_the_script() {
    extern "C" fn ignore(_: libc::c_int) {}
    // SAFETY：處理函式不做任何事，符合訊號處理函式的限制
    unsafe {
        let handler: extern "C" fn(libc::c_int) = ignore;
        libc::signal(libc::SIGINT, handler as libc::sighandler_t);
    }
}

/// 等子行程結束；超過時間回傳 None（不結束它，由呼叫端決定）
pub fn wait_timeout(child: &mut Child, limit: Duration) -> std::io::Result<Option<ExitStatus>> {
    let start = Instant::now();
    loop {
        if let Some(st) = child.try_wait()? {
            return Ok(Some(st));
        }
        if start.elapsed() >= limit {
            return Ok(None);
        }
        std::thread::sleep(Duration::from_millis(50));
    }
}

/// 金鑰存取失敗的說明：要讓使用者知道沒有存、也不會改存成檔案；讀不到時不能說成沒有設定
pub fn key_error(e: &keyring::Error, action: KeyAction, zh: bool) -> String {
    let mac = cfg!(target_os = "macos");
    let result = match (action, zh) {
        (KeyAction::Save, true) => "API key 沒有儲存（本程式不會改存成檔案）",
        (KeyAction::Save, false) => "so the API key was not saved (this app never saves it to a file instead)",
        (KeyAction::Read, true) => "不知道有沒有存過 API key",
        (KeyAction::Read, false) => "so it is unknown whether an API key is saved",
        (KeyAction::Delete, true) => "API key 沒有刪除",
        (KeyAction::Delete, false) => "so the API key was not deleted",
    };
    match (mac, zh) {
        (true, true) => format!("無法使用 macOS 鑰匙圈，{result}。請確認登入鑰匙圈已解鎖，並允許本程式存取。\n詳細原因：{e}"),
        (true, false) => format!("The macOS keychain could not be used, {result}. Make sure the login keychain is unlocked and allow this app to use it.\nDetails: {e}"),
        (false, true) => format!("無法使用 Secret Service，{result}。請安裝並解鎖 GNOME Keyring、KDE 錢包或其他支援 Secret Service 的程式。\n詳細原因：{e}"),
        (false, false) => format!("Secret Service could not be used, {result}. Install and unlock GNOME Keyring, KDE Wallet or another Secret Service provider.\nDetails: {e}"),
    }
}

/// 命令列的 --json-file：必須是一般檔案（裝置與具名管線可能永遠讀不完）
pub fn json_file_ok(f: &Path) -> bool {
    std::fs::metadata(f).is_ok_and(|m| m.is_file())
}

pub const JSON_FILE_RULE: &str = "--json-file must be an existing regular file";

/// Claude Desktop 設定檔位置。macOS：~/Library/Application Support/Claude；Linux（Ubuntu、Debian 的官方測試版）：~/.config/Claude。
/// 兩個路徑都寫在 https://modelcontextprotocol.io/docs/develop/connect-local-servers ；
/// Linux 版支援的發行版見 https://code.claude.com/docs/en/desktop-linux （那一頁沒有寫設定檔位置）
pub fn claude_config_path(config_file: &str) -> Option<PathBuf> {
    dirs::config_dir().map(|d| d.join("Claude")).filter(|d| d.is_dir()).map(|d| d.join(config_file))
}

/// 設定檔要改寫的實際位置。設定檔是符號連結時（例如用 dotfiles 管理），改寫連結指到的檔案，不把連結換成一般檔案
pub fn config_write_target(path: &Path) -> std::io::Result<PathBuf> {
    match std::fs::symlink_metadata(path) {
        Ok(m) if m.file_type().is_symlink() => std::fs::canonicalize(path),
        _ => Ok(path.to_path_buf()),
    }
}

/// 建立新檔（已存在就失敗），只有自己能讀寫：Claude Desktop 的設定檔可能含有其他 MCP server 的金鑰
pub fn create_new_private(path: &Path) -> std::io::Result<std::fs::File> {
    std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).custom_flags(libc::O_NOFOLLOW).open(path)
}

/// 寫入暫存檔（之後改名成設定檔）。上次留下的同名暫存檔先移除，確保權限是 0600
pub fn write_private(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    match std::fs::remove_file(path) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(e),
        _ => {}
    }
    let mut f = create_new_private(path)?;
    f.write_all(bytes)?;
    f.sync_all()
}

/// 要寫進其他程式設定檔的執行檔位置。有些打包方式的執行位置是暫時的，程式結束後就不存在：
/// AppImage 改用使用者的 AppImage 檔案；macOS 的隔離位置與磁碟映像（.dmg）裡不能用，請使用者先移到「應用程式」
pub fn lasting_exe(exe: &Path, zh: bool) -> Result<PathBuf, String> {
    if exe.to_string_lossy().contains("/AppTranslocation/") || on_disk_image(exe) {
        return Err(if zh {
            "這個程式正從磁碟映像（.dmg）或 macOS 的暫時位置執行，之後這個位置就不存在了。請先把 PC Cleanup 移到「應用程式」資料夾，從那裡重新開啟後再連結。"
        } else {
            "This app is running from a disk image (.dmg) or a temporary macOS location that will not exist later. Move PC Cleanup to the Applications folder, open it from there and then connect."
        }
        .into());
    }
    let Some(root) = appimage::root_of(exe) else { return Ok(exe.to_path_buf()) };
    let mounted = root.file_name().is_some_and(|n| n.to_string_lossy().starts_with(".mount_"));
    let claimed = std::env::var_os("APPIMAGE").filter(|_| mounted);
    appimage::file(claimed.as_deref(), euid(), Path::new("/proc")).ok_or_else(|| {
        if zh {
            "這個程式正從 AppImage 執行，但無法確定是哪一個 AppImage 檔案（檔案必須是自己或 root 擁有、別人不能改，而且正以一般方式掛載執行）。為了不寫進錯的路徑，沒有修改設定。如果是別人也能改這個檔案，請執行 chmod go-w <AppImage 檔案> 再試一次；其他情況請在設定檔自己填入 AppImage 檔案的完整路徑，或改用 .deb 套件。"
        } else {
            "This program is running from an AppImage, but it could not be determined which AppImage file that is (the file must be owned by you or root, not writable by others, and running mounted in the usual way). To avoid saving a wrong path, no settings were changed. If others can write to the file, run chmod go-w <AppImage file> and try again; otherwise enter the full path of the AppImage file in the settings file yourself, or use the .deb package."
        }
        .to_string()
    })
}

/// 執行檔是不是在唯讀的磁碟映像上。隔離執行（App Translocation）的位置也是唯讀掛載；安裝在一般資料夾或外接磁碟時可以寫入
#[cfg(target_os = "macos")]
fn on_disk_image(exe: &Path) -> bool {
    use std::os::unix::ffi::OsStrExt;
    let Ok(p) = std::ffi::CString::new(exe.as_os_str().as_bytes()) else { return true };
    // SAFETY：st 是全為 0 的合法初始值，由系統呼叫填入；失敗時不使用
    unsafe {
        let mut st: libc::statfs = std::mem::zeroed();
        libc::statfs(p.as_ptr(), &mut st) != 0 || st.f_flags & libc::MNT_RDONLY as u32 != 0
    }
}
#[cfg(target_os = "linux")]
fn on_disk_image(_exe: &Path) -> bool {
    false
}

/// 命令列模式：AppImage 會改目前資料夾，換回使用者執行時的那個
pub fn restore_current_dir() {
    appimage::restore_current_dir();
}

/// 從 AppImage 啟動系統上的程式時，拿掉指向 AppImage 的環境變數；其他情況不改
pub fn outside_appimage(cmd: &mut Command) {
    if let Some(root) = appimage::root() {
        appimage::without_mount(cmd, &root);
    }
}

/// 確認視窗行程另外需要的環境變數（只有從 AppImage 執行時才有）
pub fn dialog_env() -> Vec<(&'static str, std::ffi::OsString)> {
    appimage::root().map(|r| appimage::gtk_env(&r)).unwrap_or_default()
}

/// 用系統預設的程式開啟網址或檔案
pub fn open_external(target: &str) -> Result<(), String> {
    #[cfg(target_os = "linux")]
    if appimage::root().is_some() {
        return open_from_appimage(target);
    }
    tauri_plugin_opener::open_url(target, None::<&str>).map_err(|e| e.to_string())
}

/// tauri-plugin-opener 不會清掉 AppImage 的環境變數，瀏覽器會載入 AppImage 裡的舊函式庫而開不起來。
/// 用同一個套件（open）準備好的命令，清掉變數後依序嘗試
#[cfg(target_os = "linux")]
fn open_from_appimage(target: &str) -> Result<(), String> {
    use std::process::Stdio;
    for mut cmd in open::commands(target) {
        outside_appimage(&mut cmd);
        let Ok(mut child) = cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn() else { continue };
        match wait_timeout(&mut child, Duration::from_secs(3)) {
            Ok(Some(st)) if !st.success() => continue,
            Ok(Some(_)) => return Ok(()),
            // 有的啟動程式會等到瀏覽器關閉；留一個執行緒收掉它，不要變成殭屍行程
            _ => {
                std::thread::spawn(move || child.wait());
                return Ok(());
            }
        }
    }
    Err("no program could open it".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn language_comes_from_the_locale_tag() {
        for (tag, want) in [("zh_TW.UTF-8", "zh-TW"), ("zh-Hant-TW", "zh-TW"), ("zh_CN", "zh-TW"), ("en_US.UTF-8", "en"), ("C", "en"), ("", "en")] {
            assert_eq!(lang_of(tag), want, "{tag}");
        }
    }

    #[test]
    fn home_folders_are_masked() {
        let m = |s: &str| mask_homes(s, Some("/home/alice"));
        assert_eq!(m("/home/alice/.cache/x"), "~/.cache/x");
        assert_eq!(m(r#"{"p":"/home/alice","q":"/home/alice/b"}"#), r#"{"p":"~","q":"~/b"}"#);
        // 前後是其他檔名字元時不是自己的家目錄，但帳號名稱一樣要遮
        assert_eq!(m("/mnt/home/alice/x"), "/mnt/home/<user>/x");
        assert_eq!(m("/home/alice2/x /home/bob"), "/home/<other-user>/x /home/<other-user>");
        assert_eq!(m("/Users/Shared/a /Users/bob/b"), "/Users/Shared/a /Users/<other-user>/b");
        assert_eq!(m("/usr/share/x"), "/usr/share/x");
        assert_eq!(mask_homes("/root/x", None), "/root/x");
    }

    #[test]
    fn temporary_locations_are_not_written_to_other_apps_settings() {
        for bad in [
            "/private/var/folders/x/y/AppTranslocation/ABC/d/PC Cleanup.app/Contents/MacOS/pc-cleanup",
            // 沒有 APPIMAGE，或 APPIMAGE 沒有通過檢查：不寫
            "/tmp/.mount_pcXYZ/usr/bin/pc-cleanup",
            "/tmp/appimage_extracted_ab/usr/bin/pc-cleanup",
        ] {
            assert!(lasting_exe(Path::new(bad), true).is_err(), "{bad}");
        }
        let exe = std::env::current_exe().unwrap();
        assert_eq!(lasting_exe(&exe, true), Ok(exe));
    }

    #[test]
    fn config_files_are_private_and_links_are_followed() {
        let base = std::env::temp_dir().join(format!("pcc-platform-{}", std::process::id()));
        std::fs::create_dir_all(&base).unwrap();
        let tmp = base.join("a.tmp");
        std::fs::write(&tmp, "old").unwrap();
        std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o644)).unwrap();
        write_private(&tmp, b"new").unwrap();
        assert_eq!(std::fs::read(&tmp).unwrap(), b"new");
        assert_eq!(std::fs::metadata(&tmp).unwrap().permissions().mode() & 0o777, 0o600);
        assert!(create_new_private(&tmp).is_err(), "已存在時不覆寫");
        let link = base.join("link.json");
        std::os::unix::fs::symlink(&tmp, &link).unwrap();
        assert_eq!(config_write_target(&link).unwrap(), std::fs::canonicalize(&tmp).unwrap());
        assert_eq!(config_write_target(&tmp).unwrap(), tmp);
        assert!(json_file_ok(&tmp) && !json_file_ok(&base) && !json_file_ok(Path::new("/dev/zero")));
        std::fs::remove_file(&link).unwrap();
        std::fs::remove_file(&tmp).unwrap();
        std::fs::remove_dir(&base).unwrap();
    }
}
