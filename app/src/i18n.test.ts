import { describe, expect, it } from "vitest";
import { MESSAGE_KEYS, translate } from "./i18n";

const placeholders = (s: string) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort();

describe("i18n", () => {
  it("Linux、macOS 的文字：佔位符和 Windows 相同，而且不出現 Windows 專有的名詞", () => {
    for (const platform of ["linux", "macos"] as const) {
      for (const lang of ["zh-TW", "en"] as const) {
        for (const k of MESSAGE_KEYS) {
          const s = translate(lang, k, undefined, platform);
          expect(s.trim(), k).not.toBe("");
          expect(placeholders(s), k).toEqual(placeholders(translate(lang, k)));
          // 檔案整理與搬到其他磁碟只有 Windows 有，其他平台不會顯示
          if (!k.startsWith("organize.") && !k.startsWith("relocate.")) expect(s, `${platform} ${k}`).not.toMatch(/Windows|資源回收筒|Recycle Bin|PowerShell|認證管理員|C 槽|C: drive|\bexe\b/);
        }
      }
    }
  });
  it("金鑰存放位置與 Python 安裝方法依平台不同", () => {
    expect(translate("zh-TW", "settings.keyHint", undefined, "windows")).toContain("Windows 認證管理員");
    expect(translate("zh-TW", "settings.keyHint", undefined, "macos")).toContain("鑰匙圈");
    expect(translate("en", "settings.keyHint", undefined, "linux")).toContain("Secret Service");
    expect(translate("en", "python.commands", undefined, "linux")).toContain("apt install python3");
    expect(translate("en", "python.commands", undefined, "macos")).toContain("xcode-select --install");
  });
  it("每則訊息兩種語言都有內容", () => {
    for (const k of MESSAGE_KEYS) {
      expect(translate("zh-TW", k).trim(), k).not.toBe("");
      expect(translate("en", k).trim(), k).not.toBe("");
    }
  });
  it("兩種語言的佔位符相同，換語言時不會漏掉數字或名稱", () => {
    for (const k of MESSAGE_KEYS) {
      expect(placeholders(translate("en", k)), k).toEqual(placeholders(translate("zh-TW", k)));
    }
  });
  it("非本機 http 的地端模型位址：說明除了 https 以外的做法（Ollama／LM Studio 本身沒有 https）", () => {
    for (const lang of ["zh-TW", "en"] as const) {
      const s = translate(lang, "connect.local.unsupported");
      expect(s, lang).toContain("https");
      expect(s, lang).toContain("SSH");
      expect(s, lang).toContain("http://localhost:");
    }
  });
  it("translate 代入變數，未提供的佔位符保持原樣", () => {
    expect(translate("en", "cleanup.methodOld", { days: 7 })).toContain("7");
    expect(translate("zh-TW", "summary.uptime", {})).toContain("{h}");
  });
});
