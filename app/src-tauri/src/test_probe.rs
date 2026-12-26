//! 測試用：需要改環境變數、家目錄或目前資料夾的測試，在子行程裡重跑自己，不影響同時執行的其他測試。

use std::process::Command;

const CHILD: &str = "PCC_TEST_CHILD";

/// 在子行程裡重跑名稱是 test 的測試，並由 setup 設定它的環境。
/// 回傳 true：目前是外層，子行程已經通過，直接 return；false：目前就在子行程裡，繼續做檢查。
pub fn rerun(test: &str, setup: impl FnOnce(&mut Command)) -> bool {
    if std::env::var_os(CHILD).is_some_and(|v| v == test) {
        return false;
    }
    let mut c = Command::new(std::env::current_exe().unwrap());
    c.args(["--exact", test, "--nocapture"]).env(CHILD, test);
    setup(&mut c);
    let out = c.output().unwrap();
    let text = String::from_utf8_lossy(&out.stdout).into_owned() + &String::from_utf8_lossy(&out.stderr);
    // 名稱打錯時會是「0 個測試、成功」，所以要確認真的跑了一個
    assert!(out.status.success() && text.contains("1 passed"), "{test}: {text}");
    true
}
