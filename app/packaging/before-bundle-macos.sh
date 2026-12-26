#!/bin/bash
# tauri build 在打包前執行（見 src-tauri/tauri.macos.conf.json 的 beforeBundleCommand，目前資料夾是 app/）。
# 建置 universal 版時，Tauri 只會把主程式 pc-cleanup 合成兩種架構（tauri-cli 2.12.4 的 interface/rust/desktop.rs），
# 其他執行檔要自己合，否則打包時找不到 pc-cleanup-cli。
set -euo pipefail
[ "${TAURI_ENV_TARGET_TRIPLE:-}" = "universal-apple-darwin" ] || exit 0
out="${CARGO_TARGET_DIR:-src-tauri/target}"
lipo -create -output "$out/universal-apple-darwin/release/pc-cleanup-cli" \
  "$out/aarch64-apple-darwin/release/pc-cleanup-cli" \
  "$out/x86_64-apple-darwin/release/pc-cleanup-cli"
