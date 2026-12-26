import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import type { AppInfo } from "./api";
import { PythonHelp, needsPython } from "./components/PythonHelp";
import { ToolCard } from "./components/ToolCard";
import { I18nProvider } from "./i18n";
import { platformFromUserAgent } from "./platform";

describe("平台判斷", () => {
  it("從 user agent 判斷；認不得時當成 Windows（原本的行為）", () => {
    expect(platformFromUserAgent("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Edg/130.0")).toBe("windows");
    expect(platformFromUserAgent("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/605.1.15")).toBe("linux");
    expect(platformFromUserAgent("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15")).toBe("macos");
    expect(platformFromUserAgent("")).toBe("windows");
  });
});

describe("沒有 Python 時的說明", () => {
  const info = (python: AppInfo["python"]) => ({ python }) as AppInfo;
  it("只有後端明確說找不到時才顯示（Windows 不需要 Python）", () => {
    expect(needsPython(null)).toBe(false);
    expect(needsPython(info(null))).toBe(false);
    expect(needsPython(info({ found: true, path: "/usr/bin/python3", version: "3.12" }))).toBe(false);
    expect(needsPython(info({ found: false, path: null, version: null }))).toBe(true);
  });
  it("說明安裝方法，並表明不會自動安裝", () => {
    const html = (lang: "en" | "zh-TW", platform: "linux" | "macos") =>
      renderToStaticMarkup(createElement(I18nProvider, { initial: lang, platform, children: createElement(PythonHelp, { onChecked: () => {} }) }));
    expect(html("zh-TW", "linux")).toContain("sudo apt install python3");
    expect(html("zh-TW", "linux")).toContain("不會自動安裝");
    expect(html("en", "macos")).toContain("xcode-select --install");
    expect(html("en", "macos")).toContain("never installs anything");
  });
});

describe("沒有取得確認時的說明", () => {
  it("視窗開不起來不能說成使用者取消", () => {
    const card = (outcome?: string) =>
      renderToStaticMarkup(
        createElement(ToolCard, {
          call: { id: "1", name: "clear_folder", arguments: {} },
          run: { status: "cancelled", result: { ok: false, cancelled: true, outcome, exitCode: 0, errorLines: 0, output: "x", data: null } },
        }),
      );
    expect(card()).toContain("使用者在確認視窗取消");
    expect(card("cancelled")).toContain("使用者在確認視窗取消");
    expect(card("not-confirmed")).toContain("沒有取得使用者確認");
  });
});
