//! Linux／macOS 的確認視窗：用同一個執行檔再開一個行程（隱藏參數 --confirm-dialog）顯示原生視窗。
//!
//! 為什麼要另一個行程：GTK 與 AppKit 的視窗只能在行程的主執行緒操作，而 MCP 的主執行緒在讀 stdin、
//! 桌面版的主執行緒在跑 Tauri；分開之後三種模式用同一段程式，視窗當掉也不會影響本程式。
//!
//! 只有「結束代碼 0，而且 stdout 剛好是這次的亂數」才算同意。視窗開不起來、當掉、被關閉、被結束、逾時、
//! 印出其他內容，都是沒有同意。啟動的是自己這個執行檔（Linux 用 /proc/self/exe），不經 PATH 尋找任何外部程式。
//! 直接執行 --confirm-dialog 只會把呼叫端自己給的亂數印回去，不會執行任何動作。

use super::{Decision, Origin};
use crate::platform::wait_timeout;
use serde::{Deserialize, Serialize};
use std::io::{Read, Write};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

#[cfg(target_os = "linux")]
#[path = "linux.rs"]
mod dialog;
#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod dialog;

const HELPER_FLAG: &str = "--confirm-dialog";

/// 沒有人回應時的等待時間；到時視窗自動關閉，當成沒有同意
const TIMEOUT: Duration = Duration::from_secs(300);
/// 視窗行程應該自己在 TIMEOUT 結束；超過這段時間還在就強制結束它
const GRACE: Duration = Duration::from_secs(10);
/// 視窗內容（JSON）的上限
const MAX_REQUEST: u64 = 256 * 1024;

const EXIT_APPROVED: i32 = 0;
const EXIT_CANCELLED: i32 = 10;
const EXIT_UNAVAILABLE: i32 = 11;
const EXIT_TIMEOUT: i32 = 12;

/// 視窗行程保留的環境變數：只有連上圖形環境與決定語言、縮放需要的。
/// 其他的一律不帶（LD_PRELOAD、GTK_MODULES、GTK_PATH、GTK_THEME、DYLD_* 等可以載入程式碼或改變視窗外觀）
const KEEP_ENV: [&str; 17] = [
    "HOME", "USER", "LOGNAME", "LANG", "LANGUAGE", "LC_ALL", "LC_CTYPE", "LC_MESSAGES", "DISPLAY", "WAYLAND_DISPLAY", "XAUTHORITY", "XDG_RUNTIME_DIR", "XDG_CURRENT_DESKTOP",
    "DBUS_SESSION_BUS_ADDRESS", "GDK_SCALE", "GDK_DPI_SCALE", "__CF_USER_TEXT_ENCODING",
];

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Request {
    nonce: String,
    title: String,
    body: String,
    ok: String,
    cancel: String,
    timeout_seconds: u64,
}

fn self_exe() -> Result<PathBuf, String> {
    // Linux：/proc/self/exe 一定是目前這個執行檔，就算磁碟上的檔案已經被更新或換掉
    if cfg!(target_os = "linux") { Ok("/proc/self/exe".into()) } else { std::env::current_exe().map_err(|e| e.to_string()) }
}

fn random_nonce() -> Result<String, String> {
    let mut b = [0u8; 24];
    getrandom::fill(&mut b).map_err(|e| e.to_string())?;
    Ok(b.iter().map(|x| format!("{x:02x}")).collect())
}

/// 環境變數只留 KEEP_ENV 的視窗行程（還沒加上參數）
fn clean_command(exe: &Path) -> Command {
    let mut cmd = Command::new(exe);
    cmd.env_clear().current_dir("/").stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
    for k in KEEP_ENV {
        if let Some(v) = std::env::var_os(k) {
            cmd.env(k, v);
        }
    }
    // AppImage 的 GTK 變數不沿用繼承來的值，由自己的掛載點推算
    cmd.envs(crate::platform::dialog_env());
    cmd
}

/// 視窗行程的結束代碼與輸出代表什麼。只有代碼是「同意」而且印出的就是這次的亂數，才算同意
fn judge(code: Option<i32>, out: &str, nonce: &str) -> Result<i32, String> {
    match code {
        Some(EXIT_APPROVED) if !nonce.is_empty() && out == nonce => Ok(EXIT_APPROVED),
        Some(EXIT_APPROVED) => Err("unexpected answer from the dialog process".into()),
        Some(c) => Ok(c),
        None => Err("the dialog process was terminated".into()),
    }
}

/// 顯示視窗並等回應。Err 是技術原因（給說明文字用）
fn ask_helper(origin: &Origin, req: &Request) -> Result<i32, String> {
    let mut cmd = clean_command(&self_exe()?);
    cmd.arg0("pc-cleanup").arg(HELPER_FLAG);
    // MCP 用戶端啟動 server 時通常只給少數環境變數，沒有 DISPLAY；這時改找使用者自己的圖形工作階段
    if matches!(origin, Origin::Mcp) {
        cmd.envs(dialog::session_env());
    }
    let mut child = cmd.spawn().map_err(|e| e.to_string())?;
    let sent = child.stdin.take().ok_or("stdin").and_then(|mut i| serde_json::to_writer(&mut i, req).map_err(|_| "stdin"));
    if sent.is_err() {
        let _ = child.kill();
        let _ = child.wait();
        return Err("the dialog process did not start".into());
    }
    let Some(status) = wait_timeout(&mut child, Duration::from_secs(req.timeout_seconds) + GRACE).map_err(|e| e.to_string())? else {
        let _ = child.kill();
        let _ = child.wait();
        return Ok(EXIT_TIMEOUT);
    };
    let mut out = String::new();
    if let Some(o) = child.stdout.take() {
        let _ = o.take(1024).read_to_string(&mut out);
    }
    judge(status.code(), &out, &req.nonce)
}

pub fn show(origin: &Origin, zh: bool, title: &str, body: &str) -> Decision {
    let minutes = TIMEOUT.as_secs() / 60;
    let body = if zh { format!("{body}\n{minutes} 分鐘內沒有回應就不執行。") } else { format!("{body}\nIf there is no answer within {minutes} minutes, nothing is run.") };
    let (ok, cancel) = if zh { ("確定", "取消") } else { ("OK", "Cancel") };
    let result = random_nonce().and_then(|nonce| {
        ask_helper(origin, &Request { nonce, title: title.into(), body, ok: ok.into(), cancel: cancel.into(), timeout_seconds: TIMEOUT.as_secs() })
    });
    match result {
        Ok(EXIT_APPROVED) => Decision::Approved,
        Ok(EXIT_CANCELLED) => Decision::Cancelled,
        Ok(EXIT_TIMEOUT) => Decision::NotConfirmed(if zh {
            format!("確認視窗在 {minutes} 分鐘內沒有人回應，沒有執行。")
        } else {
            format!("Nobody answered the confirmation dialog within {minutes} minutes; nothing was run.")
        }),
        other => {
            let why = match other {
                Err(e) => format!(" ({})", super::one_line(&e)),
                _ => String::new(),
            };
            Decision::NotConfirmed(if zh {
                format!("無法顯示確認視窗，所以沒有執行{why}。會改動電腦的動作必須由使用者在這台電腦的圖形桌面上按「確定」；請在登入桌面的情況下執行，或直接使用桌面版。")
            } else {
                format!("The confirmation dialog could not be shown, so nothing was run{why}. Actions that change the computer need the user to click OK on this computer's graphical desktop; run this while signed in to the desktop, or use the desktop app.")
            })
        }
    }
}

/// 視窗行程的進入點。args 是程式的命令列參數；不是 --confirm-dialog 時回傳 None
pub fn helper_main(args: &[String]) -> Option<i32> {
    if args.first().map(String::as_str) != Some(HELPER_FLAG) {
        return None;
    }
    Some(run_dialog(args.len()).unwrap_or(EXIT_UNAVAILABLE))
}

fn run_dialog(arg_count: usize) -> Option<i32> {
    // 內容只從 stdin 來，不接受其他參數
    if arg_count != 1 {
        return None;
    }
    let mut text = String::new();
    std::io::stdin().take(MAX_REQUEST).read_to_string(&mut text).ok()?;
    let r: Request = serde_json::from_str(&text).ok()?;
    if r.nonce.is_empty() {
        return None;
    }
    let limit = Duration::from_secs(r.timeout_seconds);
    std::thread::spawn(move || {
        std::thread::sleep(limit);
        std::process::exit(EXIT_TIMEOUT);
    });
    if !dialog::ask(&r.title, &r.body, &r.ok, &r.cancel).ok()? {
        return Some(EXIT_CANCELLED);
    }
    let mut out = std::io::stdout();
    out.write_all(r.nonce.as_bytes()).and_then(|_| out.flush()).ok()?;
    Some(EXIT_APPROVED)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_probe::rerun;

    /// 測試行程不認得 --confirm-dialog：視窗沒有出現、也沒有回傳亂數，必須是「沒有同意」
    #[test]
    fn a_helper_that_does_not_answer_with_the_nonce_is_a_refusal() {
        for origin in [Origin::Gui(0), Origin::Mcp, Origin::Cli] {
            for zh in [true, false] {
                let Decision::NotConfirmed(text) = show(&origin, zh, "t", "b") else { panic!("必須是沒有同意") };
                assert!(text.contains(if zh { "沒有執行" } else { "nothing was run" }), "{text}");
            }
        }
    }

    #[test]
    fn only_the_exact_nonce_is_an_approval() {
        assert_eq!(judge(Some(EXIT_APPROVED), "abc", "abc"), Ok(EXIT_APPROVED));
        for wrong in ["", "ab", "abcd", "abc\n", "ABC", "ok"] {
            assert!(judge(Some(EXIT_APPROVED), wrong, "abc").is_err(), "{wrong:?}");
        }
        assert!(judge(Some(EXIT_APPROVED), "", "").is_err());
        // 其他代碼就算印出亂數也不是同意；被訊號結束沒有代碼
        for c in [1, EXIT_CANCELLED, EXIT_UNAVAILABLE, EXIT_TIMEOUT] {
            assert_eq!(judge(Some(c), "abc", "abc"), Ok(c));
        }
        assert!(judge(None, "abc", "abc").is_err());
    }

    /// 真的設定這些變數，再看視窗行程實際收到什麼（用 /usr/bin/env 印出來）
    #[test]
    fn the_dialog_process_does_not_receive_other_variables() {
        const BAD: [&str; 7] = ["GTK_MODULES", "LD_PRELOAD", "LD_LIBRARY_PATH", "GTK_PATH", "XDG_DATA_DIRS", "GIO_EXTRA_MODULES", "PCC_ANYTHING"];
        if rerun("confirm::imp::tests::the_dialog_process_does_not_receive_other_variables", |c| {
            c.envs(BAD.map(|k| (k, "/nonexistent/pcc-test"))).env("DISPLAY", ":77");
        }) {
            return;
        }
        assert!(BAD.iter().all(|k| std::env::var_os(k).is_some()));
        let out = clean_command(Path::new("/usr/bin/env")).output().unwrap();
        let text = String::from_utf8(out.stdout).unwrap();
        assert!(text.lines().any(|l| l == "DISPLAY=:77"), "{text}");
        assert!(!text.contains("pcc-test"), "{text}");
        for l in text.lines() {
            assert!(KEEP_ENV.contains(&l.split('=').next().unwrap()), "{l}");
        }
    }

    #[cfg(target_os = "linux")]
    mod session {
        use super::super::dialog::{find_session, session_env, x11_is_own};
        use super::rerun;
        use std::os::unix::fs::PermissionsExt;
        use std::os::unix::net::UnixListener;
        use std::path::PathBuf;

        struct Tmp(PathBuf);
        impl Tmp {
            fn new(name: &str) -> Self {
                let p = std::env::temp_dir().join(format!("pcc-se-{name}-{}", std::process::id()));
                std::fs::create_dir(&p).unwrap();
                for d in ["run", "x11"] {
                    std::fs::create_dir(p.join(d)).unwrap();
                    std::fs::set_permissions(p.join(d), std::fs::Permissions::from_mode(0o700)).unwrap();
                }
                Tmp(p)
            }
            fn find(&self, uid: u32) -> Vec<(&'static str, String)> {
                find_session(uid, &self.0.join("run"), &self.0.join("x11"), &|| panic!("自己的 socket 不用問 logind"))
            }
        }
        impl Drop for Tmp {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }

        #[test]
        fn only_own_sockets_in_a_private_runtime_folder_are_used() {
            let uid = crate::platform::euid();
            let t = Tmp::new("own");
            let runtime = ("XDG_RUNTIME_DIR", t.0.join("run").to_string_lossy().into_owned());
            assert_eq!(t.find(uid), []);
            // 一般檔案不是 socket
            std::fs::write(t.0.join("run/wayland-0"), "").unwrap();
            std::fs::write(t.0.join("x11/X0"), "").unwrap();
            assert_eq!(t.find(uid), []);
            let _x = UnixListener::bind(t.0.join("x11/X1")).unwrap();
            assert_eq!(t.find(uid), [runtime.clone(), ("DISPLAY", ":1".into())]);
            let _w = UnixListener::bind(t.0.join("run/wayland-1")).unwrap();
            assert_eq!(t.find(uid), [runtime, ("WAYLAND_DISPLAY", "wayland-1".into())]);
            // 別人的資料夾，或別人也能進入的資料夾
            assert_eq!(t.find(uid + 1), []);
            std::fs::set_permissions(t.0.join("run"), std::fs::Permissions::from_mode(0o755)).unwrap();
            assert_eq!(t.find(uid), []);
        }

        /// root 擁有的 X11 socket 可能是別人的桌面：logind 說是自己的才用
        #[test]
        fn a_root_owned_x_socket_needs_logind() {
            assert!(x11_is_own(1000, 1000, || false));
            assert!(x11_is_own(0, 1000, || true));
            assert!(!x11_is_own(0, 1000, || false));
            assert!(!x11_is_own(1001, 1000, || true));
        }

        /// 呼叫端有傳 DISPLAY 或 WAYLAND_DISPLAY 時維持它的值，不另外尋找
        #[test]
        fn an_explicit_display_is_kept() {
            if rerun("confirm::imp::tests::session::an_explicit_display_is_kept", |c| {
                c.env("DISPLAY", ":77").env_remove("WAYLAND_DISPLAY");
            }) {
                return;
            }
            assert_eq!(session_env(), []);
        }
    }

    #[test]
    fn helper_only_runs_for_its_own_flag() {
        let a = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(helper_main(&a(&[])), None);
        assert_eq!(helper_main(&a(&["--mcp"])), None);
        assert_eq!(helper_main(&a(&["--mcp", HELPER_FLAG])), None);
        // 多帶任何參數都不顯示視窗（例如想用參數指定結果）
        assert_eq!(helper_main(&a(&[HELPER_FLAG, "--yes"])), Some(EXIT_UNAVAILABLE));
    }

    #[test]
    fn variables_that_can_change_the_dialog_are_not_passed_on() {
        for k in ["LD_PRELOAD", "LD_LIBRARY_PATH", "GTK_MODULES", "GTK_PATH", "GTK_THEME", "GTK_DATA_PREFIX", "GDK_BACKEND", "GDK_PIXBUF_MODULE_FILE", "XDG_CONFIG_HOME", "XDG_DATA_DIRS", "DYLD_INSERT_LIBRARIES"] {
            assert!(!KEEP_ENV.contains(&k), "{k}");
        }
    }
}
