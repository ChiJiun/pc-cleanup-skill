//! 內嵌 skill 的腳本並執行。Windows 用 PowerShell 腳本（windows.rs），Linux／macOS 用 Python 腳本（unix.rs，
//! 需要的 Python 由 python.rs 尋找）。兩個平台模組都提供 ensure_extracted、scripts_dir 與 run。

#[cfg(windows)]
#[path = "windows.rs"]
mod imp;
#[cfg(unix)]
#[path = "unix.rs"]
mod imp;
#[cfg(unix)]
pub mod python;

pub use imp::*;

/// 執行腳本需要的 Python 有沒有找到（給畫面顯示安裝說明用）
#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PythonStatus {
    pub found: bool,
    pub path: Option<String>,
    pub version: Option<String>,
}

pub struct RunOutput {
    pub exit_code: i32,
    pub output: String,
}

/// 錯誤記錄在 output 裡的行首標記（build_command 與 run 加上），count_error_lines 依它計數
const ERROR_PREFIX: &str = "ERROR: ";

/// output 裡有幾行是用 ERROR_PREFIX 標記的錯誤。只看行首，一般輸出中間含「ERROR」字樣的行不算；
/// 一筆錯誤的訊息有多行時只有第一行有標記，算一筆。
/// 限制：標記和一般輸出混在同一份文字裡，腳本自己印出以「ERROR: 」開頭的行會被一起算進去
///（目前內嵌的腳本自己沒有這種輸出，只有 log_action 會照印呼叫端給的文字）。
/// 腳本自己攔下或隱藏的錯誤（try/catch、-ErrorAction SilentlyContinue）不在 output 裡，算不到。
pub fn count_error_lines(output: &str) -> usize {
    // 訊息是空白、又在輸出最後時，run 的 trim_end 會去掉標記結尾的空白，只剩「ERROR:」
    output.lines().filter(|l| l.starts_with(ERROR_PREFIX) || *l == ERROR_PREFIX.trim_end()).count()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn error_lines_are_counted_by_the_wrapper_prefix() {
        assert_eq!(count_error_lines(""), 0);
        assert_eq!(count_error_lines("Plan: x.csv\n  Images    2"), 0);
        // 一般輸出剛好含 ERROR 字樣、但不是行首的標記
        assert_eq!(count_error_lines("0 ERROR: found\n  ERROR: indented\nERRORS: 3\nERROR 5\nerror: lower case\nERROR:no space"), 0);
        // 多筆錯誤夾在一般輸出之間；一筆錯誤的訊息有多行時算一筆
        assert_eq!(count_error_lines("ERROR: first\nok line\nERROR: second\n  detail of second\nERROR: "), 3);
        // 空白訊息在最後一行，結尾空白被 trim_end 去掉
        assert_eq!(count_error_lines("ok\nERROR:"), 1);
    }
}
