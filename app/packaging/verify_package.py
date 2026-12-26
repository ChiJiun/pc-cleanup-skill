"""檢查打包後的程式（安裝檔、AppImage、.app 裡的執行檔），不需要人按任何按鈕。給 CI 使用，也可以在自己的電腦執行。

  python verify_package.py --app <pc-cleanup 的路徑> [--cli <pc-cleanup-cli 的路徑>] --version 0.2.0
      [--command <預期寫進 MCP 設定的路徑> | --no-command] [--gui] [--screenshots <資料夾>]

沒有給 --cli 時用「<app> --cli」。檢查項目：
  --version、CLI 的 list-tools、MCP 的 initialize 與 tools/list、唯讀掃描、
  要求執行但沒有人按「確定」時不執行、mcp-config 寫出的路徑、（--gui）主視窗開得起來而且沒有馬上結束。
所有資料都在這個程式自己建立的暫存資料夾裡；Linux、macOS 用假的家目錄。
"""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

WINDOWS = os.name == "nt"
LINUX = sys.platform.startswith("linux")
NAME = "pc-cleanup"


def check(ok: bool, what: str, detail: object = "") -> None:
    print(("通過：" if ok else "失敗：") + what, flush=True)
    if not ok:
        raise SystemExit(f"{what}\n{detail}")


class Package:
    def __init__(self, a: argparse.Namespace, tmp: pathlib.Path) -> None:
        self.a, self.tmp = a, tmp
        self.cli_cmd = [a.cli] if a.cli else [a.app, "--cli"]
        self.home = tmp / "home"
        self.home.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("XDG_") or k in ("XDG_RUNTIME_DIR", "XDG_SESSION_TYPE")}
        if WINDOWS:
            self.env["PCC_SESSIONS_ROOT"] = str(tmp / "sessions")
        else:
            self.env["HOME"] = str(self.home)

    def cli(self, *args: str, timeout: int = 900) -> tuple[dict, int]:
        r = subprocess.run([*self.cli_cmd, *args, "--lang", "en"], env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout, cwd=self.tmp)
        try:
            return json.loads(r.stdout.decode("utf-8")), r.returncode
        except ValueError:
            raise SystemExit(f"stdout 不是 JSON（結束代碼 {r.returncode}）：{r.stdout!r}\n{r.stderr!r}")

    def version(self) -> None:
        for exe in filter(None, (self.a.app, self.a.cli)):
            r = subprocess.run([exe, "--version"], env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=120)
            check((r.returncode, r.stdout.decode().strip()) == (0, f"{NAME} {self.a.version}"), f"--version：{exe}", r)

    def tools(self) -> None:
        v, code = self.cli("list-tools")
        self.names = {t["name"] for t in v["tools"]}
        check(code == 0 and len(self.names) >= 15 and ("organize_plan" in self.names) == WINDOWS, f"list-tools：{len(self.names)} 個", v)

    def mcp(self) -> None:
        p = subprocess.Popen([self.a.app, "--mcp", "--lang", "en"], env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        try:
            def ask(i: int, method: str, params: dict) -> dict:
                p.stdin.write((json.dumps({"jsonrpc": "2.0", "id": i, "method": method, "params": params}) + "\n").encode())
                p.stdin.flush()
                return json.loads(p.stdout.readline())["result"]

            r = ask(1, "initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "verify", "version": "0"}})
            check((r["serverInfo"]["name"], r["serverInfo"]["version"]) == (NAME, self.a.version), "MCP initialize", r)
            names = {t["name"] for t in ask(2, "tools/list", {})["tools"]}
            check(names == self.names, "MCP tools/list 和 CLI 相同", names ^ self.names)
            p.stdin.close()
            check(p.wait(60) == 0, "MCP 用戶端關閉後自己結束")
        finally:
            if p.poll() is None:
                p.kill()

    def mcp_config(self) -> None:
        v, code = self.cli("mcp-config")
        if self.a.no_command:
            check(code == 1 and not v["ok"], "暫時的位置不寫進 MCP 設定", v)
            print("  " + v["error"])
        elif self.a.command:
            got = v.get("config", {}).get("mcpServers", {}).get(NAME, {})
            check(code == 0 and got == {"command": self.a.command, "args": ["--mcp"]}, f"mcp-config 的路徑：{self.a.command}", v)

    def scan(self) -> str:
        v, code = self.cli("scan_overview")
        check(code == 0 and v["ok"], "唯讀掃描 scan_overview", v)
        return v["sessionDir"]

    def refusal(self, session: str) -> None:
        """要求執行，但沒有人按「確定」。"""
        if WINDOWS:
            root = self.tmp / "files"
            root.mkdir()
            victim = root / "a.txt"
            victim.write_text("x")
            os.utime(victim, (time.time() - 86400,) * 2)  # 剛改過的檔案不會排進計畫
            v, code = self.cli("organize_plan", "--session", session, "--json", json.dumps({"root": str(root)}))
            check(code == 0 and v["data"]["rows"], "organize_plan", v)
            tool, args = "organize_apply", {"plan": v["data"]["planFile"], "apply": True}
        else:
            for d in (".cache/pip/http", "Library/Caches/pip/http"):
                (self.home / d).mkdir(parents=True)
                (self.home / d / "a").write_bytes(b"x" * 300_000)
            victim = self.home / ("Library/Caches" if sys.platform == "darwin" else ".cache") / "pip/http/a"
            v, code = self.cli("scan_cleanup_targets", "--session", session)
            check(code == 0, "唯讀掃描 scan_cleanup_targets", v)
            path = str(victim.parent.parent)
            v, code = self.cli("clear_folder", "--session", session, "--json", json.dumps({"path": path}))
            check(code == 0 and v["ok"] and victim.is_file(), "clear_folder 試跑", v)
            tool, args = "clear_folder", {"path": path, "apply": True}
        out = open(self.tmp / "refusal.json", "w+b")
        p = subprocess.Popen([*self.cli_cmd, tool, "--session", session, "--json", json.dumps(args), "--lang", "en"], env=self.env, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.DEVNULL)
        try:
            if WINDOWS:
                # MessageBoxW 沒有逾時：還在等代表沒有自己當成同意
                time.sleep(15)
                out.seek(0)
                check(p.poll() is None, "確認視窗在等使用者", out.read().decode(errors="replace"))
                self.screenshot("dialog")
                p.kill()
                p.wait(30)
            else:
                pid = self.dialog_pid(p)
                time.sleep(4)
                check(pid is not None and running(pid), "確認視窗開著，在等使用者（開不起來的話會馬上結束）")
                self.screenshot("dialog")
                if LINUX:
                    self.dialog_environment(pid)
                os.kill(pid, 9)
                code = p.wait(60)
                out.seek(0)
                v = json.loads(out.read())
                check((code, v["ok"], v["outcome"]) == (3, False, "not-confirmed"), "視窗被結束時當成拒絕", v)
        finally:
            if p.poll() is None:
                p.kill()
            out.close()
        check(victim.is_file(), "沒有人按「確定」，檔案原封不動")
        if LINUX:
            env = {k: v for k, v in self.env.items() if k not in ("DISPLAY", "WAYLAND_DISPLAY")}
            r = subprocess.run([*self.cli_cmd, tool, "--session", session, "--json", json.dumps(args), "--lang", "en"], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=300)
            v = json.loads(r.stdout)
            check((r.returncode, v["outcome"]) == (3, "not-confirmed") and victim.is_file(), "沒有圖形環境時拒絕", v)

    @staticmethod
    def dialog_pid(p: subprocess.Popen) -> int | None:
        """p 的子孫行程裡，顯示確認視窗的那一個。"""
        for _ in range(600):
            if p.poll() is not None:
                return None
            rows = [x.split(None, 2) for x in subprocess.run(["ps", "-axo", "pid=,ppid=,args="], stdout=subprocess.PIPE).stdout.decode(errors="replace").splitlines()]
            family = {p.pid}
            for _ in range(5):
                family |= {int(r[0]) for r in rows if int(r[1]) in family}
            for r in rows:
                if int(r[0]) in family and len(r) == 3 and r[2].endswith("--confirm-dialog"):
                    return int(r[0])
            time.sleep(0.1)
        return None

    @staticmethod
    def dialog_environment(pid: int) -> None:
        """視窗行程收到的環境變數與載入的函式庫。AppImage 裡 GTK 的模組只能來自掛載點。"""
        env = dict(x.split("=", 1) for x in pathlib.Path(f"/proc/{pid}/environ").read_bytes().decode().split("\0") if "=" in x)
        exe = os.readlink(f"/proc/{pid}/exe")
        root = exe[: -len("/usr/bin/" + os.path.basename(exe))] if "/.mount_" in exe or "/appimage_extracted_" in exe else None
        print("  執行檔：" + exe)
        for k, v in sorted(env.items()):
            print(f"  {k}={v}")
        bad = [k for k in env if k.startswith(("LD_", "PYTHON", "APP")) or k in ("GTK_MODULES", "GTK_THEME", "PATH", "GTK3_MODULES")]
        check(not bad, "視窗行程沒有收到會改變載入內容的變數", bad)
        libs = sorted({x.split(None, 5)[5] for x in pathlib.Path(f"/proc/{pid}/maps").read_text().splitlines() if ".so" in x and len(x.split(None, 5)) == 6})
        plugins = [x for x in libs if any(d in x for d in ("/gtk-3.0/", "/gio/modules/", "/gdk-pixbuf-2.0/", "/libgtk-3", "/libgdk-3", "/libgdk_pixbuf", "/libgio-", "/immodules/"))]
        for x in plugins:
            print("  載入：" + x)
        if root:
            check(plugins and all(x.startswith(root + "/") for x in plugins), "GTK 與它的模組都來自 AppImage 裡面", root)

    def gui(self) -> None:
        log = open(self.tmp / "gui.log", "w+b")
        p = subprocess.Popen([self.a.app], env=self.env, stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        try:
            time.sleep(15)
            self.screenshot("window")
            alive = p.poll() is None
            log.seek(0)
            text = log.read().decode(errors="replace")
            print("  輸出：" + text[-3000:])
            check(alive, "主視窗開啟 15 秒後仍在執行", p.returncode)
        finally:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(20)
                except subprocess.TimeoutExpired:
                    p.kill()
            log.close()

    def screenshot(self, name: str) -> None:
        """留下畫面給人看；拍不到不算失敗。"""
        if not self.a.screenshots:
            return
        d = pathlib.Path(self.a.screenshots)
        d.mkdir(parents=True, exist_ok=True)
        f = str(d / f"{self.a.label}-{name}.png")
        if WINDOWS:
            ps = ("Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $i=New-Object Drawing.Bitmap $b.Width,$b.Height;"
                  f"[Drawing.Graphics]::FromImage($i).CopyFromScreen(0,0,0,0,$i.Size); $i.Save('{f}')")
            cmd = ["powershell", "-NoProfile", "-Command", ps]
        else:
            cmd = ["import", "-window", "root", f] if LINUX else ["screencapture", "-x", f]
        try:
            subprocess.run(cmd, timeout=60, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except (OSError, subprocess.TimeoutExpired) as e:
            print(f"  沒有拍到畫面：{e}")


def running(pid: int) -> bool:
    return subprocess.run(["ps", "-p", str(pid), "-o", "stat="], stdout=subprocess.PIPE).stdout.strip()[:1] not in (b"", b"Z")


def main() -> None:
    if WINDOWS:
        sys.stdout.reconfigure(encoding="utf-8")
    p = argparse.ArgumentParser()
    p.add_argument("--app", required=True)
    p.add_argument("--cli")
    p.add_argument("--version", required=True)
    p.add_argument("--command")
    p.add_argument("--no-command", action="store_true")
    p.add_argument("--gui", action="store_true")
    p.add_argument("--quick", action="store_true", help="只檢查 --version、CLI、MCP 與 mcp-config")
    p.add_argument("--screenshots")
    p.add_argument("--label", default="package")
    a = p.parse_args()
    with tempfile.TemporaryDirectory(prefix="pcc-verify-", ignore_cleanup_errors=True) as t:
        k = Package(a, pathlib.Path(t).resolve())
        k.version()
        k.tools()
        k.mcp()
        k.mcp_config()
        if not a.quick:
            k.refusal(k.scan())
        if a.gui:
            k.gui()
    print("全部通過")


if __name__ == "__main__":
    main()
