//! Linux／macOS：內嵌 skill 的 Python 腳本（scripts/unix/），執行前解壓到使用者的資料夾，再用系統上的 Python 執行。
//!
//! - 解壓位置是 <使用者資料夾>/pc-cleanup/runtime-<版本>/scripts/unix/，每一層都必須是自己擁有的真資料夾，權限 0700；
//!   是連結或別人擁有就拒絕。每次執行前比對每個檔案的內容，不同就換掉。
//! - 裡面出現清單以外的東西就拒絕執行：Python 會優先載入同名的套件資料夾、.so 與 __pycache__ 裡的 .pyc，
//!   只比對 .py 的內容擋不住這些檔案。本程式執行時加 -B，自己不會留下 __pycache__。
//! - 用絕對路徑的 Python（見 python.rs）直接帶參數陣列執行，不經過 shell。

use super::{ERROR_PREFIX, PythonStatus, RunOutput, python};
use crate::platform::{data_dir, euid, outside_appimage};
use std::collections::HashSet;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::process::ExitStatusExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

macro_rules! embed {
    ($($name:literal),* $(,)?) => {
        &[ $( ($name, include_bytes!(concat!("../../../../skills/pc-cleanup/scripts/unix/", $name)) as &[u8]) ),* ]
    };
}

/// (scripts/unix/ 底下的相對路徑, 內容)
static FILES: &[(&str, &[u8])] = embed![
    "pc_cleanup.py",
    "pcclib/__init__.py",
    "pcclib/allowlist.py",
    "pcclib/artifacts.py",
    "pcclib/cachelist.py",
    "pcclib/cli.py",
    "pcclib/common.py",
    "pcclib/ctx.py",
    "pcclib/delete.py",
    "pcclib/docker.py",
    "pcclib/fsutil.py",
    "pcclib/guard.py",
    "pcclib/health.py",
    "pcclib/i18n.py",
    "pcclib/interrupt.py",
    "pcclib/mask.py",
    "pcclib/meminfo.py",
    "pcclib/procs.py",
    "pcclib/report.py",
    "pcclib/runcmd.py",
    "pcclib/scan_dev.py",
    "pcclib/scan_large.py",
    "pcclib/scan_memory.py",
    "pcclib/scan_overview.py",
    "pcclib/scan_startup.py",
    "pcclib/scan_system.py",
    "pcclib/scan_targets.py",
    "pcclib/trash.py",
];

/// 解壓出來的資料夾（相對於 runtime 根目錄），由外到內
const DIRS: [&str; 3] = ["scripts", "scripts/unix", "scripts/unix/pcclib"];

/// Python 的啟動碼。腳本資料夾放在 sys.path 最後面，標準函式庫一定先被找到
const BOOTSTRAP: &str = "import sys, runpy\nd = sys.argv[1]\nsys.path.append(d)\nsys.argv = [d + '/pc_cleanup.py'] + sys.argv[2:]\nrunpy.run_path(sys.argv[0], run_name='__main__')\n";

/// 解壓腳本，回傳 runtime 根目錄（底下有 scripts/unix/）
pub fn ensure_extracted() -> Result<PathBuf, String> {
    extract_to(&data_dir().ok_or("user data folder not found")?)
}

pub fn scripts_dir(root: &Path) -> PathBuf {
    root.join("scripts/unix")
}

pub fn python_status() -> Option<PythonStatus> {
    let p = python::find();
    Some(PythonStatus { found: p.is_some(), path: p.as_ref().map(|p| p.path.to_string_lossy().into_owned()), version: p.map(|p| p.version) })
}

fn extract_to(base: &Path) -> Result<PathBuf, String> {
    let at = |p: &Path, e: &dyn std::fmt::Display| format!("{}: {e}", p.display());
    let parent = base.parent().ok_or("user data folder not found")?;
    check_parent(parent)?;
    fs::DirBuilder::new().recursive(true).mode(0o700).create(parent).map_err(|e| at(parent, &e))?;
    let root = base.join(format!("runtime-{}", env!("CARGO_PKG_VERSION")));
    private_dir(base)?;
    private_dir(&root)?;
    for d in DIRS {
        private_dir(&root.join(d))?;
    }
    for (name, bytes) in FILES {
        let p = scripts_dir(&root).join(name);
        if !same_content(&p, bytes) {
            replace_file(base, &p, bytes).map_err(|e| at(&p, &e))?;
        }
    }
    check_no_extra_files(&root)?;
    Ok(root)
}

/// 上層（例如 ~/.local/share）已經存在的部分必須是自己的，而且不是任何人都能寫：
/// 用 sudo 執行但 HOME 還是一般使用者時，不要在他的家目錄留下 root 擁有的資料夾
fn check_parent(parent: &Path) -> Result<(), String> {
    let existing = parent.ancestors().find(|p| p.exists()).ok_or("user data folder not found")?;
    let m = fs::metadata(existing).map_err(|e| format!("{}: {e}", existing.display()))?;
    if !m.is_dir() || m.uid() != euid() {
        return Err(format!("{}: not a folder owned by the current user", existing.display()));
    }
    if m.mode() & 0o002 != 0 {
        return Err(format!("{}: writable by everyone", existing.display()));
    }
    Ok(())
}

/// 沒有就建立（0700）；已存在時必須是自己擁有的真資料夾（不是連結），權限過寬就改回 0700
fn private_dir(p: &Path) -> Result<(), String> {
    let at = |e: std::io::Error| format!("{}: {e}", p.display());
    match fs::DirBuilder::new().mode(0o700).create(p) {
        Err(e) if e.kind() != std::io::ErrorKind::AlreadyExists => return Err(at(e)),
        _ => {}
    }
    // 用開啟後的描述元檢查與修改，檢查到使用之間不會被換掉；O_NOFOLLOW 讓連結直接失敗
    let d = fs::OpenOptions::new().read(true).custom_flags(libc::O_NOFOLLOW | libc::O_DIRECTORY).open(p).map_err(|e| format!("{}: not a real folder ({e})", p.display()))?;
    let m = d.metadata().map_err(at)?;
    if m.uid() != euid() {
        return Err(format!("{}: not owned by the current user", p.display()));
    }
    if m.mode() & 0o077 != 0 {
        d.set_permissions(fs::Permissions::from_mode(0o700)).map_err(at)?;
    }
    Ok(())
}

/// 檔案是自己擁有、別人不能寫的一般檔案，而且內容相同
fn same_content(p: &Path, bytes: &[u8]) -> bool {
    let Ok(f) = fs::OpenOptions::new().read(true).custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK).open(p) else { return false };
    if !f.metadata().is_ok_and(|m| m.is_file() && m.uid() == euid() && m.mode() & 0o022 == 0) {
        return false;
    }
    let mut got = Vec::with_capacity(bytes.len() + 1);
    f.take(bytes.len() as u64 + 1).read_to_end(&mut got).is_ok() && got == bytes
}

/// 先在 app 資料夾（runtime 之外）寫好暫存檔再改名：同時有兩個行程在執行時，不會讀到寫一半的內容
fn replace_file(base: &Path, p: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let mut r = [0u8; 8];
    getrandom::fill(&mut r).map_err(|e| std::io::Error::other(e.to_string()))?;
    let tmp = base.join(format!(".extract-{:016x}", u64::from_ne_bytes(r)));
    let mut f = crate::platform::create_new_private(&tmp)?;
    let done = f.write_all(bytes).and_then(|_| fs::rename(&tmp, p));
    if done.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    done
}

/// runtime 底下只能有解壓出來的檔案（. 開頭的除外，例如 Finder 的 .DS_Store；Python 不會載入它們）。
/// 有其他東西時拒絕執行，並請使用者自己處理：不知道是誰放的，不自動刪除
fn check_no_extra_files(root: &Path) -> Result<(), String> {
    let mut known: HashSet<PathBuf> = DIRS.iter().map(|d| root.join(d)).collect();
    known.extend(FILES.iter().map(|(n, _)| scripts_dir(root).join(n)));
    for dir in std::iter::once(root.to_path_buf()).chain(DIRS.iter().map(|d| root.join(d))) {
        for e in fs::read_dir(&dir).map_err(|e| format!("{}: {e}", dir.display()))? {
            let e = e.map_err(|e| format!("{}: {e}", dir.display()))?;
            if !known.contains(&e.path()) && !e.file_name().as_encoded_bytes().starts_with(b".") {
                return Err(format!(
                    "解壓腳本的資料夾裡有不屬於本程式的項目，為了安全沒有執行。請確認後自行移走，再試一次。 / The script folder contains an item that does not belong to this app, so nothing was run. Check it, move it away and try again: {}",
                    crate::confirm::one_line(&e.path().to_string_lossy())
                ));
            }
        }
    }
    Ok(())
}

/// 從環境變數拿掉會改變 Python 或動態連結器載入內容的項目；其他保留（腳本要用 XDG_CACHE_HOME 等找快取位置）
pub(super) fn clean_env(cmd: &mut Command) -> &mut Command {
    outside_appimage(cmd);
    for (k, _) in std::env::vars_os() {
        let name = k.to_string_lossy();
        if ["PYTHON", "LD_", "DYLD_"].iter().any(|p| name.starts_with(p)) {
            cmd.env_remove(&k);
        }
    }
    cmd
}

/// -I：不看 PYTHON* 變數、使用者的 site-packages 與目前資料夾；-S：不載入 site（.pth 檔可以執行程式碼）；-B：不寫 __pycache__
fn isolated_python(python: &Path) -> Command {
    let mut cmd = Command::new(python);
    cmd.args(["-I", "-S", "-B", "-X", "utf8", "-c", BOOTSTRAP]);
    cmd
}

/// 執行一個子命令。args 直接當成參數陣列傳給 Python；字串一律用 --名稱=值 的形式，值以 - 開頭也不會被當成選項
pub fn run(root: &Path, sub: &str, args: &[String], lang: &str) -> Result<RunOutput, String> {
    let zh = lang != "en";
    let py = python::find().ok_or_else(|| python::missing_text(zh))?;
    let mut cmd = isolated_python(&py.path);
    cmd.arg(scripts_dir(root)).arg(sub).args(args).arg(format!("--lang={lang}"));
    let out = clean_env(&mut cmd).current_dir("/").stdin(Stdio::null()).output().map_err(|e| format!("{}: {e}", py.path.display()))?;
    let mut output = String::from_utf8_lossy(&out.stdout).trim_end().to_string();
    let mut add = |line: &str| {
        if !output.is_empty() {
            output.push('\n');
        }
        output.push_str(line);
    };
    for line in String::from_utf8_lossy(&out.stderr).lines().filter(|l| !l.trim().is_empty()) {
        // 縮排的行是上一筆的延續（例如 argparse 的用法說明）
        if line.starts_with(char::is_whitespace) { add(line) } else { add(&format!("{ERROR_PREFIX}{line}")) }
    }
    let exit_code = match (out.status.code(), out.status.signal()) {
        (Some(c), _) => c,
        (None, sig) => {
            let sig = sig.unwrap_or(0);
            add(&if zh { format!("{ERROR_PREFIX}腳本被訊號 {sig} 結束") } else { format!("{ERROR_PREFIX}The script was ended by signal {sig}") });
            -sig.max(1)
        }
    };
    Ok(RunOutput { exit_code, output })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 每個測試自己的空資料夾；結束時移除（只移除自己建立的這個）
    struct Tmp(PathBuf);
    impl Tmp {
        fn new(name: &str) -> Self {
            let p = fs::canonicalize(std::env::temp_dir()).unwrap().join(format!("pcc-scripts-{name}-{}", std::process::id()));
            fs::DirBuilder::new().mode(0o700).create(&p).unwrap();
            Tmp(p)
        }
    }
    impl Drop for Tmp {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn every_skill_script_is_embedded() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../skills/pc-cleanup/scripts/unix");
        let mut names = Vec::new();
        for (d, prefix) in [(dir.clone(), ""), (dir.join("pcclib"), "pcclib/")] {
            for e in fs::read_dir(d).unwrap().flatten().filter(|e| e.path().is_file()) {
                let name = e.file_name().to_string_lossy().into_owned();
                // .gitattributes 只給 git 用；測試期間產生的 .DS_Store 也不算
                if !name.starts_with('.') {
                    names.push(format!("{prefix}{name}"));
                }
            }
        }
        names.sort();
        let mut embedded: Vec<String> = FILES.iter().map(|(n, _)| n.to_string()).collect();
        embedded.sort();
        assert_eq!(names, embedded);
    }

    #[test]
    fn extraction_repairs_content_and_permissions() {
        let t = Tmp::new("repair");
        let base = t.0.join("share/pc-cleanup");
        let root = extract_to(&base).unwrap();
        let cli = scripts_dir(&root).join("pcclib/cli.py");
        for p in [&base, &root, &scripts_dir(&root), &scripts_dir(&root).join("pcclib")] {
            assert_eq!(fs::metadata(p).unwrap().mode() & 0o777, 0o700, "{}", p.display());
        }
        assert_eq!(fs::metadata(&cli).unwrap().mode() & 0o777, 0o600);
        // 內容被改、權限變寬、檔案變成連結：都換回內嵌的內容
        fs::write(&cli, "print('changed')").unwrap();
        fs::set_permissions(&root, fs::Permissions::from_mode(0o755)).unwrap();
        let main = scripts_dir(&root).join("pc_cleanup.py");
        let outside = t.0.join("outside.py");
        fs::write(&outside, "outside").unwrap();
        fs::remove_file(&main).unwrap();
        std::os::unix::fs::symlink(&outside, &main).unwrap();
        extract_to(&base).unwrap();
        assert!(FILES.iter().all(|(n, b)| fs::read(scripts_dir(&root).join(n)).unwrap() == *b));
        assert_eq!(fs::metadata(&root).unwrap().mode() & 0o777, 0o700);
        assert!(!fs::symlink_metadata(&main).unwrap().file_type().is_symlink());
        assert_eq!(fs::read_to_string(&outside).unwrap(), "outside", "不能經由連結寫到外面");
    }

    #[test]
    fn links_and_extra_files_are_refused() {
        let t = Tmp::new("refuse");
        // app 資料夾本身是連結
        let real = t.0.join("real");
        fs::create_dir(&real).unwrap();
        let link = t.0.join("linked");
        std::os::unix::fs::symlink(&real, &link).unwrap();
        assert!(extract_to(&link).unwrap_err().contains("not a real folder"));
        assert_eq!(fs::read_dir(&real).unwrap().count(), 0);
        // 上層任何人都能寫
        let open = t.0.join("open");
        fs::create_dir(&open).unwrap();
        fs::set_permissions(&open, fs::Permissions::from_mode(0o777)).unwrap();
        assert!(extract_to(&open.join("pc-cleanup")).unwrap_err().contains("writable by everyone"));
        // Python 會優先載入的東西：預先編譯的 .pyc、同名套件、擴充模組
        let base = t.0.join("pc-cleanup");
        let dir = scripts_dir(&extract_to(&base).unwrap());
        for extra in ["pcclib/__pycache__", "pcclib/cli", "pcclib/cli.abi3.so", "pcclib.py", "json"] {
            let p = dir.join(extra);
            fs::create_dir(&p).unwrap();
            assert!(extract_to(&base).unwrap_err().contains(extra), "{extra}");
            fs::remove_dir(&p).unwrap();
        }
        fs::write(dir.join(".DS_Store"), "").unwrap();
        extract_to(&base).unwrap();
    }

    /// 真的執行 Python：參數原樣傳到、結束代碼與 stderr 都帶回來，而且不會載入環境變數或目前資料夾指定的模組
    #[test]
    fn scripts_run_isolated_and_report_their_exit_code() {
        let t = Tmp::new("run");
        let root = extract_to(&t.0.join("pc-cleanup")).unwrap();
        // 測試機器一定要有 Python 3.9 以上（CI 有安裝）
        let v = run(&root, "--version", &[], "en");
        assert!(v.is_ok(), "{:?}", v.err());
        let sessions = t.0.join("sessions; echo x $(id)");
        let made = run(&root, "new-session", &[format!("--root={}", sessions.display())], "en").unwrap();
        assert_eq!(made.exit_code, 0, "{}", made.output);
        let session = PathBuf::from(&made.output);
        assert!(session.starts_with(&sessions) && session.join("baseline.json").is_file(), "{}", made.output);
        let bad = run(&root, "clear-folder", &[format!("--session-dir={}", session.display()), "--path=/".into(), "--apply".into()], "en").unwrap();
        assert_eq!(bad.exit_code, 2, "{}", bad.output);
        assert!(super::super::count_error_lines(&bad.output) >= 1, "{}", bad.output);
        // 沒有留下 __pycache__，下次仍然可以執行
        extract_to(&t.0.join("pc-cleanup")).unwrap();
    }

    /// 真的設定這些變數，再看子行程實際收到什麼（用 /usr/bin/env 印出來）
    #[test]
    fn loader_variables_are_removed() {
        // macOS 的動態連結器遇到不存在的 DYLD_INSERT_LIBRARIES 會讓測試行程自己起不來，所以用無害的 DYLD_LIBRARY_PATH
        const BAD: [&str; 6] = ["PYTHONPATH", "PYTHONHOME", "PYTHONSTARTUP", "LD_PRELOAD", "LD_LIBRARY_PATH", "DYLD_LIBRARY_PATH"];
        if crate::test_probe::rerun("scripts::imp::tests::loader_variables_are_removed", |c| {
            c.envs(BAD.map(|k| (k, "/nonexistent/pcc-test"))).env("PCC_KEPT", "yes");
        }) {
            return;
        }
        // macOS 啟動系統程式時會自己拿掉 DYLD_*，所以也直接看準備好的命令
        let mut c = Command::new("/usr/bin/env");
        clean_env(&mut c);
        let removed: HashSet<String> = c.get_envs().filter(|(_, v)| v.is_none()).map(|(k, _)| k.to_string_lossy().into_owned()).collect();
        for k in BAD.iter().filter(|k| std::env::var_os(k).is_some()) {
            assert!(removed.contains(*k), "{k}");
        }
        assert!(removed.contains("PYTHONPATH") && removed.contains("LD_PRELOAD"));
        let text = String::from_utf8(c.output().unwrap().stdout).unwrap();
        assert!(text.contains("PCC_KEPT=yes") && !text.contains("pcc-test"), "{text}");
    }

    /// 環境變數與目前資料夾裡有同名模組時都不能載入。clean_env 與 -I 各自都要擋得住，所以分開測
    #[test]
    fn planted_modules_are_not_loaded() {
        let t = Tmp::new("planted");
        let mark = t.0.join("loaded");
        // 腳本與 pcclib 自己會載入的標準函式庫與套件名稱
        for m in ["json", "argparse", "shlex", "pcclib", "pc_cleanup", "sitecustomize", "usercustomize"] {
            fs::write(t.0.join(format!("{m}.py")), format!("open({:?}, 'a').write('{m} ')\n", mark.to_string_lossy())).unwrap();
        }
        let root = extract_to(&t.0.join("pc-cleanup")).unwrap();
        let py = python::find().unwrap();
        // 先確認陷阱有效：不隔離時真的會載入
        let plain = Command::new(&py.path).args(["-B", "-c", "import json"]).env("PYTHONPATH", &t.0).current_dir(&t.0).output().unwrap();
        assert!(mark.is_file(), "{plain:?}");
        fs::remove_file(&mark).unwrap();
        // 只有 -I（沒有清環境變數，目前資料夾就是陷阱所在）
        let out = isolated_python(&py.path).arg(scripts_dir(&root)).args(["measure-free", "--lang=en"]).env("PYTHONPATH", &t.0).current_dir(&t.0).output().unwrap();
        assert!(out.status.success() && !mark.exists(), "{out:?}");
        // 正式的執行方式
        if crate::test_probe::rerun("scripts::imp::tests::planted_modules_are_not_loaded_probe", |c| {
            c.env("PCC_TEST_ROOT", &root).env("PYTHONPATH", &t.0).env("PYTHONINSPECT", "1").current_dir(&t.0);
        }) {
            assert!(!mark.exists(), "{:?}", fs::read_to_string(&mark));
        }
    }

    /// 由上一個測試在子行程裡執行；單獨執行時什麼都不做
    #[test]
    fn planted_modules_are_not_loaded_probe() {
        if let Some(root) = std::env::var_os("PCC_TEST_ROOT") {
            let r = run(Path::new(&root), "measure-free", &[], "en").unwrap();
            assert_eq!(r.exit_code, 0, "{}", r.output);
        }
    }
}
