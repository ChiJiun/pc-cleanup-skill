//! 使用者設定（存成 JSON）與 API key（存在 Windows 認證管理員、macOS 鑰匙圈或 Linux 的 Secret Service，不寫進任何檔案）。

use crate::platform::{self, KeyAction};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    pub lang: String,
    pub provider: String,
    pub model: String,
    pub base_url: String,
    pub redact: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            lang: platform::system_lang().to_string(),
            provider: "anthropic".into(),
            model: "claude-sonnet-5-5".into(),
            base_url: String::new(),
            redact: true,
        }
    }
}

fn path() -> Option<PathBuf> {
    platform::config_dir().map(|d| d.join("settings.json"))
}

pub fn load() -> Settings {
    let mut s: Settings = path().and_then(|p| std::fs::read_to_string(p).ok()).and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
    s.sanitize();
    s
}

impl Settings {
    pub fn sanitize(&mut self) {
        if self.lang != "en" {
            self.lang = "zh-TW".into();
        }
        if !crate::llm::presets().iter().any(|p| p.id == self.provider) {
            self.provider = "anthropic".into();
        }
        self.model = self.model.trim().to_string();
        self.base_url = self.base_url.trim().trim_end_matches('/').to_string();
    }
}

pub fn save(s: &Settings) -> Result<(), String> {
    let p = path().ok_or("settings folder not found")?;
    if let Some(d) = p.parent() {
        std::fs::create_dir_all(d).map_err(|e| e.to_string())?;
    }
    std::fs::write(&p, serde_json::to_string_pretty(s).map_err(|e| e.to_string())?).map_err(|e| e.to_string())
}

fn entry(provider: &str) -> keyring::Result<keyring::Entry> {
    keyring::Entry::new(platform::KEYRING_SERVICE, provider)
}

/// 先確認金鑰有地方存，再開始需要使用者操作的登入流程（登入後才發現不能存，換到的 key 就白費了）
pub fn check_key_store(zh: bool) -> Result<(), String> {
    if !platform::CHECK_KEY_STORE_FIRST {
        return Ok(());
    }
    match entry("openrouter").and_then(|e| e.get_password()) {
        Ok(_) | Err(keyring::Error::NoEntry) => Ok(()),
        Err(e) => Err(platform::key_error(&e, KeyAction::Save, zh)),
    }
}

pub fn set_key(provider: &str, key: &str, zh: bool) -> Result<(), String> {
    let key = key.trim();
    if key.is_empty() {
        return Err("empty key".into());
    }
    entry(provider).and_then(|e| e.set_password(key)).map_err(|e| platform::key_error(&e, KeyAction::Save, zh))
}

/// 沒有存過是 Ok(None)；鑰匙圈鎖住、無法使用等讀取失敗是 Err，不可當成沒有設定
pub fn get_key(provider: &str, zh: bool) -> Result<Option<String>, String> {
    stored(entry(provider).and_then(|e| e.get_password()), zh)
}

fn stored(r: keyring::Result<String>, zh: bool) -> Result<Option<String>, String> {
    match r {
        Ok(k) => Ok(Some(k).filter(|k| !k.is_empty())),
        Err(keyring::Error::NoEntry) => Ok(None),
        Err(e) => Err(platform::key_error(&e, KeyAction::Read, zh)),
    }
}

pub fn delete_key(provider: &str, zh: bool) -> Result<(), String> {
    match entry(provider).and_then(|e| e.delete_credential()) {
        Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
        Err(e) => Err(platform::key_error(&e, KeyAction::Delete, zh)),
    }
}

#[cfg(test)]
mod tests {
    /// keyring 沒有開對 feature 時會默默改用只存在記憶體的假儲存區；三個平台都必須是真的（刪除之前一直保留）
    #[test]
    fn api_keys_use_a_real_credential_store() {
        let p = keyring::default::default_credential_builder().persistence();
        assert!(matches!(p, keyring::credential::CredentialPersistence::UntilDelete));
    }

    /// 讀取失敗不能當成沒有設定
    #[test]
    fn a_locked_store_is_not_the_same_as_no_key() {
        let locked = || keyring::Error::NoStorageAccess("locked".into());
        assert_eq!(super::stored(Err(keyring::Error::NoEntry), true), Ok(None));
        assert_eq!(super::stored(Ok(String::new()), true), Ok(None));
        assert_eq!(super::stored(Ok("k".into()), true), Ok(Some("k".into())));
        assert!(super::stored(Err(locked()), true).unwrap_err().contains("不知道有沒有存過"));
        assert!(super::stored(Err(locked()), false).unwrap_err().contains("unknown whether"));
    }

    /// 給下一個測試在子行程裡執行；單獨執行時什麼都不做
    #[cfg(target_os = "linux")]
    #[test]
    fn key_store_probe() {
        if std::env::var_os("PCC_TEST_NO_KEY_STORE").is_some() {
            let e = super::set_key("openrouter", "not-a-real-key", false).unwrap_err();
            assert!(e.contains("was not saved"), "{e}");
            assert!(super::check_key_store(true).unwrap_err().contains("沒有儲存"));
            assert!(super::get_key("openrouter", false).unwrap_err().contains("it is unknown whether"));
            assert!(super::delete_key("openrouter", false).unwrap_err().contains("was not deleted"));
            println!("probe finished");
        }
    }

    /// 沒有 Secret Service 時要明確回錯誤，而且不在使用者資料夾留下任何檔案
    #[cfg(target_os = "linux")]
    #[test]
    fn without_a_secret_service_the_key_is_not_saved_anywhere() {
        let home = std::env::temp_dir().join(format!("pcc-nokeys-{}", std::process::id()));
        std::fs::create_dir(&home).unwrap();
        let mut c = std::process::Command::new(std::env::current_exe().unwrap());
        c.args(["--exact", "settings::tests::key_store_probe", "--nocapture"]).env("PCC_TEST_NO_KEY_STORE", "1").env("HOME", &home);
        c.env("DBUS_SESSION_BUS_ADDRESS", format!("unix:path={}", home.join("no-bus").display()));
        for k in ["XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"] {
            c.env_remove(k);
        }
        let out = c.output().unwrap();
        let left = std::fs::read_dir(&home).unwrap().count();
        let _ = std::fs::remove_dir_all(&home);
        let text = String::from_utf8_lossy(&out.stdout).into_owned() + &String::from_utf8_lossy(&out.stderr);
        assert!(out.status.success() && text.contains("probe finished"), "{text}");
        assert_eq!(left, 0);
    }
}
