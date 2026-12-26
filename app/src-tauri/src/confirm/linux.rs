//! Linux 的確認視窗：GTK 3 的 MessageDialog（Tauri 在 Linux 本來就需要 GTK 3）。
//! 這個檔案只用 gtk 與 libc，tests/confirm_dialog.rs 會直接引入它來檢查按鈕與文字。

use gtk::prelude::*;
use gtk::{ButtonsType, DialogFlags, MessageDialog, MessageType, ResponseType};
use std::os::unix::fs::{FileTypeExt, MetadataExt};
use std::path::Path;

/// 建立視窗（還沒顯示）。文字用一般文字屬性設定，不解讀 markup
pub fn build(title: &str, body: &str, ok: &str, cancel: &str) -> Result<MessageDialog, String> {
    gtk::init().map_err(|e| e.to_string())?;
    let d = MessageDialog::new(None::<&gtk::Window>, DialogFlags::MODAL, MessageType::Warning, ButtonsType::None, "");
    d.set_use_markup(false);
    d.set_text(Some(body));
    d.set_title(title);
    let cancel = d.add_button(cancel, ResponseType::Cancel);
    d.add_button(ok, ResponseType::Ok);
    d.set_default_response(ResponseType::Cancel);
    cancel.grab_focus();
    d.set_keep_above(true);
    d.set_skip_taskbar_hint(false);
    d.set_urgency_hint(true);
    d.set_position(gtk::WindowPosition::Center);
    Ok(d)
}

/// 顯示並等使用者回應。按 Enter、Esc 或關閉視窗都不是同意；只有按「確定」才回傳 true
pub fn answer(d: &MessageDialog) -> bool {
    d.run() == ResponseType::Ok
}

pub fn ask(title: &str, body: &str, ok: &str, cancel: &str) -> Result<bool, String> {
    Ok(answer(&build(title, body, ok, cancel)?))
}

/// MCP 用戶端沒有把 DISPLAY、WAYLAND_DISPLAY 傳進來時，找目前使用者自己的圖形工作階段。
/// 只看固定位置、只接受自己擁有的 socket；找不到就不補，視窗會開不起來，動作就不執行。
pub fn session_env() -> Vec<(&'static str, String)> {
    if ["DISPLAY", "WAYLAND_DISPLAY"].iter().any(|k| std::env::var_os(k).is_some_and(|v| !v.is_empty())) {
        return vec![];
    }
    // SAFETY：沒有參數的查詢函式
    let uid = unsafe { libc::geteuid() };
    let runtime = format!("/run/user/{uid}");
    let own = |p: &Path, uid_ok: &dyn Fn(u32) -> bool| std::fs::symlink_metadata(p).ok().filter(|m| uid_ok(m.uid()));
    if own(Path::new(&runtime), &|u| u == uid).is_none_or(|m| !m.is_dir() || m.mode() & 0o077 != 0) {
        return vec![];
    }
    let mut env = vec![("XDG_RUNTIME_DIR", runtime.clone())];
    for name in ["wayland-0", "wayland-1"] {
        if own(&Path::new(&runtime).join(name), &|u| u == uid).is_some_and(|m| m.file_type().is_socket()) {
            env.push(("WAYLAND_DISPLAY", name.to_string()));
            return env;
        }
    }
    // X11 的 socket 屬於啟動 X server 的帳號（root 或自己）
    for n in 0..=1 {
        if own(Path::new(&format!("/tmp/.X11-unix/X{n}")), &|u| u == uid || u == 0).is_some_and(|m| m.file_type().is_socket()) {
            env.push(("DISPLAY", format!(":{n}")));
            return env;
        }
    }
    vec![]
}
