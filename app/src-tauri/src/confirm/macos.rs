//! macOS 的確認視窗：NSAlert。這個檔案只用 objc2，tests/confirm_dialog.rs 會直接引入它來檢查按鈕與文字。

use objc2::MainThreadMarker;
use objc2::rc::Retained;
use objc2_app_kit::{NSAlert, NSAlertSecondButtonReturn, NSAlertStyle, NSApplication, NSApplicationActivationPolicy, NSModalPanelWindowLevel};
use objc2_foundation::NSString;

#[link(name = "CoreGraphics", kind = "framework")]
unsafe extern "C" {
    fn CGSessionCopyCurrentDictionary() -> *const std::ffi::c_void;
}

/// 目前的行程是否在圖形登入工作階段裡（例如只用 SSH 登入時就不是）
fn has_gui_session() -> bool {
    // SAFETY：沒有參數；回傳的字典只檢查是不是 null。沒有釋放它，行程馬上就會結束
    unsafe { !CGSessionCopyCurrentDictionary().is_null() }
}

/// 建立視窗（還沒顯示）。NSAlert 的文字是純文字，不解讀 markup
pub fn build(title: &str, body: &str, ok: &str, cancel: &str) -> Result<Retained<NSAlert>, String> {
    let mtm = MainThreadMarker::new().ok_or("not on the main thread")?;
    let alert = NSAlert::new(mtm);
    alert.setAlertStyle(NSAlertStyle::Critical);
    alert.setMessageText(&NSString::from_str(title));
    alert.setInformativeText(&NSString::from_str(body));
    // 第一個按鈕是「取消」，並且明確指定 Return；「確定」不能有任何快速鍵
    let c = alert.addButtonWithTitle(&NSString::from_str(cancel));
    let o = alert.addButtonWithTitle(&NSString::from_str(ok));
    c.setKeyEquivalent(&NSString::from_str("\r"));
    o.setKeyEquivalent(&NSString::from_str(""));
    let w = alert.window();
    w.setInitialFirstResponder(Some(&c));
    w.setLevel(NSModalPanelWindowLevel);
    Ok(alert)
}

/// 顯示並等使用者回應。只有按第二個按鈕（確定）才回傳 true；其他任何回傳值都不是同意
pub fn answer(alert: &NSAlert) -> bool {
    alert.runModal() == NSAlertSecondButtonReturn
}

pub fn ask(title: &str, body: &str, ok: &str, cancel: &str) -> Result<bool, String> {
    if !has_gui_session() {
        return Err("no graphical login session".into());
    }
    let mtm = MainThreadMarker::new().ok_or("not on the main thread")?;
    let app = NSApplication::sharedApplication(mtm);
    // 不在 Dock 顯示第二個圖示
    app.setActivationPolicy(NSApplicationActivationPolicy::Accessory);
    let alert = build(title, body, ok, cancel)?;
    // 要讓視窗出現在最前面；macOS 14 以後改用 activate()，但它不保證把背景程式帶到前景
    #[allow(deprecated)]
    app.activateIgnoringOtherApps(true);
    Ok(answer(&alert))
}

/// 只有 Linux 需要補圖形環境的變數
pub fn session_env() -> Vec<(&'static str, String)> {
    vec![]
}
