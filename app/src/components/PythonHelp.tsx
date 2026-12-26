// 找不到 Python 3.9 以上時的說明（只有 Linux、macOS 會用到）。只說明安裝方法，不替使用者安裝。
import { useState } from "react";
import type { AppInfo } from "../api";
import { api } from "../backend";
import { errorText } from "../format";
import { useI18n } from "../i18n";
import { ErrorBanner, Spinner } from "./common";

/** 需要 Python，而且後端確定找不到 */
export function needsPython(info: AppInfo | null): boolean {
  return info?.python != null && !info.python.found;
}

export function PythonHelp({ onChecked }: { onChecked: (info: AppInfo) => void }) {
  const { t } = useI18n();
  const [checking, setChecking] = useState(false);
  const [stillMissing, setStillMissing] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function recheck() {
    setChecking(true);
    setError(null);
    setStillMissing(false);
    try {
      const info = await api.appInfo();
      setStillMissing(needsPython(info));
      onChecked(info);
    } catch (e) {
      setError(errorText(e));
    } finally {
      setChecking(false);
    }
  }

  return (
    <div className="page">
      <header className="page-head">
        <h1>{t("python.title")}</h1>
        <p className="muted">{t("python.why")}</p>
      </header>
      <section className="card">
        <p>{t("python.install")}</p>
        <pre>{t("python.commands")}</pre>
        <p className="muted small">{t("python.note")}</p>
        <div className="actions">
          <button type="button" className="btn-primary" onClick={recheck} disabled={checking}>
            {t("python.recheck")}
          </button>
          {checking && <Spinner />}
          {stillMissing && <span className="warn-text">{t("python.stillMissing")}</span>}
        </div>
        <ErrorBanner message={error} onClose={() => setError(null)} />
      </section>
    </div>
  );
}
