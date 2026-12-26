//! 平台差異集中在這裡：名稱與用語、權限與語言、主控台、設定檔位置、金鑰錯誤說明。
//! 腳本執行在 scripts/、確認視窗在 confirm/、工具對應在 tools/，各自有 windows.rs 與 unix.rs；
//! 其他模組不直接寫 cfg，都透過這幾個模組。兩個平台檔案要提供同一組名稱。

#[cfg(windows)]
#[path = "windows.rs"]
mod imp;
#[cfg(any(target_os = "linux", target_os = "macos"))]
#[path = "unix.rs"]
mod imp;
// keyring 在沒有支援的平台會改用只存在記憶體的假儲存區（看起來成功、關掉就不見），所以其他平台直接不讓它編譯
#[cfg(not(any(windows, target_os = "linux", target_os = "macos")))]
compile_error!("only Windows, Linux and macOS are supported");

pub use imp::*;

/// 對金鑰儲存區做什麼時失敗（決定說明文字）
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum KeyAction {
    Save,
    Read,
    Delete,
}
