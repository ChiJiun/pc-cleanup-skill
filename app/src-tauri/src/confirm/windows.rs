//! Windows 的確認視窗：MessageBoxW。

use super::{Decision, Origin};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    IDOK, MB_DEFBUTTON2, MB_ICONWARNING, MB_OKCANCEL, MB_SETFOREGROUND, MB_TOPMOST, MessageBoxW,
};

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

pub fn show(origin: &Origin, _zh: bool, title: &str, body: &str) -> Decision {
    let hwnd = match origin {
        Origin::Gui(h) => *h as *mut core::ffi::c_void,
        Origin::Mcp | Origin::Cli => std::ptr::null_mut(),
    };
    let (b, t) = (wide(body), wide(title));
    let style = MB_OKCANCEL | MB_ICONWARNING | MB_DEFBUTTON2 | MB_TOPMOST | MB_SETFOREGROUND;
    // SAFETY：兩個字串都以 0 結尾，並在呼叫期間保持存活
    let r = unsafe { MessageBoxW(hwnd, b.as_ptr(), t.as_ptr(), style) };
    if r == IDOK { Decision::Approved } else { Decision::Cancelled }
}

/// 只有 Linux／macOS 用另一個行程顯示視窗（見 unix.rs）
pub fn helper_main(_args: &[String]) -> Option<i32> {
    None
}
