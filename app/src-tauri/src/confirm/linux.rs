//! Linux 的確認視窗：GTK 3 的 MessageDialog（Tauri 在 Linux 本來就需要 GTK 3）。
//! 這個檔案只用 gtk 與 libc，tests/confirm_dialog.rs 會直接引入它來檢查按鈕與文字。

use gtk::gio::{BusType, Cancellable, DBusCallFlags, DBusConnection, bus_get_sync};
use gtk::glib::variant::{ObjectPath, ToVariant, Variant};
use gtk::prelude::*;
use gtk::{ButtonsType, DialogFlags, MessageDialog, MessageType, ResponseType};
use std::os::unix::fs::{FileTypeExt, MetadataExt};
use std::path::Path;
use std::time::Duration;

/// 視窗出現後，「確定」要過這段時間才能按：連續出現兩個視窗時，連點不會誤按第二個
const OK_DELAY: Duration = Duration::from_secs(1);

/// 建立視窗（還沒顯示）。文字用一般文字屬性設定，不解讀 markup
pub fn build(title: &str, body: &str, ok: &str, cancel: &str) -> Result<MessageDialog, String> {
    gtk::init().map_err(|e| e.to_string())?;
    let d = MessageDialog::new(None::<&gtk::Window>, DialogFlags::MODAL, MessageType::Warning, ButtonsType::None, "");
    d.set_use_markup(false);
    d.set_text(Some(body));
    // 很長的路徑沒有空白，只在單字間斷行會把視窗撐出螢幕；必要時在字元間斷行
    if let Ok(area) = d.message_area().downcast::<gtk::Container>() {
        for l in area.children().into_iter().filter_map(|w| w.downcast::<gtk::Label>().ok()) {
            l.set_line_wrap(true);
            l.set_line_wrap_mode(gtk::pango::WrapMode::WordChar);
            l.set_max_width_chars(80);
        }
    }
    d.set_title(title);
    let cancel = d.add_button(cancel, ResponseType::Cancel);
    d.add_button(ok, ResponseType::Ok).set_sensitive(false);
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
    let shown = d.clone();
    gtk::glib::timeout_add_local_once(OK_DELAY, move || shown.set_response_sensitive(ResponseType::Ok, true));
    d.run() == ResponseType::Ok
}

pub fn ask(title: &str, body: &str, ok: &str, cancel: &str) -> Result<bool, String> {
    Ok(answer(&build(title, body, ok, cancel)?))
}

/// MCP 用戶端沒有把 DISPLAY、WAYLAND_DISPLAY 傳進來時，找目前使用者自己的圖形工作階段。
/// 只看固定位置、只接受自己的工作階段；找不到就不補，視窗會開不起來，動作就不執行。
/// 已知限制：X11 不另外尋找 XAUTHORITY，登入管理員把它放在 ~/.Xauthority 以外的位置時視窗會開不起來（動作不執行）。
pub fn session_env() -> Vec<(&'static str, String)> {
    if ["DISPLAY", "WAYLAND_DISPLAY"].iter().any(|k| std::env::var_os(k).is_some_and(|v| !v.is_empty())) {
        return vec![];
    }
    // SAFETY：沒有參數的查詢函式
    let uid = unsafe { libc::geteuid() };
    find_session(uid, Path::new(&format!("/run/user/{uid}")), Path::new("/tmp/.X11-unix"), &|| own_x11_displays(uid))
}

/// session_env 的內容；位置與 logind 的查詢由參數傳入，方便測試
pub fn find_session(uid: u32, runtime: &Path, x11: &Path, own_displays: &dyn Fn() -> Vec<String>) -> Vec<(&'static str, String)> {
    let info = |p: &Path| std::fs::symlink_metadata(p).ok();
    if info(runtime).is_none_or(|m| m.uid() != uid || !m.is_dir() || m.mode() & 0o077 != 0) {
        return vec![];
    }
    let mut env = vec![("XDG_RUNTIME_DIR", runtime.to_string_lossy().into_owned())];
    for name in ["wayland-0", "wayland-1"] {
        if info(&runtime.join(name)).is_some_and(|m| m.uid() == uid && m.file_type().is_socket()) {
            env.push(("WAYLAND_DISPLAY", name.to_string()));
            return env;
        }
    }
    let mut logind = None;
    for n in 0..=1 {
        let Some(m) = info(&x11.join(format!("X{n}"))).filter(|m| m.file_type().is_socket()) else { continue };
        let display = format!(":{n}");
        if x11_is_own(m.uid(), uid, || logind.get_or_insert_with(own_displays).contains(&display)) {
            env.push(("DISPLAY", display));
            return env;
        }
    }
    vec![]
}

/// X11 的 socket 屬於啟動 X server 的帳號。自己擁有的可以直接用；LightDM、SDDM 等由 root 啟動 X server，
/// 這時 socket 看不出是誰的桌面（可能是另一個登入者的），要 logind 說那個 display 是自己的工作階段才用
pub fn x11_is_own(owner: u32, uid: u32, logind_says_own: impl FnOnce() -> bool) -> bool {
    owner == uid || owner == 0 && logind_says_own()
}

/// 問 logind（系統匯流排）：這個使用者在本機登入的 X11 工作階段用了哪些 display（例如 ":0"）。問不到就是空的。
/// 介面說明：https://www.freedesktop.org/software/systemd/man/latest/org.freedesktop.login1.html
fn own_x11_displays(uid: u32) -> Vec<String> {
    const LOGIN1: &str = "org.freedesktop.login1";
    fn call(bus: &DBusConnection, path: &str, interface: &str, method: &str, args: Variant) -> Option<Variant> {
        bus.call_sync(Some(LOGIN1), path, interface, method, Some(&args), None, DBusCallFlags::NO_AUTO_START, 2000, None::<&Cancellable>).ok()
    }
    let Ok(bus) = bus_get_sync(BusType::System, None::<&Cancellable>) else { return vec![] };
    let get = |path: &str, interface: &str, name: &str| -> Option<Variant> { call(&bus, path, "org.freedesktop.DBus.Properties", "Get", (interface, name).to_variant())?.child_value(0).as_variant() };
    let Some(sessions) = call(&bus, "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "ListSessions", ().to_variant()) else { return vec![] };
    let mut found = vec![];
    // a(susso)：工作階段代號、uid、使用者名稱、seat、物件路徑
    for s in sessions.child_value(0).iter().filter(|s| s.child_value(1).get::<u32>() == Some(uid)) {
        let Some(path) = s.child_value(4).get::<ObjectPath>() else { continue };
        let prop = |name: &str| get(path.as_str(), "org.freedesktop.login1.Session", name);
        let text = |name: &str| prop(name).and_then(|v| v.get::<String>());
        if text("Type").as_deref() == Some("x11") && prop("Remote").and_then(|v| v.get::<bool>()) == Some(false) {
            found.extend(text("Display").filter(|d| !d.is_empty()));
        }
    }
    found
}
