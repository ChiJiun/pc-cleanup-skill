// Linux 與 macOS 和 Windows 不同的文字。沒有列在這裡的鍵，三個平台共用 i18n.ts 的文字。
// 每一則都要同時有 zh 與 en，佔位符要和 i18n.ts 的同名鍵相同（i18n.test.ts 會檢查）。
import type { MsgKey } from "./i18n";
import type { Platform } from "./platform";

interface Text {
  zh: string;
  en: string;
}

const unix: Partial<Record<MsgKey, Text>> = {
  "wizard.healthHint": { zh: "健康檢查約需數秒到數分鐘", en: "The health check takes from a few seconds to a few minutes" },
  "cleanup.warnA": {
    zh: "A 類項目會永久刪除、不進垃圾桶，刪除後由程式自動重建。",
    en: "Class A items are deleted permanently (not moved to the Trash); the apps rebuild them automatically.",
  },
  "cleanup.notAdmin": {
    zh: "需要管理員權限的系統項目只提供官方做法，請自行處理；不需要用 root 執行本程式。",
    en: "System items that need administrator rights are advice only, for you to handle; there is no need to run this app as root.",
  },
  "cleanup.recycleBinInfo": {
    zh: "垃圾桶目前有 {n} 個項目，共 {size}（請自行決定是否清空）。",
    en: "The Trash has {n} items, {size} in total (empty it yourself if you wish).",
  },
  "cleanup.previewDesc": {
    zh: "已先試跑，沒有刪除任何檔案。請確認下列內容；按下執行後，每一項都會再跳出確認視窗。",
    en: "A dry run was done first; nothing was deleted. Review the list below. After you press Run, a dialog will ask you to confirm each item.",
  },
  "cleanup.notReversible": {
    zh: "無法還原（永久刪除，不進垃圾桶；程式會自動重建）",
    en: "No (deleted permanently, not via the Trash; rebuilt automatically)",
  },
  "cleanup.running": {
    zh: "清理中，請在跳出的確認視窗按「確定」或「取消」…",
    en: "Cleaning. Press OK or Cancel in the confirmation dialog…",
  },
  "chat.empty": {
    zh: "可以請 AI 幫你掃描電腦、解釋結果、建議要清理什麼。任何會改動電腦的動作，都會跳出確認視窗讓你決定。",
    en: "Ask the AI to scan your computer, explain the results, and suggest what to clean. Anything that changes your computer shows a confirmation dialog first.",
  },
  "chat.suggest3": { zh: "我的磁碟快滿了，該從哪裡開始處理？", en: "My disk is almost full. Where should I start?" },
  "connect.cd.stale": {
    zh: "已加入，但指向另一個位置的程式（可能移動過或換過版本）",
    en: "Added, but it points to a program in another location (moved or a different version)",
  },
  "about.admin": { zh: "以 root 身分執行", en: "Running as root" },
};

const linux: Partial<Record<MsgKey, Text>> = {
  ...unix,
  "settings.keyHint": {
    zh: "API key 存在 Secret Service（GNOME Keyring、KDE 錢包等），儲存後無法再從這裡看到內容。系統沒有 Secret Service 時無法儲存，也不會改存成檔案。",
    en: "The API key is stored in Secret Service (GNOME Keyring, KDE Wallet, ...) and cannot be viewed here after saving. Without a Secret Service it cannot be saved, and it is never written to a file instead.",
  },
  "about.tagline": { zh: "Linux 電腦清理與健康檢查工具。", en: "A Linux computer cleanup and health check tool." },
  "python.install": {
    zh: "請用系統的套件管理工具安裝，例如在終端機執行下面其中一個指令：",
    en: "Install it with your system's package manager, for example by running one of these commands in a terminal:",
  },
  "python.commands": {
    zh: "sudo apt install python3        （Debian、Ubuntu）\nsudo dnf install python3        （Fedora）\nsudo pacman -S python           （Arch）",
    en: "sudo apt install python3        (Debian, Ubuntu)\nsudo dnf install python3        (Fedora)\nsudo pacman -S python           (Arch)",
  },
};

const macos: Partial<Record<MsgKey, Text>> = {
  ...unix,
  "settings.keyHint": {
    zh: "API key 存在 macOS 鑰匙圈，儲存後無法再從這裡看到內容。",
    en: "The API key is stored in the macOS keychain and cannot be viewed here after saving.",
  },
  "about.tagline": { zh: "Mac 清理與健康檢查工具。", en: "A Mac cleanup and health check tool." },
};

export const PLATFORM_TEXT: Record<Exclude<Platform, "windows">, Partial<Record<MsgKey, Text>>> = { linux, macos };
