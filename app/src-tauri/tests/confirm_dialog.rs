//! Linux／macOS 確認視窗的測試：按鈕與文字、逾時、開不起來、被結束，全部都不是同意。
//! GTK 與 AppKit 只能在行程的主執行緒使用，所以這個測試有自己的 main（harness = false）。
//! 不會按「確定」：同意的路徑需要人在真的桌面上按，這裡測不到。

#[cfg(target_os = "linux")]
#[path = "../src/confirm/linux.rs"]
#[allow(dead_code)]
mod dialog;
#[cfg(target_os = "macos")]
#[path = "../src/confirm/macos.rs"]
#[allow(dead_code)]
mod dialog;

#[cfg(windows)]
fn main() {}

#[cfg(unix)]
fn main() {
    // cargo test -- --list 等參數由這裡自己處理，不執行內容
    if std::env::args().any(|a| a == "--list") {
        return;
    }
    helper::run();
    #[cfg(target_os = "linux")]
    gtk_dialog::run();
    #[cfg(target_os = "macos")]
    appkit_dialog::run();
    println!("confirm_dialog: ok");
}

/// 會被 markup 解讀成別的樣子的文字；視窗必須原樣顯示
#[cfg(unix)]
const BODY: &str = "/tmp/<b>安全</b> &amp; <span size=\"1\">x</span>\n\n_確定(&O)";

/// 直接啟動真的執行檔的視窗行程
#[cfg(unix)]
mod helper {
    use std::io::Write;
    use std::process::{Command, Stdio};
    use std::time::{Duration, Instant};

    const EXES: [&str; 2] = [env!("CARGO_BIN_EXE_pc-cleanup"), env!("CARGO_BIN_EXE_pc-cleanup-cli")];
    const UNAVAILABLE: i32 = 11;
    const TIMED_OUT: i32 = 12;

    fn start(exe: &str, args: &[&str], stdin: &str, graphical: bool) -> std::process::Child {
        let mut c = Command::new(exe);
        c.arg("--confirm-dialog").args(args).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
        if !graphical {
            c.env_remove("DISPLAY").env_remove("WAYLAND_DISPLAY");
        }
        let mut child = c.spawn().unwrap();
        // 視窗行程可能還沒讀完就結束，寫入失敗不影響後面的檢查
        let _ = child.stdin.take().unwrap().write_all(stdin.as_bytes());
        child
    }

    fn request(seconds: u64) -> String {
        serde_json::json!({ "nonce": "n0nce", "title": "t", "body": super::BODY, "ok": "確定", "cancel": "取消", "timeoutSeconds": seconds }).to_string()
    }

    pub fn run() {
        // 有圖形環境時視窗會真的出現；沒有人按，2 秒後必須自己結束，而且不印出亂數
        let has_display = cfg!(target_os = "macos") || ["DISPLAY", "WAYLAND_DISPLAY"].iter().any(|k| std::env::var_os(k).is_some());
        for exe in EXES {
            let t = Instant::now();
            let out = start(exe, &[], &request(2), true).wait_with_output().unwrap();
            let code = out.status.code();
            println!("{exe}: no answer -> {code:?}");
            assert!(out.stdout.is_empty());
            if cfg!(target_os = "linux") && has_display {
                assert_eq!(code, Some(TIMED_OUT), "視窗沒有開起來");
            }
            assert!(matches!(code, Some(TIMED_OUT | UNAVAILABLE)), "{code:?}");
            assert!(t.elapsed() < Duration::from_secs(60));

            // 沒有圖形環境（macOS 的圖形工作階段不是由環境變數決定，不測）
            if cfg!(target_os = "linux") {
                let out = start(exe, &[], &request(30), false).wait_with_output().unwrap();
                assert_eq!((out.status.code(), out.stdout.len()), (Some(UNAVAILABLE), 0));
            }

            // 內容不完整、多出欄位、多出參數：不顯示視窗，也不是同意
            let extra = request(2).replacen('{', "{\"answer\":\"ok\",", 1);
            for (args, stdin) in [(&[][..], ""), (&[], "{}"), (&[], extra.as_str()), (&["--yes"], request(2).as_str()), (&[], request(2).replace("n0nce", "").as_str())] {
                let out = start(exe, args, stdin, true).wait_with_output().unwrap();
                assert_eq!((out.status.code(), out.stdout.len()), (Some(UNAVAILABLE), 0), "{args:?} {stdin}");
            }

            // 視窗行程被結束
            let mut child = start(exe, &[], &request(60), true);
            std::thread::sleep(Duration::from_millis(500));
            let _ = child.kill();
            let out = child.wait_with_output().unwrap();
            assert!(!out.status.success() && out.stdout.is_empty());
        }
    }
}

#[cfg(target_os = "linux")]
mod gtk_dialog {
    use super::{BODY, dialog};
    use gtk::prelude::*;
    use gtk::ResponseType;

    pub fn run() {
        let d = match dialog::build("<i>標題</i>", BODY, "確定", "取消") {
            Ok(d) => d,
            // CI 用 xvfb-run 執行，一定要測到；自己的電腦沒有圖形環境時略過
            Err(e) if std::env::var_os("CI").is_none() => return println!("skipped (no display): {e}"),
            Err(e) => panic!("{e}"),
        };
        assert_eq!(d.title().as_deref(), Some("<i>標題</i>"));
        // 內文的標籤：沒有開 markup，實際顯示的文字和原文逐字相同
        let area = d.message_area().downcast::<gtk::Container>().unwrap();
        let labels: Vec<gtk::Label> = area.children().into_iter().filter_map(|w| w.downcast().ok()).collect();
        assert!(labels.iter().all(|l| !l.uses_markup() && !l.uses_underline()));
        assert_eq!(labels[0].text(), BODY);
        // 沒有空白的長路徑可以在字元間斷行，不會把視窗撐出螢幕
        assert!(labels.iter().all(|l| l.wraps() && l.line_wrap_mode() == gtk::pango::WrapMode::WordChar));
        // 預設按鈕是「取消」，而且兩個按鈕都存在
        let cancel = d.widget_for_response(ResponseType::Cancel).unwrap().downcast::<gtk::Button>().unwrap();
        let ok = d.widget_for_response(ResponseType::Ok).unwrap().downcast::<gtk::Button>().unwrap();
        assert_eq!((cancel.label().as_deref(), ok.label().as_deref()), (Some("取消"), Some("確定")));
        assert_eq!(d.default_widget().as_ref(), Some(cancel.upcast_ref::<gtk::Widget>()));
        assert!(cancel.is_focus());
        // 「確定」一開始不能按；視窗顯示約 1 秒後才可以（這裡只看狀態，不按）
        assert!(!ok.is_sensitive() && cancel.is_sensitive());
        let states = std::rc::Rc::new(std::cell::RefCell::new(vec![]));
        for ms in [300, 1500] {
            let (d, ok, states) = (d.clone(), ok.clone(), states.clone());
            gtk::glib::timeout_add_local_once(std::time::Duration::from_millis(ms), move || {
                states.borrow_mut().push(ok.is_sensitive());
                if ms == 1500 {
                    d.response(ResponseType::Cancel);
                }
            });
        }
        assert!(!dialog::answer(&d));
        assert_eq!(*states.borrow(), [false, true]);
        d.hide();
        // 取消、關閉視窗、Esc、視窗被移除都不是同意
        for r in [ResponseType::Cancel, ResponseType::DeleteEvent, ResponseType::Close, ResponseType::None, ResponseType::Accept, ResponseType::Yes, ResponseType::Apply] {
            let d = dialog::build("t", BODY, "確定", "取消").unwrap();
            let d2 = d.clone();
            gtk::glib::timeout_add_local_once(std::time::Duration::from_millis(50), move || d2.response(r));
            assert!(!dialog::answer(&d), "{r:?}");
            d.hide();
        }
        // 按 Enter（啟動預設按鈕）是取消
        let d = dialog::build("t", BODY, "確定", "取消").unwrap();
        let d2 = d.clone();
        gtk::glib::timeout_add_local_once(std::time::Duration::from_millis(200), move || assert!(d2.activate_default()));
        assert!(!dialog::answer(&d));
    }
}

#[cfg(target_os = "macos")]
mod appkit_dialog {
    use super::{BODY, dialog};
    use objc2::MainThreadMarker;
    use objc2_app_kit::NSApplication;

    pub fn run() {
        let _app = NSApplication::sharedApplication(MainThreadMarker::new().unwrap());
        let a = dialog::build("<i>標題</i>", BODY, "確定", "取消").unwrap();
        assert_eq!(a.messageText().to_string(), "<i>標題</i>");
        assert_eq!(a.informativeText().to_string(), BODY);
        // 第一個按鈕（Return）是「取消」；「確定」沒有任何快速鍵，只能用滑鼠或移動焦點後按
        let b = a.buttons();
        assert_eq!(b.len(), 2);
        let (cancel, ok) = (b.objectAtIndex(0), b.objectAtIndex(1));
        assert_eq!((cancel.title().to_string(), cancel.keyEquivalent().to_string()), ("取消".into(), "\r".into()));
        assert_eq!((ok.title().to_string(), ok.keyEquivalent().to_string()), ("確定".into(), String::new()));
        // 「確定」一開始不能按，約 1 秒後才可以（這裡只看狀態，不按）
        assert!(!ok.isEnabled() && cancel.isEnabled());
        dialog::enable_ok_later(&a);
        let wait = |seconds: f64| objc2_foundation::NSRunLoop::currentRunLoop().runUntilDate(&objc2_foundation::NSDate::dateWithTimeIntervalSinceNow(seconds));
        wait(0.3);
        assert!(!ok.isEnabled());
        wait(1.5);
        assert!(ok.isEnabled());
    }
}
