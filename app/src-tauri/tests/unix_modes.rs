//! Linux／macOS 的整合測試：實際啟動命令列與 MCP 模式，用假的家目錄跑完「掃描 → 試跑 → 要求執行」。
//! 要求執行時沒有人按「確定」，所以檔案必須原封不動。
#![cfg(unix)]

use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

const EXE: &str = env!("CARGO_BIN_EXE_pc-cleanup");
const CLI_EXE: &str = env!("CARGO_BIN_EXE_pc-cleanup-cli");

/// 假的家目錄；結束時移除（只移除自己建立的這個）
struct Home(PathBuf);
impl Home {
    fn new(name: &str) -> Self {
        let p = std::fs::canonicalize(std::env::temp_dir()).unwrap().join(format!("pcc-{name}-{}", std::process::id()));
        std::fs::create_dir(&p).unwrap();
        for d in [".cache/pip/http", "Library/Caches/pip/http"] {
            std::fs::create_dir_all(p.join(d)).unwrap();
            std::fs::write(p.join(d).join("a"), vec![b'x'; 300_000]).unwrap();
        }
        Home(p)
    }
    fn cached_files(&self) -> Vec<bool> {
        [".cache/pip/http/a", "Library/Caches/pip/http/a"].iter().map(|f| self.0.join(f).is_file()).collect()
    }
    fn command(&self, exe: &str) -> Command {
        let mut c = Command::new(exe);
        c.env("HOME", &self.0).env_remove("PCC_SESSIONS_ROOT");
        for (k, _) in std::env::vars_os() {
            if ["XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "PIP_CACHE_DIR"].iter().any(|x| k == *x) {
                c.env_remove(k);
            }
        }
        c
    }
    fn cli(&self, args: &[&str]) -> (Value, i32) {
        let out = self.command(CLI_EXE).args(args).args(["--lang", "en"]).stdin(Stdio::null()).output().unwrap();
        let text = String::from_utf8(out.stdout).unwrap();
        (serde_json::from_str(&text).unwrap_or_else(|e| panic!("CLI stdout is not JSON ({e}): {text}")), out.status.code().unwrap())
    }
    /// 掃描，回傳工作階段資料夾與 pip 快取的路徑
    fn scan(&self) -> (String, String) {
        let (v, code) = self.cli(&["scan_cleanup_targets"]);
        assert_eq!(code, 0, "{v}");
        let session = v["sessionDir"].as_str().unwrap().to_string();
        assert!(Path::new(&session).starts_with(&self.0), "{session}");
        let t = v["data"]["targets"].as_array().unwrap().iter().find(|t| t["Path"].as_str().is_some_and(|p| p.ends_with("/pip")) && t["Exists"] != false).unwrap_or_else(|| panic!("{v}"));
        assert_eq!(t["Action"], "clear-folder", "{t}");
        (session, t["Path"].as_str().unwrap().to_string())
    }
}
impl Drop for Home {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// 結束 parent 開出來的確認視窗行程（只找它自己的子行程）。parent 先結束時直接回傳
fn end_dialog_of(parent: &mut Child) {
    let start = Instant::now();
    while parent.try_wait().unwrap().is_none() {
        assert!(start.elapsed() < Duration::from_secs(120), "no dialog process appeared");
        let ppid = parent.id().to_string();
        let found = Command::new("pgrep").args(["-P", &ppid, "-f", "--", "--confirm-dialog"]).output().unwrap();
        if let Some(pid) = String::from_utf8_lossy(&found.stdout).lines().next() {
            assert!(Command::new("kill").args(["-KILL", pid]).status().unwrap().success());
            return;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

#[test]
fn cli_scans_dry_runs_and_never_deletes_without_a_click() {
    let home = Home::new("cli");
    let (session, path) = home.scan();
    let args = |apply: bool| json!({ "path": path, "apply": apply }).to_string();

    // 試跑：成功，什麼都沒刪
    let (v, code) = home.cli(&["clear_folder", "--session", &session, "--json", &args(false)]);
    assert_eq!((code, &v["ok"]), (0, &json!(true)), "{v}");
    assert_eq!(home.cached_files(), [true, true]);

    // 要求執行，但視窗行程被結束（沒有圖形環境時視窗開不起來，結果相同）
    let mut child = home.command(CLI_EXE).args(["clear_folder", "--session", &session, "--json", &args(true), "--lang", "en"]).stdin(Stdio::null()).stdout(Stdio::piped()).spawn().unwrap();
    end_dialog_of(&mut child);
    let out = child.wait_with_output().unwrap();
    let v: Value = serde_json::from_slice(&out.stdout).unwrap();
    assert_eq!((out.status.code(), &v["ok"], &v["cancelled"], &v["outcome"]), (Some(3), &json!(false), &json!(true), &json!("not-confirmed")), "{v}");
    assert_eq!(home.cached_files(), [true, true]);

    // 沒有圖形環境：直接拒絕，並說明原因
    #[cfg(target_os = "linux")]
    for (tool, extra) in [("clear_folder", json!({})), ("clean_old_files", json!({ "olderThanDays": 1 }))] {
        let mut a = extra.clone();
        a["path"] = json!(path);
        a["apply"] = json!(true);
        let out = home.command(CLI_EXE).args([tool, "--session", &session, "--json", &a.to_string(), "--lang", "en"]).env_remove("DISPLAY").env_remove("WAYLAND_DISPLAY").stdin(Stdio::null()).output().unwrap();
        let v: Value = serde_json::from_slice(&out.stdout).unwrap();
        assert_eq!((out.status.code(), &v["outcome"]), (Some(3), &json!("not-confirmed")), "{v}");
        assert!(v["output"].as_str().unwrap().contains("could not be shown"), "{v}");
        assert_eq!(home.cached_files(), [true, true]);
    }

    // 移到垃圾桶也一樣：沒有人按「確定」就不搬
    let big = home.0.join("Downloads/big.iso");
    std::fs::create_dir_all(big.parent().unwrap()).unwrap();
    std::fs::write(&big, "x").unwrap();
    std::fs::write(Path::new(&session).join("large-items.json"), json!({ "largeFiles": [{ "Path": big, "Bytes": 1 }] }).to_string()).unwrap();
    let args = |apply: bool| json!({ "path": big, "apply": apply }).to_string();
    let (v, code) = home.cli(&["move_to_trash", "--session", &session, "--json", &args(false)]);
    assert_eq!((code, &v["ok"]), (0, &json!(true)), "{v}");
    let mut child = home.command(CLI_EXE).args(["move_to_trash", "--session", &session, "--json", &args(true), "--lang", "en"]).stdin(Stdio::null()).stdout(Stdio::piped()).spawn().unwrap();
    end_dialog_of(&mut child);
    let out = child.wait_with_output().unwrap();
    let v: Value = serde_json::from_slice(&out.stdout).unwrap();
    assert_eq!((out.status.code(), &v["ok"], &v["outcome"]), (Some(3), &json!(false), &json!("not-confirmed")), "{v}");
    assert!(big.is_file());
    for trash in [".local/share/Trash/files", ".Trash"] {
        assert!(!home.0.join(trash).join("big.iso").exists());
    }

    // 報告用同一個工作階段產生
    let (v, code) = home.cli(&["build_report", "--session", &session]);
    assert_eq!(code, 0, "{v}");
    assert!(Path::new(v["data"]["reportPath"].as_str().unwrap()).is_file(), "{v}");

    // 不在清單裡的路徑、Windows 才有的工具與參數：都不會走到確認
    let (v, code) = home.cli(&["clear_folder", "--session", &session, "--json", &json!({ "path": home.0, "apply": true }).to_string()]);
    assert_eq!((code, &v["ok"]), (1, &json!(false)), "{v}");
    let (v, code) = home.cli(&["organize_plan"]);
    assert_eq!((code, &v["ok"]), (2, &json!(false)), "{v}");
    let (v, code) = home.cli(&["clean_old_files", "--session", &session, "--json", &json!({ "path": path, "recycle": true, "apply": true }).to_string()]);
    assert_eq!((code, &v["ok"]), (1, &json!(false)), "{v}");
    assert_eq!(home.cached_files(), [true, true]);
}

#[test]
fn mcp_refuses_when_the_dialog_is_ended() {
    let home = Home::new("mcp");
    let mut child = home.command(EXE).args(["--mcp", "--lang", "en"]).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let mut lines = BufReader::new(child.stdout.take().unwrap()).lines();
    let mut send = |id: i64, method: &str, params: Value| writeln!(stdin, "{}", json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params })).unwrap();
    let mut recv = |id: i64| -> Value {
        let v: Value = serde_json::from_str(&lines.next().unwrap().unwrap()).unwrap();
        assert_eq!(v["id"], id, "{v}");
        v
    };
    send(1, "initialize", json!({ "protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": { "name": "test", "version": "0" } }));
    recv(1);
    send(2, "tools/list", json!({}));
    let r = recv(2);
    let tools = r["result"]["tools"].as_array().unwrap();
    assert_eq!(tools.len(), 15);
    assert!(!tools.iter().any(|t| t["name"].as_str().unwrap().starts_with("organize")));
    send(3, "tools/call", json!({ "name": "organize_plan", "arguments": {} }));
    assert_eq!(recv(3)["error"]["code"], -32602);
    send(4, "tools/call", json!({ "name": "scan_cleanup_targets", "arguments": {} }));
    let r = recv(4);
    assert_eq!(r["result"]["isError"], false, "{r}");

    let path = if cfg!(target_os = "macos") { "~/Library/Caches/pip" } else { "~/.cache/pip" };
    send(5, "tools/call", json!({ "name": "clear_folder", "arguments": { "path": path } }));
    let r = recv(5);
    assert_eq!(r["result"]["isError"], false, "{r}");
    send(6, "tools/call", json!({ "name": "clear_folder", "arguments": { "path": path, "apply": true } }));
    // 沒有圖形環境時視窗行程一開就結束，找不到它也沒關係
    let ends = Instant::now();
    let pid = child.id().to_string();
    while ends.elapsed() < Duration::from_secs(20) {
        let found = Command::new("pgrep").args(["-P", &pid, "-f", "--", "--confirm-dialog"]).output().unwrap();
        if let Some(p) = String::from_utf8_lossy(&found.stdout).lines().next() {
            let _ = Command::new("kill").args(["-KILL", p]).status();
            break;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    let r = recv(6);
    assert_eq!((&r["result"]["isError"], &r["result"]["_meta"]["outcome"]), (&json!(true), &json!("not-confirmed")), "{r}");
    assert_eq!(home.cached_files(), [true, true]);
    drop(stdin);
    assert!(child.wait().unwrap().success());
}
