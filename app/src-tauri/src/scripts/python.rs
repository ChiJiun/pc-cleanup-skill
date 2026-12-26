//! 尋找 Python 3.9 以上。只看固定的絕對路徑，不看 PATH，也不安裝任何東西。
//!
//! macOS 的 /usr/bin/python3 在沒有命令列工具時只是替身，一執行就會跳出安裝視窗，所以完全不執行它
//!（連結最後指到 /usr/bin 的也不執行）；有安裝命令列工具時，直接用它真正的位置。

use crate::platform::{euid, wait_timeout};
use std::io::Read;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Mutex;
use std::time::Duration;

const MIN_VERSION: (u32, u32) = (3, 9);
const PROBE_TIMEOUT: Duration = Duration::from_secs(10);

#[derive(Clone, Debug)]
pub struct Python {
    pub path: PathBuf,
    pub version: String,
}

/// 只記住成功的結果：使用者裝好 Python 之後按「重新檢查」就能找到，不用重開程式
static FOUND: Mutex<Option<Python>> = Mutex::new(None);

pub fn find() -> Option<Python> {
    let mut cached = FOUND.lock().unwrap_or_else(|e| e.into_inner());
    if cached.as_ref().is_none_or(|p| !acceptable(&p.path)) {
        *cached = candidates().into_iter().filter(|p| acceptable(p)).find_map(|p| probe(&p));
    }
    cached.clone()
}

fn candidates() -> Vec<PathBuf> {
    let mut out = Vec::new();
    if cfg!(target_os = "macos") {
        // Homebrew（Apple 晶片、Intel）、python.org 安裝程式、MacPorts
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/Library/Frameworks/Python.framework/Versions/Current/bin", "/opt/local/bin"] {
            push_names(&mut out, dir);
        }
        // 命令列工具與 Xcode 內附的 Python 的真正位置
        out.push("/Library/Developer/CommandLineTools/usr/bin/python3".into());
        out.push("/Applications/Xcode.app/Contents/Developer/usr/bin/python3".into());
    } else {
        // 最後一個是 NixOS
        for dir in ["/usr/bin", "/usr/local/bin", "/bin", "/run/current-system/sw/bin"] {
            push_names(&mut out, dir);
        }
    }
    out
}

/// python3 優先；有些發行版的 python3 太舊，但另外有 python3.11 這種名稱的新版
fn push_names(out: &mut Vec<PathBuf>, dir: &str) {
    let dir = Path::new(dir);
    out.push(dir.join("python3"));
    out.extend((MIN_VERSION.1..=20).rev().map(|minor| dir.join(format!("python3.{minor}"))));
}

/// 執行之前先看檔案本身：可執行的一般檔案、屬於系統或自己、不是任何人都能改寫，也不是 macOS 的替身
fn acceptable(p: &Path) -> bool {
    let Ok(real) = std::fs::canonicalize(p) else { return false };
    !is_macos_stub(&real, cfg!(target_os = "macos")) && std::fs::metadata(&real).is_ok_and(|m| m.is_file() && m.mode() & 0o111 != 0 && m.mode() & 0o002 == 0 && [0, euid()].contains(&m.uid()))
}

fn is_macos_stub(real: &Path, macos: bool) -> bool {
    macos && real.starts_with("/usr/bin")
}

fn probe(p: &Path) -> Option<Python> {
    let mut cmd = Command::new(p);
    cmd.args(["-I", "-S", "-B", "-c", "import sys; print('%d.%d.%d' % sys.version_info[:3])"]);
    let mut child = super::imp::clean_env(&mut cmd).current_dir("/").stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()?;
    match wait_timeout(&mut child, PROBE_TIMEOUT) {
        Ok(Some(st)) if st.success() => {}
        _ => {
            let _ = child.kill();
            let _ = child.wait();
            return None;
        }
    }
    let mut text = String::new();
    child.stdout.take()?.take(64).read_to_string(&mut text).ok()?;
    let version = text.trim().to_string();
    new_enough(&version).then(|| Python { path: p.to_path_buf(), version })
}

fn new_enough(version: &str) -> bool {
    let mut n = version.split('.').map(|x| x.parse::<u32>().ok());
    matches!((n.next().flatten(), n.next().flatten()), (Some(a), Some(b)) if (a, b) >= MIN_VERSION)
}

/// 沒有 Python 時的說明（MCP、CLI 與工具結果用；畫面有自己的說明頁）
pub fn missing_text(zh: bool) -> String {
    let how = match (cfg!(target_os = "macos"), zh) {
        (true, true) => "請自行安裝後再試一次：在終端機執行 xcode-select --install 安裝命令列工具，或到 https://www.python.org/downloads/macos/ 下載安裝程式。",
        (true, false) => "Install it yourself and try again: run xcode-select --install in Terminal to get the command line tools, or download the installer from https://www.python.org/downloads/macos/.",
        (false, true) => "請自行用發行版的套件管理工具安裝後再試一次，例如 sudo apt install python3、sudo dnf install python3 或 sudo pacman -S python。",
        (false, false) => "Install it yourself with your distribution's package manager and try again, for example sudo apt install python3, sudo dnf install python3 or sudo pacman -S python.",
    };
    if zh {
        format!("找不到 Python 3.9 以上，沒有執行。{how}（只會找系統的標準安裝位置，不使用 pyenv、conda 等裝在家目錄的版本。）")
    } else {
        format!("Python 3.9 or later was not found, so nothing was run. {how} (Only standard system locations are searched; versions installed in the home folder by pyenv, conda and similar tools are not used.)")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn version_check() {
        for (v, ok) in [("3.9.0", true), ("3.14.4", true), ("4.0.0", true), ("3.8.18", false), ("2.7.18", false), ("", false), ("x.y", false)] {
            assert_eq!(new_enough(v), ok, "{v}");
        }
    }

    #[test]
    fn candidates_are_absolute_and_never_the_macos_stub() {
        let all = candidates();
        assert!(all.iter().all(|p| p.is_absolute()));
        if cfg!(target_os = "macos") {
            assert!(!all.iter().any(|p| p.starts_with("/usr/bin")), "{all:?}");
            assert!(!acceptable(Path::new("/usr/bin/python3")));
        }
        assert!(is_macos_stub(Path::new("/usr/bin/python3"), true) && !is_macos_stub(Path::new("/usr/bin/python3"), false));
        assert!(!is_macos_stub(Path::new("/Library/Developer/CommandLineTools/usr/bin/python3"), true));
    }

    #[test]
    fn writable_or_plain_files_are_not_executed() {
        let p = std::env::temp_dir().join(format!("pcc-python-{}", std::process::id()));
        std::fs::write(&p, "#!/bin/sh\necho 3.12.0\n").unwrap();
        for (mode, ok) in [(0o644, false), (0o777, false), (0o755, true)] {
            std::fs::set_permissions(&p, std::fs::Permissions::from_mode(mode)).unwrap();
            assert_eq!(acceptable(&p), ok, "{mode:o}");
        }
        std::fs::remove_file(&p).unwrap();
        assert!(!acceptable(&p) && !acceptable(Path::new("/")));
    }
}
