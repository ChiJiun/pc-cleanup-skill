//! 工具清單與執行。桌面介面、內建 AI 聊天、MCP 與 CLI 共用同一套；各平台的工具、參數與腳本呼叫在
//! windows.rs（PowerShell 腳本）與 unix.rs（Linux／macOS 的 Python 腳本），這裡只放兩邊共用的型別與小工具。
//! 兩個平台模組都要提供：specs、run_tool、expand、is_abs_path、is_inside、same_path、string_inside_any、canonical、
//! local_path_exists、system_prompt、mcp_instructions。

#[cfg(windows)]
#[path = "windows.rs"]
mod imp;
#[cfg(unix)]
#[path = "unix.rs"]
mod imp;

pub(crate) use imp::{canonical, is_abs_path, is_inside, local_path_exists, mcp_instructions, run_tool, same_path, specs, string_inside_any, system_prompt};

use crate::confirm::Origin;
use crate::scripts::{self, RunOutput};
use crate::settings::Settings;
use imp::expand;
use serde::Serialize;
use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

#[derive(Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct ToolResult {
    pub ok: bool,
    pub cancelled: bool,
    pub exit_code: i32,
    /// output 裡以 `ERROR: ` 開頭的行數。腳本的非終止錯誤不影響結束代碼，所以 ok 是 true 時也可能大於 0
    pub error_lines: usize,
    /// 沒有完全成功時的分類（見 tools/unix.rs 的 finish_script）。只有 Linux／macOS 的腳本用結束代碼區分這些情況；
    /// 沒有值時不輸出這個欄位，所以 Windows 的輸出形狀不變
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outcome: Option<&'static str>,
    pub output: String,
    pub data: Value,
}

pub struct Core {
    pub session: Mutex<Option<PathBuf>>,
    pub settings: Mutex<Settings>,
}

impl Core {
    pub fn new() -> Self {
        Core { session: Mutex::new(None), settings: Mutex::new(crate::settings::load()) }
    }
    pub fn lang(&self) -> String {
        self.settings.lock().map(|s| s.lang.clone()).unwrap_or_else(|_| "en".into())
    }
}

pub fn sessions_root() -> PathBuf {
    // 測試用：可用環境變數改到暫存資料夾，避免寫進使用者的 PCCleanup
    if let Some(p) = std::env::var_os("PCC_SESSIONS_ROOT").map(PathBuf::from).filter(|p| p.is_absolute()) {
        return p;
    }
    dirs::home_dir().unwrap_or_else(|| PathBuf::from(".")).join("PCCleanup")
}

pub struct ToolSpec {
    pub name: &'static str,
    pub zh: &'static str,
    pub en: &'static str,
    pub schema: Value,
}

impl ToolSpec {
    pub fn description(&self, lang: &str) -> &'static str {
        if lang == "en" { self.en } else { self.zh }
    }
}

fn obj(props: Value, required: &[&str]) -> Value {
    json!({ "type": "object", "properties": props, "required": required, "additionalProperties": false })
}

// ---- 參數 ----

fn arg_s(a: &Value, k: &str) -> Option<String> {
    a.get(k).and_then(|v| v.as_str()).map(expand).filter(|x| !x.is_empty())
}
fn arg_raw(a: &Value, k: &str) -> Option<String> {
    a.get(k).and_then(|v| v.as_str()).map(|x| x.trim().to_string()).filter(|x| !x.is_empty())
}
fn arg_i(a: &Value, k: &str) -> Option<i64> {
    a.get(k).and_then(|v| v.as_i64().or_else(|| v.as_str().and_then(|s| s.trim().parse().ok())))
}
fn arg_b(a: &Value, k: &str) -> bool {
    a.get(k).and_then(|v| v.as_bool().or_else(|| v.as_str().map(|s| s.eq_ignore_ascii_case("true")))).unwrap_or(false)
}
fn arg_arr(a: &Value, k: &str) -> Vec<String> {
    match a.get(k) {
        Some(Value::Array(v)) => v.iter().filter_map(|x| x.as_str()).map(|x| x.trim().to_string()).filter(|x| !x.is_empty()).collect(),
        Some(Value::String(s)) => s.split(',').map(|x| x.trim().to_string()).filter(|x| !x.is_empty()).collect(),
        _ => vec![],
    }
}

/// 清單太長時只列前幾項，其餘以「等 N 項」表示
fn short_list(items: &[String], zh: bool) -> String {
    const MAX: usize = 8;
    let mut s = items.iter().take(MAX).cloned().collect::<Vec<_>>().join(if zh { "、" } else { ", " });
    if items.len() > MAX {
        s.push_str(&msg(zh, &format!(" 等 {} 項", items.len()), &format!(" and {} more", items.len() - MAX)));
    }
    s
}

fn read_json(p: &Path) -> Value {
    std::fs::read_to_string(p)
        .ok()
        .and_then(|t| serde_json::from_str(t.trim_start_matches('\u{feff}')).ok())
        .unwrap_or(Value::Null)
}

fn msg(zh: bool, z: &str, e: &str) -> String {
    if zh { z.to_string() } else { e.to_string() }
}

fn finish(out: RunOutput, data: Value) -> ToolResult {
    ToolResult { ok: out.exit_code == 0, cancelled: false, exit_code: out.exit_code, error_lines: scripts::count_error_lines(&out.output), outcome: None, output: out.output, data }
}

fn cancelled(zh: bool) -> ToolResult {
    ToolResult {
        ok: false,
        cancelled: true,
        exit_code: -1,
        error_lines: 0,
        outcome: None,
        output: msg(zh, "使用者在確認視窗按了取消，沒有執行。", "The user clicked Cancel in the confirmation dialog; nothing was done."),
        data: Value::Null,
    }
}

/// 目前的工作階段；資料夾裡有 baseline.json 才算
fn current_session(core: &Core) -> Result<Option<PathBuf>, String> {
    Ok(core.session.lock().map_err(|e| e.to_string())?.clone().filter(|s| s.join("baseline.json").is_file()))
}
