English | [繁體中文](README.zh-TW.md)

# pc-cleanup-skill

A Claude Code skill for cleaning up and health-checking a Windows PC, a Mac, or a Linux computer. It runs a full read-only scan first and presents tiered recommendations, **asks for your confirmation before every step that changes your computer**, logs every action so it can be traced, and finishes with a self-contained HTML report. Items moved to the Recycle Bin or Trash and organized files can be restored; permanently deleted items, such as cleared caches, cannot.

Docs and script output are available in English and Traditional Chinese (see [Language](#language)).

## Supported systems

| | Windows 10 / 11 | macOS | Linux |
|---|---|---|---|
| Scripts | PowerShell | Python 3.9 or later | Python 3.9 or later |
| Disk, memory, startup item and large file scans | Yes | Yes | Yes |
| Caches, temp files, Docker | Yes | Yes | Yes |
| System items (listed only, with the official method) | Windows.old, restore points, WinSxS ... | Time Machine snapshots, simulators, backups ... | Package caches, journal, snap, Flatpak, old kernels ... |
| Build artifacts, AI tool workspaces, large images | Yes | Yes | Yes |
| Health check and HTML report | Yes | Yes | Yes |
| Permanent deletion of caches | Yes | Only caches on a checked list | Only caches on a checked list |
| Move to the Recycle Bin / Trash | Old files; organized files | Caches, build artifacts, single files | Caches, build artifacts, single files |
| File organization | Yes | Not yet | Not yet |
| Move large folders to another drive (leaves a link, can be undone) | Yes | Not yet | Not yet |
| Installed programs, general-rule scan, git project list | Yes | Not yet | Not yet |
| Desktop app, MCP server, command line app | Yes | Preview | Preview |

The macOS version has been tested only on GitHub's virtual machines, **not on a real Mac**. The Linux scripts have been tested on Ubuntu (GitHub's virtual machines and WSL). Servers are not supported.

**The desktop app on Linux and macOS is a preview:** it has run only on GitHub's virtual machines, and nobody has yet clicked OK in the confirmation dialog and completed a cleanup on a real computer.

## Features

This table describes the Windows version. For macOS and Linux see the table above and the [macOS and Linux guide](skills/pc-cleanup/references/unix-guide.md).

| Stage | What it does |
|---|---|
| Scan (read-only) | Disk and memory overview; temp files and caches for every browser profile, chat apps and developer tools (asks npm / pip / uv / pnpm / go for their real cache paths, detects which drive a junction really points to, and whether a program is using it); large files and folder sizes on every fixed drive including C:; system items such as Windows.old, hibernation / page files, restore points, WinSxS and crash dumps (shown as "admin needed" instead of failing); installed programs with last-used hints; startup items and scheduled tasks; caches, old app versions and large data found by general rules (no per-app list needed); git repositories listed with their size, rebuildable project artifacts and last-modified time, from the file system only (git is never run and nothing inside `.git` is read, so whether a repository is pushed is for you to check with git; only common developer folders are scanned by default, never Downloads, Desktop, OneDrive, temp or AppData) |
| Tiered recommendations | Category A: low-risk caches. Category B: your call (VMs, emulators, games, old environments, old app versions, git projects and project artifacts after you check them with git yourself). Category C: needs admin rights or only you can do it |
| Cleanup | Dry run → confirm → apply. Uses the Recycle Bin instead of permanent deletion whenever possible. Uses official commands and official uninstallers |
| File organization | Previews a by-type + by-topic layout, gathers sensitive files in one place and flags them, detects duplicates by SHA256; comes with an undo script |
| Move to another drive | Moves large folders in your user folder (`.cargo`, `.rustup`, conda, VirtualBox VMs ...) from C: to another internal drive and leaves a link, so the original path keeps working. Every file is verified by SHA256 before the copy on C: is removed; an interrupted move can be undone or finished. Points out the tool's own setting where there is one |
| Health check | CPU broken down by program, memory, SSD health, low free space on the system drive, performance settings (power plan, Storage Sense, third-party services, TRIM, optimize schedule, background apps; advice only, nothing is changed), battery wear, devices, Defender, unexpected shutdowns, blue screens, Windows Update error codes explained, duplicated leftover processes; can use computer use to look at Task Manager |
| HTML report | Disk space before and after, the command / measured space freed / undo method for every action, health findings, organization stats, and SHA256 of every log file |

## Desktop app (preview)

A standalone app for Windows, Linux and macOS, built on the same scripts, lives in [`app/`](app/README.md): a cleanup wizard that works without AI, an optional AI assistant (Claude, ChatGPT, Gemini, Grok, Ollama, LM Studio), and an MCP server mode (`pc-cleanup --mcp`). Every change still requires a click on OK in a native confirmation dialog. The app's screens do not show the git project scan or the general-rule scan yet; on Windows they are available in the skill and scripts, and to agents through MCP and the command line (`scan_git_projects`, `scan_app_data`).

Download it from the [0.3.0 release](https://github.com/ChiJiun/pc-cleanup-skill/releases/tag/app-v0.3.0) ([release notes](docs/releases/0.3.0.md)):

| System | File |
|---|---|
| Windows 10 / 11 | `pc-cleanup-0.3.0-windows-x64-setup.exe` (installer) or `pc-cleanup-0.3.0-windows-x64-portable.exe` (no installation) |
| Windows, command line only | `pc-cleanup-0.3.0-windows-x64-cli.exe` |
| Debian 12, Ubuntu 22.04 or later | `pc-cleanup-0.3.0-linux-x64.deb` |
| Other Linux distributions (x86-64) | `pc-cleanup-0.3.0-linux-x64.AppImage` |
| macOS (Apple silicon and Intel) | `pc-cleanup-0.3.0-macos-universal.dmg` |

Installation steps, how to open the app on macOS for the first time, how to check the files, and how to upgrade from "Windows PC Cleanup" are in [app/README.md](app/README.md#install).

## Installation

**Option 1: Claude Code plugin marketplace**

```
/plugin marketplace add ChiJiun/pc-cleanup-skill
/plugin install pc-cleanup@pc-cleanup-skill
```

**Option 2: Copy manually**

Copy the whole `skills/pc-cleanup` folder into `%USERPROFILE%\.claude\skills\` (Windows) or `~/.claude/skills/` (macOS, Linux).

### Upgrading from windows-pc-cleanup

This project used to be called `windows-pc-cleanup-skill`; the plugin and the skill are now called `pc-cleanup`. If you installed the old plugin, remove it and the old marketplace first, then install the new one. In a terminal:

```
claude plugin uninstall windows-pc-cleanup@windows-pc-cleanup-skill
claude plugin marketplace remove windows-pc-cleanup-skill
claude plugin marketplace add ChiJiun/pc-cleanup-skill
claude plugin install pc-cleanup@pc-cleanup-skill
```

- If the first command says the plugin is not installed, go on with the second one: removing the old marketplace also uninstalls its plugins. If you installed at project or local scope, add `--scope project` (or `--scope local`) to both the first command and the last one, and run them in that project; without it the last command installs for all your projects.
- If a command says it cannot find the marketplace, run `claude plugin marketplace list` first and use the name it shows.
- Restart Claude Code afterwards, or run `/reload-plugins` in a session that is already open.
- If you copied the folder manually, delete `%USERPROFILE%\.claude\skills\windows-pc-cleanup` and copy `skills/pc-cleanup` instead. If both folders are there, both skills load.
- Session folders and logs in `%USERPROFILE%\PCCleanup` are kept and still work. The desktop app was renamed too, and has [its own upgrade steps](app/README.md#upgrading-from-windows-pc-cleanup).

### Other AI agents (MCP / command line)

The desktop app also works as an MCP server (`pc-cleanup --mcp`) for Claude Desktop, Claude Code, OpenAI Codex CLI, Cursor, VS Code / GitHub Copilot and other MCP clients, and as a console command line (`pc-cleanup-cli`) for agents without MCP. Setup for each agent and system, timeouts and the safety notes are in [docs/agent-integration.md](docs/agent-integration.md).

Changes always need a click on a confirmation dialog on the computer itself. Tool results in MCP and CLI mode are **not** redacted: local paths and file names go to the MCP client unchanged.

## Usage

Just ask in Claude Code, for example:

- "Clean up my PC (or Mac) and free some disk space. Check with me before changing anything."
- "Organize my Downloads folder."
- "Check my PC's health and see if anything in Task Manager looks wrong."

Requests in Chinese work too, e.g. 「幫我清理電腦」「整理我的下載資料夾」「檢查電腦健康」.

You can also run the scripts on their own, from the `skills/pc-cleanup` folder.

Windows (all in `scripts/windows/`):

```powershell
$S = powershell -ExecutionPolicy Bypass -File scripts\windows\new-session.ps1 -Lang en
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-cleanup-targets.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-large-items.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-system-items.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-installed-apps.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-app-data.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-git-projects.ps1 -SessionDir $S   # file system only; never runs git
powershell -ExecutionPolicy Bypass -File scripts\windows\scan-dev-artifacts.ps1 -SessionDir $S  # build artifacts, AI tool workspaces, large images; never runs git
powershell -ExecutionPolicy Bypass -File scripts\windows\health-check.ps1 -SessionDir $S
powershell -ExecutionPolicy Bypass -File scripts\windows\build-report.ps1 -SessionDir $S
```

Scripts that change files (`clean-old-files.ps1`, `clear-folder.ps1`, `organize-apply.ps1`, `organize-undo.ps1`, `relocate-apply.ps1`, `relocate-undo.ps1`) **only do a dry run unless you add `-Apply`**. No Windows script ever deletes a whole git repository.

macOS and Linux:

```bash
S="$(python3 scripts/unix/pc_cleanup.py new-session --lang en)"
python3 scripts/unix/pc_cleanup.py scan-overview --session-dir "$S"
python3 scripts/unix/pc_cleanup.py scan-cleanup-targets --session-dir "$S"
python3 scripts/unix/pc_cleanup.py scan-large-items --session-dir "$S"
python3 scripts/unix/pc_cleanup.py scan-dev-artifacts --session-dir "$S"   # never runs git
python3 scripts/unix/pc_cleanup.py scan-system-items --session-dir "$S"    # never runs sudo
python3 scripts/unix/pc_cleanup.py health-check --session-dir "$S"
python3 scripts/unix/pc_cleanup.py build-report --session-dir "$S"
```

`clear-folder`, `clean-old-files` and `trash` **only do a dry run unless you add `--apply`**. The first two delete permanently; `trash` can be undone. The root of a git repository is always refused, and a folder that contains repositories is refused unless you add `--allow-git-repos`. Run `python3 scripts/unix/pc_cleanup.py <subcommand> --help` for the options.

## Language

- Claude replies in your language and passes the matching `-Lang` to `new-session.ps1` when it creates the session; later scripts in the same session pick it up automatically.
- Every script accepts `-Lang zh-TW` or `-Lang en` (`--lang` on macOS and Linux), which sets the language of its output messages and of the HTML report. Without `-Lang`, the language is resolved in this order:
  1. the `PCC_LANG` environment variable (e.g. `$env:PCC_LANG = 'en'`)
  2. the language recorded in the session's `baseline.json` (written by `new-session.ps1 -Lang`)
  3. the system UI language (`zh*` uses `zh-TW`, anything else uses `en`)
- There are two sets of file organization rules (Windows): `assets/organize-rules.default.json` (Chinese folder names such as 文件, 圖片) and `assets/organize-rules.en.json` (English folder names such as Documents, Images). If you do not pass `-RulesFile`, the one matching the language is used.
- The skill's main instructions are the English [SKILL.md](skills/pc-cleanup/SKILL.md), with a Traditional Chinese counterpart in [SKILL.zh-TW.md](skills/pc-cleanup/SKILL.zh-TW.md). Reference docs are in [`references/`](skills/pc-cleanup/references/) (English) and [`references/zh-TW/`](skills/pc-cleanup/references/zh-TW/) (Traditional Chinese).

## Traceability and undo

- Each session's data is stored in `%USERPROFILE%\PCCleanup\<timestamp>\` (Windows) or `~/PCCleanup/<timestamp>/` (macOS, Linux).
- `actions.jsonl`: one line per action, recording the time, command, target, measured space freed, result, and how to undo it.
- `clean-old-files-*.log`, `organize-plan-*.csv`, `organize-log-*.csv`: per-file details. (File organization is Windows only.)
- `relocate-*.json`, `relocate-*-files.csv` (Windows): where a folder was moved, how far the move got, and the size and SHA256 of every file. `relocate-undo.ps1` uses the JSON file; a copy is kept next to the new location in case the session folder is deleted.
- File organization also leaves a log folder inside the organized folder (including `organize-undo.ps1`; the folder name comes from `logFolder` in the rules file, `_整理紀錄` in the Chinese rules, `_organize-logs` in the English rules), so changes can be undone even if the session folder is deleted.
- In the organize log CSV, items sent to the Recycle Bin are marked `(RecycleBin)` in the `Final` column, regardless of language. `organize-undo.ps1` still reads the legacy `(資源回收筒)` marker in older logs.
- `report.html` lists the SHA256 of every log file, so you can verify the logs have not been altered.

> Reports and logs contain local paths and file names. Review them before sharing.

## Requirements

- Windows 10 / 11 with Windows PowerShell 5.1 or PowerShell 7
- macOS or Linux with Python 3.9 or later; no packages to install. On a Mac without Python, install the Xcode Command Line Tools (`xcode-select --install`) or Python from [python.org](https://www.python.org/downloads/) yourself first; the skill never installs it for you
- Most features do not need administrator rights, and the skill never uses `sudo`

## Development

```powershell
powershell -ExecutionPolicy Bypass -File tests\run-tests.ps1
```

Tests run only inside a temp folder and never touch your files. Scripts must be saved as **UTF-8 with BOM** (the tests check this). The tests also check that the skill, the plugin and the desktop app share one version number (`common.ps1`, `pcclib/__init__.py`, `.claude-plugin/plugin.json`, `app/package.json`, and `tauri.conf.json`, `Cargo.toml` and `Cargo.lock` in `app/src-tauri/`); bump them together. `tests/unix/test_version.py` also checks that `docs/releases/<version>.md` exists and that both READMEs name the files of that version.

The desktop app's front end has unit tests too: `cd app && pnpm test`.

macOS and Linux scripts: `python3 -m unittest discover -s tests/unix -t tests/unix`. These tests use a temporary home folder.

## Prior art

The design draws on BleachBit, WinDirStat, FluentCleaner, sifty, kondo, npkill, a few macOS cleaner skills, and the official cleanup docs of Playwright, JetBrains, Ollama and Microsoft. See [prior-art.md](skills/pc-cleanup/references/prior-art.md).

## License

MIT
