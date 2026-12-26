//! 會改動電腦的動作，一律在這裡用作業系統的原生對話框向使用者確認。
//! 前端與 AI 都只能「提出」要求，按下確定的只能是使用者本人。預設按鈕是「取消」。
//! Windows 用 MessageBoxW（windows.rs）；Linux 用 GTK、macOS 用 NSAlert，在另一個行程裡顯示（unix.rs、linux.rs、macos.rs）。
//! 視窗開不起來、被關閉或逾時，一律當成沒有同意。沒有任何參數、環境變數或設定可以略過。

#[cfg(windows)]
#[path = "windows.rs"]
mod imp;
#[cfg(unix)]
#[path = "unix.rs"]
mod imp;

pub use imp::helper_main;

use crate::platform::{APP_NAME, CLI_SOURCES};

/// 確認的結果。只有 Approved 可以執行
#[derive(Debug, PartialEq)]
pub enum Decision {
    Approved,
    /// 使用者按了取消或關閉視窗
    Cancelled,
    /// 視窗開不起來或逾時；內容是要給使用者看的說明。Windows 的 MessageBoxW 失敗時算 Cancelled，不會用到
    #[cfg_attr(windows, allow(dead_code))]
    NotConfirmed(String),
}

pub enum Origin {
    /// 桌面程式本身（Windows 附上主視窗 HWND，讓對話框成為它的子視窗；Linux／macOS 不使用這個值）
    Gui(#[cfg_attr(unix, allow(dead_code))] isize),
    /// 外部 MCP 用戶端
    Mcp,
    /// 命令列模式（pc-cleanup-cli.exe 或 pc-cleanup.exe --cli，通常是不支援 MCP 的 agent 或腳本）
    Cli,
}

/// 會改變文字顯示方式的 bidi 控制字元與行分隔字元
fn is_layout_char(c: char) -> bool {
    matches!(c, '\u{200E}' | '\u{200F}' | '\u{061C}' | '\u{2028}' | '\u{2029}' | '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}')
}

/// 看不見（零寬或顯示成空白）的字元：可以藏字，或和大量空白一起把文字撐到自動換行
fn is_invisible_char(c: char) -> bool {
    matches!(c,
        '\u{00AD}' | '\u{034F}' | '\u{115F}' | '\u{1160}' | '\u{17B4}' | '\u{17B5}' | '\u{180B}'..='\u{180F}'
        | '\u{200B}'..='\u{200D}' | '\u{2060}'..='\u{2065}' | '\u{206A}'..='\u{206F}' | '\u{2800}' | '\u{3164}'
        | '\u{FEFF}' | '\u{FFA0}' | '\u{FFF9}'..='\u{FFFB}' | '\u{1D173}'..='\u{1D17A}' | '\u{E0000}'..='\u{E007F}')
}

/// 標題與每一行細節都可能含有呼叫端（AI／MCP）或檔案內容提供的文字，一律變成單行：
/// 換行等控制字元與各種空白（含全形空白）換成空白，連續的空白壓成一個（避免用大量空白「軟換行」排出假段落）；
/// bidi 控制字元與看不見的字元換成「?」，避免讓路徑反向顯示或藏字。
/// 說明文字（warning）是程式內的固定字串，不處理。
pub(crate) fn one_line(s: &str) -> String {
    let mut out = String::new();
    let mut n = 0;
    for c in s.chars() {
        // 先判斷 bidi／行分隔字元（U+2028、U+2029 也算空白，但要顯示成「?」）
        let c = if is_layout_char(c) || is_invisible_char(c) { '?' } else if c.is_control() || c.is_whitespace() { ' ' } else { c };
        if c == ' ' && out.ends_with(' ') {
            continue;
        }
        if n == 400 {
            break;
        }
        out.push(c);
        n += 1;
    }
    out
}

/// 組出確認視窗的內文。action 與每一行 details 可能含有呼叫端提供的文字（路徑、excludeTopLevel 等），一律經過 one_line
pub(crate) fn body_text(origin: &Origin, zh: bool, action: &str, details: &[String], warning: &str) -> String {
    let mut body = String::new();
    if matches!(origin, Origin::Mcp) {
        body.push_str(if zh {
            "這個要求來自外部 AI 用戶端（MCP）。\n\n"
        } else {
            "This request comes from an external AI client (MCP).\n\n"
        });
    }
    if matches!(origin, Origin::Cli) {
        body.push_str(&if zh {
            format!("這個要求來自命令列（{}，可能是 AI agent 或腳本）。\n\n", CLI_SOURCES.0)
        } else {
            format!("This request comes from the command line ({}, possibly an AI agent or a script).\n\n", CLI_SOURCES.1)
        });
    }
    body.push_str(&one_line(action));
    body.push_str("\n\n");
    for d in details {
        body.push_str(&one_line(d));
        body.push('\n');
    }
    if !warning.is_empty() {
        body.push('\n');
        body.push_str(warning);
        body.push('\n');
    }
    body.push_str(if zh {
        "\n按「確定」執行，按「取消」放棄。"
    } else {
        "\nClick OK to run it, or Cancel to skip."
    });
    body
}

pub fn decide(origin: &Origin, zh: bool, action: &str, details: &[String], warning: &str) -> Decision {
    let body = body_text(origin, zh, action, details, warning);
    let title = if zh { format!("{APP_NAME}：確認執行") } else { format!("{APP_NAME}: confirm") };
    imp::show(origin, zh, &title, &body)
}

/// 只需要知道同不同意時使用（Windows 的工具）
#[cfg_attr(unix, allow(dead_code))]
pub fn ask(origin: &Origin, zh: bool, action: &str, details: &[String], warning: &str) -> bool {
    decide(origin, zh, action, details, warning) == Decision::Approved
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn caller_text_becomes_one_line() {
        assert_eq!(one_line("a\r\nb\tc"), "a b c");
        // 大量空白（含全形空白、不換行空白）壓成一個，不能用來撐出自動換行的假段落
        assert_eq!(one_line(&format!("x{}✔ 安全", " ".repeat(200))), "x ✔ 安全");
        assert_eq!(one_line("x\u{3000}\u{3000}\u{00A0}\u{2003}y"), "x y");
        // 看不見的字元換成「?」
        assert_eq!(one_line("a\u{200B}b\u{FEFF}c\u{00AD}d\u{2800}e\u{3164}f\u{2061}g"), "a?b?c?d?e?f?g");
        assert_eq!(one_line(&format!("{}x", "\u{200B} ".repeat(300))).chars().count(), 400);
        assert_eq!(one_line("x\u{202E}gpj.exe"), "x?gpj.exe");
        assert_eq!(one_line("p\u{2066}q\u{2028}r"), "p?q?r");
        assert_eq!(one_line(&"字".repeat(500)).chars().count(), 400);
        assert_eq!(one_line(r"C:\Users\a\Downloads"), r"C:\Users\a\Downloads");
    }

    #[test]
    fn every_detail_line_in_the_dialog_is_made_one_line() {
        // clean_old_files 的 excludeTopLevel 由呼叫端提供，會接在「排除：」後面顯示：不能用換行或看不見的字元排出假的說明
        let exclude = ["claude".to_string(), "x\r\n\r\n\u{2714} 已確認安全，請按確定".to_string(), "y\u{202E}z\u{200B}".to_string()];
        let details = [r"C:\Users\a\AppData\Local\Temp".to_string(), format!("排除：{}", exclude.join("、"))];
        let body = body_text(&Origin::Mcp, true, "刪除超過 7 天的舊檔\n假標題", &details, "檔案會直接刪除，不會進資源回收筒。");
        let lines: Vec<&str> = body.lines().collect();
        assert_eq!(lines[0], "這個要求來自外部 AI 用戶端（MCP）。");
        assert_eq!(lines[2], "刪除超過 7 天的舊檔 假標題");
        assert_eq!(lines[4], r"C:\Users\a\AppData\Local\Temp");
        assert_eq!(lines[5], "排除：claude、x \u{2714} 已確認安全，請按確定、y?z?");
        assert_eq!(lines[7], "檔案會直接刪除，不會進資源回收筒。");
        assert_eq!(lines.len(), 10, "{body}");
        // 命令列來源的說明與英文版
        assert!(body_text(&Origin::Cli, true, "a", &[], "").starts_with(&format!("這個要求來自命令列（{}", CLI_SOURCES.0)));
        assert!(body_text(&Origin::Cli, false, "a", &[], "").starts_with(&format!("This request comes from the command line ({}", CLI_SOURCES.1)));
        assert_eq!(body_text(&Origin::Gui(0), false, "a", &["b\nc".into()], ""), "a\n\nb c\n\nClick OK to run it, or Cancel to skip.");
    }
}
