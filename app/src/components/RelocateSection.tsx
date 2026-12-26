// 搬到其他磁碟（只有 Windows 有）：列出 → 選資料夾與目的地 → 試跑 → 執行（後端會跳出原生確認視窗）。
// 已經搬走的與沒有完成的搬移可以在這裡搬回，流程相同。
import { useState } from "react";
import type { RelocateScan, ToolResult } from "../api";
import { api } from "../backend";
import { defaultRelocateParent, parseRelocateScan, relocateRequest, runStatusOf, type ItemRun, type RelocateRequest } from "../cleanup";
import { errorText, formatBytes } from "../format";
import { useI18n } from "../i18n";
import { ErrorBanner, ErrorLinesNote, Notice, OutputBox, Spinner } from "./common";

type Phase = "idle" | "scanning" | "previewing" | "applying";

export function RelocateSection({ disabled, onBusyChange }: { disabled: boolean; onBusyChange: (busy: boolean) => void }) {
  const { t } = useI18n();
  const [phase, setPhaseState] = useState<Phase>("idle");
  const [scan, setScan] = useState<RelocateScan | null>(null);
  const [scanResult, setScanResult] = useState<ToolResult | null>(null);
  const [selected, setSelected] = useState("");
  const [parent, setParent] = useState("");
  // 試跑成功的內容；執行時用同一份參數，改了選項就要重新試跑
  const [preview, setPreview] = useState<{ request: RelocateRequest; result: ToolResult } | null>(null);
  const [apply, setApply] = useState<ItemRun | null>(null);
  const [error, setError] = useState<string | null>(null);
  const busy = disabled || phase !== "idle";

  function setPhase(p: Phase) {
    setPhaseState(p);
    onBusyChange(p !== "idle");
  }

  async function runScan() {
    setPhase("scanning");
    setError(null);
    setPreview(null);
    try {
      const r = await api.runTool("relocate_scan");
      setScanResult(r);
      const s = r.ok ? parseRelocateScan(r.data) : null;
      setScan(s);
      setSelected("");
      if (s) setParent((p) => p || defaultRelocateParent(s));
      else setError(r.output || t("common.failedNoOutput"));
    } catch (e) {
      setError(errorText(e));
    } finally {
      setPhase("idle");
    }
  }

  async function runPreview(request: RelocateRequest) {
    setPhase("previewing");
    setError(null);
    setPreview(null);
    setApply(null);
    try {
      const r = await api.runTool(request.tool, request.args);
      if (r.ok) setPreview({ request, result: r });
      else setError(r.output || t("common.failedNoOutput"));
    } catch (e) {
      setError(errorText(e));
    } finally {
      setPhase("idle");
    }
  }

  async function runApply() {
    if (!preview) return;
    setPhase("applying");
    setError(null);
    let run: ItemRun;
    try {
      const r = await api.runTool(preview.request.tool, { ...preview.request.args, apply: true });
      run = { status: runStatusOf(r), result: r };
    } catch (e) {
      run = { status: "failed", error: errorText(e) };
    }
    // 執行過就要重新列出：已搬走的項目不能再選
    if (run.status !== "cancelled") await runScan();
    setApply(run);
    setPhase("idle");
  }

  const candidates = scan?.items.filter((i) => i.Status === "candidate") ?? [];
  const moved = scan?.items.filter((i) => i.Status === "moved") ?? [];
  const usable = scan?.destinations.filter((d) => d.Usable) ?? [];
  const undoButton = (record: string) => (
    <button type="button" className="btn btn-sm" disabled={busy} onClick={() => runPreview({ tool: "relocate_undo", args: { record } })}>
      {t("relocate.undo")}
    </button>
  );

  return (
    <>
      <p className="muted">{t("relocate.desc")}</p>
      <div className="actions">
        <button type="button" className="btn-primary" disabled={busy} onClick={() => { setApply(null); void runScan(); }}>
          {scan ? t("relocate.rescan") : t("relocate.scan")}
        </button>
        {phase === "scanning" && <Spinner label={t("relocate.scanning")} />}
      </div>
      <ErrorLinesNote result={scanResult} />

      {scan && scan.unfinished.length > 0 && (
        <Notice kind="warn">
          <div>{t("relocate.unfinished")}</div>
          {scan.unfinished.map((u) => (
            <div key={u.Record} className="actions">
              <span className="path">{`${u.Source} → ${u.Dest} (${u.State})`}</span>
              {undoButton(u.Record)}
            </div>
          ))}
        </Notice>
      )}

      {scan && moved.length > 0 && (
        <>
          <h3>{t("relocate.movedTitle")}</h3>
          {moved.map((m) => (
            <div key={m.Path} className="actions">
              <span className="path">{`${m.Path} → ${m.Target}`}</span>
              {!m.TargetExists && <span className="warn-text">{t("relocate.targetMissing")}</span>}
              {m.Record && undoButton(m.Record)}
            </div>
          ))}
        </>
      )}

      {scan && candidates.length === 0 && <p className="muted">{t("relocate.nothing")}</p>}
      {scan && candidates.length > 0 && (
        <>
          <div className="table-wrap table-scroll">
            <table className="table">
              <thead>
                <tr>
                  <th className="col-check" />
                  <th>{t("relocate.colFolder")}</th>
                  <th className="num">{t("cleanup.colSize")}</th>
                  <th>{t("relocate.colNote")}</th>
                </tr>
              </thead>
              <tbody>
                {candidates.map((c) => (
                  <tr key={c.Path}>
                    <td className="col-check">
                      <input
                        type="radio"
                        name="relocate-item"
                        checked={selected === c.Path}
                        disabled={busy || c.RunningApps.length > 0}
                        onChange={() => { setSelected(c.Path); setPreview(null); setApply(null); }}
                        aria-label={c.Path}
                      />
                    </td>
                    <td>
                      <div className="cell-title">{c.Name}</div>
                      <div className="path" title={c.Path}>{c.Path}</div>
                    </td>
                    <td className="num">{formatBytes(c.Bytes)}</td>
                    <td className="small">
                      {c.RunningApps.length > 0 && <div className="warn-text">{t("cleanup.closeFirst", { apps: c.RunningApps.join("、") })}</div>}
                      {c.Official && t("relocate.official", { how: c.Official })}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {usable.length === 0 ? (
            <Notice kind="warn">{t("relocate.noDrive")}</Notice>
          ) : (
            <>
              <p className="small muted">{t("relocate.drives", { list: usable.map((d) => `${d.Drive} ${formatBytes(d.FreeBytes)}`).join("、") })}</p>
              <div className="form-row">
                <label htmlFor="relocate-parent">{t("relocate.parent")}</label>
                <input id="relocate-parent" type="text" value={parent} disabled={busy} spellCheck={false} onChange={(e) => { setParent(e.target.value); setPreview(null); }} />
              </div>
              <div className="actions">
                <button type="button" className="btn" disabled={busy || !selected || !parent.trim()} onClick={() => runPreview(relocateRequest(selected, parent))}>
                  {t("relocate.preview")}
                </button>
              </div>
            </>
          )}
        </>
      )}
      {phase === "previewing" && <Spinner label={t("relocate.previewing")} />}

      {preview && (
        <div className="confirm-panel">
          <OutputBox text={preview.result.output} open />
          <p className="small">{t(preview.request.tool === "relocate_undo" ? "relocate.undoWarning" : "relocate.applyWarning")}</p>
          <div className="actions">
            <button type="button" className="btn-danger" disabled={busy} onClick={runApply}>
              {t(preview.request.tool === "relocate_undo" ? "relocate.undo" : "relocate.apply")}
            </button>
            {phase === "applying" && <Spinner label={t("relocate.applying")} />}
          </div>
        </div>
      )}
      {apply && (
        <div className="result-block">
          <Notice kind={apply.status === "ok" ? "ok" : apply.status === "cancelled" ? "info" : "error"}>
            {apply.status === "ok" ? t("relocate.done") : apply.status === "cancelled" ? t("relocate.cancelled") : apply.error ?? t("relocate.failed")}
          </Notice>
          <ErrorLinesNote result={apply.result} />
          {apply.result && <OutputBox text={apply.result.output} open />}
        </div>
      )}
      <ErrorBanner message={error} onClose={() => setError(null)} />
    </>
  );
}
