import React from "react";
import ReactDOM from "react-dom/client";
import App from "./App";
import type { AppInfo, Settings } from "./api";
import { api, initBackend, isUsingMock } from "./backend";
import { errorText } from "./format";
import { I18nProvider, detectLang } from "./i18n";
import { platformFromUserAgent } from "./platform";

async function boot() {
  await initBackend();
  let settings: Settings | null = null;
  let error: string | null = null;
  try {
    settings = await api.getSettings();
  } catch (e) {
    error = errorText(e);
  }
  // Linux、macOS 要先知道有沒有 Python 才能決定第一個畫面；Windows 不需要，啟動時不多做這一步
  const guess = platformFromUserAgent(navigator.userAgent);
  let info: AppInfo | null = null;
  if (guess !== "windows" || isUsingMock()) {
    try {
      info = await api.appInfo();
    } catch (e) {
      error ??= errorText(e);
    }
  }
  const platform = info?.platform ?? guess;
  const lang = settings?.lang === "en" || settings?.lang === "zh-TW" ? settings.lang : detectLang();
  document.documentElement.lang = lang;

  ReactDOM.createRoot(document.getElementById("root") as HTMLElement).render(
    <React.StrictMode>
      <I18nProvider initial={lang} platform={platform}>
        <App initialSettings={settings} initialInfo={info} initialError={error} />
      </I18nProvider>
    </React.StrictMode>,
  );
}

void boot();
