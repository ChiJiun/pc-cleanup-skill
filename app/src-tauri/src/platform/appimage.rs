//! 從 AppImage 執行時的差異。AppImage 啟動時把自己掛載在暫時的資料夾（$TMPDIR/.mount_XXXX），程式從那裡執行，結束後就不見；
//! 啟動程式還會改目前資料夾，並設定一批指向掛載點的環境變數（LD_LIBRARY_PATH、GTK_PATH、PYTHONHOME、PATH 等）。
//!
//! - 要寫進其他程式設定檔的是使用者的 AppImage 檔案，不是掛載點裡的執行檔（見 file）。
//! - 啟動系統上的程式（Python、瀏覽器）時要拿掉指向掛載點的變數，否則它們會載入 AppImage 裡的舊函式庫（見 without_mount）。
//! - 確認視窗不沿用繼承來的 GTK 變數，改成由掛載點推算（見 gtk_env）。
//!
//! 掛載點只由自己的執行檔位置判斷，不看 APPDIR 等環境變數：那些變數誰都能設。

use std::ffi::{OsStr, OsString};
use std::io::Read;
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::Command;

/// 執行檔在 AppImage 的暫時資料夾裡時，回傳那個資料夾（底下有 usr/bin/）
pub fn root_of(exe: &Path) -> Option<PathBuf> {
    let root = exe.parent()?.parent()?.parent()?;
    let name = root.file_name()?.to_str()?;
    let in_bin = exe.parent()?.ends_with("usr/bin");
    (in_bin && (name.starts_with(".mount_") || name.starts_with("appimage_extracted_"))).then(|| root.to_path_buf())
}

/// 目前是從 AppImage 執行時，它的暫時資料夾
pub fn root() -> Option<PathBuf> {
    root_of(&std::env::current_exe().ok()?)
}

/// 使用者的 AppImage 檔案。claimed 是環境變數 APPIMAGE，誰都能設，所以每一項都確認過才用；不能確定就是 None：
/// - 完整路徑、真的是 AppImage（檔頭有標記）、可以執行，而且別人不能改它的內容；
/// - 目前使用者正在執行它：AppImage 執行期間，負責掛載的行程一直是從這個檔案啟動的（proc 是 /proc）。
pub fn file(claimed: Option<&OsStr>, uid: u32, proc: &Path) -> Option<PathBuf> {
    let p = std::fs::canonicalize(Path::new(claimed?)).ok().filter(|_| Path::new(claimed.unwrap_or_default()).is_absolute())?;
    let m = std::fs::metadata(&p).ok()?;
    if !m.is_file() || !(m.uid() == uid || m.uid() == 0) || m.mode() & 0o022 != 0 || m.mode() & 0o111 == 0 {
        return None;
    }
    // https://github.com/AppImage/AppImageSpec/blob/master/draft.md#type-2-image-format ：ELF 檔頭的第 8 個位元組起是 AI\x02
    let mut head = [0u8; 11];
    std::fs::File::open(&p).ok()?.read_exact(&mut head).ok()?;
    if !head.starts_with(b"\x7fELF") || !head.ends_with(b"AI\x02") {
        return None;
    }
    let running = std::fs::read_dir(proc).ok()?.flatten().filter(|e| e.file_name().as_bytes().iter().all(u8::is_ascii_digit)).any(|e| {
        std::fs::metadata(e.path()).is_ok_and(|m| m.uid() == uid) && std::fs::read_link(e.path().join("exe")).is_ok_and(|x| x == p)
    });
    running.then_some(p)
}

/// 從 value（冒號分隔的清單，或單一路徑）拿掉掛載點底下的項目。沒有這種項目時回傳 None；全部拿掉就是空字串
fn strip(value: &OsStr, root: &Path) -> Option<OsString> {
    let all: Vec<&[u8]> = value.as_bytes().split(|b| *b == b':').collect();
    let kept: Vec<&[u8]> = all.iter().copied().filter(|x| !Path::new(OsStr::from_bytes(x)).starts_with(root)).collect();
    if kept.len() == all.len() {
        return None;
    }
    let kept: Vec<&[u8]> = kept.into_iter().filter(|x| !x.is_empty()).collect();
    Some(OsString::from_vec(kept.join(&b':')))
}

/// 要啟動 AppImage 以外的程式：環境變數恢復成沒有 AppImage 的樣子
pub fn without_mount(cmd: &mut Command, root: &Path) {
    for (k, v) in std::env::vars_os() {
        match strip(&v, root) {
            Some(rest) if rest.is_empty() => cmd.env_remove(&k),
            Some(rest) => cmd.env(&k, rest),
            None => continue,
        };
    }
    // 不是路徑，但也是 AppImage 設定的
    for k in ["APPIMAGE", "ARGV0", "OWD", "GTK_THEME", "PYTHONDONTWRITEBYTECODE"] {
        cmd.env_remove(k);
    }
}

/// 確認視窗要用的 GTK 變數：模組、圖示解碼器、輸入法與 schema 只從掛載點（唯讀，內容就是使用者下載的那個檔案）載入，
/// 不會混用系統上版本不同的模組。路徑和 Tauri 的 linuxdeploy-plugin-gtk.sh 相同
pub fn gtk_env(root: &Path) -> Vec<(&'static str, OsString)> {
    let lib = root.join("usr/lib");
    let mut env: Vec<(&'static str, OsString)> = vec![("GTK_EXE_PREFIX", root.join("usr").into()), ("GTK_DATA_PREFIX", root.into())];
    for (k, p) in [
        ("GTK_PATH", lib.join("gtk-3.0")),
        ("GTK_IM_MODULE_FILE", lib.join("gtk-3.0/3.0.0/immodules.cache")),
        ("GDK_PIXBUF_MODULE_FILE", lib.join("gdk-pixbuf-2.0/2.10.0/loaders.cache")),
        ("GIO_MODULE_DIR", lib.join("gio/modules")),
        ("GSETTINGS_SCHEMA_DIR", root.join("usr/share/glib-2.0/schemas")),
    ] {
        // 就算不存在也要設定：不設定時 GTK 會改用編譯時的系統路徑
        env.push((k, p.into()));
    }
    let mut data = root.join("usr/share").into_os_string();
    data.push(":/usr/local/share:/usr/share");
    env.push(("XDG_DATA_DIRS", data));
    env
}

/// AppImage 的啟動程式會把目前資料夾改到掛載點裡，命令列的相對路徑就對不上。換回使用者執行時的資料夾
pub fn restore_current_dir() {
    if root().is_some()
        && let Some(d) = std::env::var_os("OWD").map(PathBuf::from).filter(|d| d.is_absolute())
    {
        let _ = std::env::set_current_dir(d);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn the_mount_is_recognised_from_the_executable_only() {
        for (exe, want) in [
            ("/tmp/.mount_PC Clexyz/usr/bin/pc-cleanup", Some("/tmp/.mount_PC Clexyz")),
            ("/run/user/1000/.mount_a/usr/bin/pc-cleanup-cli", Some("/run/user/1000/.mount_a")),
            ("/tmp/appimage_extracted_0a/usr/bin/pc-cleanup", Some("/tmp/appimage_extracted_0a")),
            ("/usr/bin/pc-cleanup", None),
            ("/home/a/squashfs-root/usr/bin/pc-cleanup", None),
            ("/tmp/.mount_a/pc-cleanup", None),
        ] {
            assert_eq!(root_of(Path::new(exe)), want.map(PathBuf::from), "{exe}");
        }
    }

    #[test]
    fn only_a_running_private_appimage_is_accepted() {
        let t = std::fs::canonicalize(std::env::temp_dir()).unwrap().join(format!("pcc-appimage-{}", std::process::id()));
        let (img, proc) = (t.join("PC Cleanup.AppImage"), t.join("proc"));
        std::fs::create_dir_all(proc.join("42")).unwrap();
        std::fs::create_dir_all(proc.join("self")).unwrap();
        let mode = |m: u32| std::fs::set_permissions(&img, std::fs::Permissions::from_mode(m)).unwrap();
        let uid = crate::platform::euid();
        let get = |p: &Path| file(Some(p.as_os_str()), uid, &proc);
        std::fs::write(&img, b"\x7fELF\x02\x01\x01\0AI\x02rest").unwrap();
        mode(0o755);
        assert_eq!(get(&img), None, "沒有正在執行");
        std::os::unix::fs::symlink(&img, proc.join("self/exe")).unwrap();
        assert_eq!(get(&img), None, "/proc/self 不是行程代號");
        std::os::unix::fs::symlink(&img, proc.join("42/exe")).unwrap();
        assert_eq!(get(&img), Some(img.clone()));
        // 經由連結指定時，寫入的是實際檔案
        std::os::unix::fs::symlink(&img, t.join("link")).unwrap();
        assert_eq!(get(&t.join("link")), Some(img.clone()));
        assert_eq!(file(None, uid, &proc), None);
        assert_eq!(get(Path::new("PC Cleanup.AppImage")), None, "相對路徑");
        assert_eq!(file(Some(img.as_os_str()), uid + 1, &proc), None, "別人的檔案");
        for m in [0o775, 0o757, 0o644] {
            mode(m);
            assert_eq!(get(&img), None, "{m:o}");
        }
        mode(0o755);
        std::fs::write(&img, b"\x7fELF\x02\x01\x01\0\0\0\0rest").unwrap();
        assert_eq!(get(&img), None, "不是 AppImage");
        std::fs::remove_dir_all(&t).unwrap();
    }

    #[test]
    fn values_pointing_into_the_mount_are_removed() {
        let s = |v: &str| strip(OsStr::new(v), Path::new("/tmp/.mount_x")).map(|x| x.into_string().unwrap());
        assert_eq!(s("/tmp/.mount_x/usr/bin/:/tmp/.mount_x/bin/:/usr/bin:/bin").as_deref(), Some("/usr/bin:/bin"));
        assert_eq!(s("/tmp/.mount_x/usr/lib/:/tmp/.mount_x/lib/:").as_deref(), Some(""));
        assert_eq!(s("/tmp/.mount_x").as_deref(), Some(""));
        assert_eq!(s("/tmp/.mount_xy:/usr/share"), None);
        assert_eq!(s("zh_TW.UTF-8"), None);
    }

    #[test]
    fn dialog_modules_come_from_the_mount() {
        let root = Path::new("/tmp/.mount_x");
        for (k, v) in gtk_env(root) {
            assert!(Path::new(&v).starts_with(root), "{k}={v:?}");
        }
    }
}
