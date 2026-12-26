---
name: pc-cleanup
description: Full scan, tiered cleanup, and hardware/software health check for a Windows PC, a Mac, or a Linux computer, plus file organization and moving large folders to another drive on Windows, ending with a traceable HTML report. Every step that changes the computer requires the user's explicit confirmation first and is logged, with a way to undo it where possible. Use when the user wants to clean up a PC, Mac or Linux machine, free disk space, says the computer is slow or low on memory, wants to organize the Downloads folder or desktop, check PC health, or see whether anything looks abnormal in Task Manager or Activity Monitor, or asks for a disk cleanup / PC cleaner / Mac cleaner. Also use for Chinese requests such as 「清理電腦」「清理 Mac」「清理 Linux」「釋放磁碟空間」「電腦變慢」「記憶體不夠」「整理下載資料夾／桌面」「檢查電腦健康」「看工作管理員／活動監視器有沒有異常」. Not for servers.
---

English | [繁體中文](SKILL.zh-TW.md)

# PC Cleanup and Health Check (Windows, macOS, Linux)

Goal: get the computer back to a clean, responsive state **without breaking anything or deleting data the user still wants**, and be able to explain afterwards exactly what was done and how to undo it.

## First: which system is it

Check the operating system before anything else (the environment information you were given, or `uname -s`: `Darwin` is macOS, `Linux` is Linux). Use only the scripts for that system, and read its guide before the first command:

| System | Scripts | Read first |
|---|---|---|
| Windows 10 / 11 | `scripts/windows/*.ps1` (PowerShell) | [references/windows-guide.md](references/windows-guide.md) |
| macOS, Linux | `scripts/unix/pc_cleanup.py <subcommand>` (Python 3.9 or later) | [references/unix-guide.md](references/unix-guide.md) |

- Paths in the commands below are relative to this skill's folder. If the current directory is different, use the full path.
- In WSL, the Linux scripts clean the Linux side only, and space freed there does not show up in Windows right away. If the user means the Windows PC, use the Windows scripts from Windows instead. Ask if it is not clear.
- **macOS / Linux without Python 3.9 or later: stop and tell the user.** Never install it for them. On a Mac, run `xcode-select -p` before `python3`: without the developer tools, `python3` opens an install window. See "Python" in the Unix guide.
- Not for servers.

## Core principles (apply to every step, on every system)

1. **Look, then ask, then act.** Scans are always read-only; they never run git and never read any file inside `.git`. Before any delete, move, uninstall, process kill, or settings change, list what will be done, how big the impact is, and whether it can be undone, then wait for the user's explicit approval. Approval for one batch never carries over to the next.
2. **Dry run by default.** Every script that changes files only lists what it would do unless you add `-Apply` (Windows) or `--apply` (macOS, Linux). Run a dry run first, show the user the numbers, and apply only after they agree.
3. **If it can go to the Recycle Bin or the Trash, do not delete it permanently.** Permanently deleting user data (emptying the Recycle Bin or Trash, deleting a VM, deleting files without going through the Recycle Bin or Trash) requires its own separate confirmation, and you must state plainly that it **cannot be undone**.
   - **The only exception is Category A temp files and caches** (old temp files, application caches, package manager caches). They rebuild automatically and have no recovery value, so `clean-old-files` and `clear-folder` delete them directly on every system. When asking about Category A, you must say explicitly that "these are deleted directly and do not go to the Recycle Bin / Trash." Approving Category A counts as approving this only if you said it; if you did not, it does not count.
   - Permanently deleting a **Category B** item (for example downloaded models or Xcode DerivedData with `clear-folder`) is not covered by the exception: confirm it separately.
   - An item that cannot go to the Recycle Bin or Trash (too large, or on another drive) is left in place and logged as failed. Report this to the user and ask again; never switch to permanent deletion on your own.
4. **Log every action.** Actions done with this skill's scripts are written to `actions.jsonl` automatically. Anything done with other commands (`conda clean`, `docker builder prune`, an official uninstaller, deleting a VM by hand), including commands the user runs, must be logged right away with `log-action`, using the measured difference from `measure-free` before and after as the space freed. Items the user decides not to do, or to do later, are also logged as `skipped` / `pending`.
5. **Be honest with numbers.** Keep estimates and measured values separate. If the measured result is smaller than expected, find out why and correct what you said earlier (common causes: hard links counted twice, a junction or symlink meaning the space is actually on another drive, items still in the Trash, macOS local snapshots, other programs writing at the same time).
6. **Do not touch anything outside this task.** Other AI sessions, dev servers, and programs the user is running are only reported, never terminated, even if they look like leftovers, unless the user explicitly says so.
7. **For sensitive files, look at file names only.** Never open files such as passwords, recovery codes, IDs, or bank statements, and never send their contents or names to an external service. Just remind the user to move them to a password manager or another safe place.
8. **Never elevate.** Do not use `sudo`, "Run as administrator", or any other way to get more rights. Give the user the official command and let them run it.

See [references/safety-rules.md](references/safety-rules.md) for the detailed rules.

## Language

- **Reply in the user's language.** When creating the session, pass the matching language to `new-session` (`zh-TW` if the user writes in Chinese, `en` otherwise). It is recorded in `baseline.json`, and every later command in the same session uses it automatically.
- Every command accepts `-Lang` (Windows) or `--lang` (macOS, Linux) with `zh-TW` or `en`. Without it, the order is: the `PCC_LANG` environment variable, the session's language, the system language. If `PCC_LANG` is set and differs from the user's language, pass the language explicitly every time.

## Workflow

The tables below list one command per step. Options and details are in the guide for each system.

### 0. Create a session

Windows:

```powershell
$S = powershell -ExecutionPolicy Bypass -File scripts/windows/new-session.ps1 -Lang en   # prints the session folder path; use -Lang zh-TW for Chinese-speaking users
```

macOS, Linux:

```bash
S="$(python3 scripts/unix/pc_cleanup.py new-session --lang en)"   # prints the session folder path; use --lang zh-TW for Chinese-speaking users
```

Pass `-SessionDir $S` or `--session-dir "$S"` to every command after this, except `measure-free.ps1` and `organize-undo.ps1`, which have no `-SessionDir`. If variables do not survive between your tool calls, paste the printed path instead. `baseline.json` records the starting disk space; the report uses it to compare before and after.

### 1. Read-only scan

Run these in order (they can run in parallel). Windows: `powershell -ExecutionPolicy Bypass -File scripts/windows/<script> -SessionDir $S`. macOS, Linux: `python3 scripts/unix/pc_cleanup.py <subcommand> --session-dir "$S"`.

| What | Windows | macOS, Linux |
|---|---|---|
| Hardware, disks, memory | `scan-overview.ps1` | `scan-overview` |
| Caches, temp files, Recycle Bin / Trash, Docker | `scan-cleanup-targets.ps1` | `scan-cleanup-targets` |
| Startup items and scheduled tasks | `scan-startup.ps1` | `scan-startup` |
| Large files and folders (minutes: **run in the background**) | `scan-large-items.ps1` | `scan-large-items` |
| System items (all category C) | `scan-system-items.ps1` | `scan-system-items` |
| Build artifacts, AI workspaces, large images (minutes: **run in the background**) | `scan-dev-artifacts.ps1` | `scan-dev-artifacts` |
| Installed programs | `scan-installed-apps.ps1` | not available |
| Caches and old app versions found by general rules | `scan-app-data.ps1` (after `scan-cleanup-targets.ps1`) | not available; unknown caches are listed by `scan-cleanup-targets` |
| Git repositories (never runs git) | `scan-git-projects.ps1` | not available |
| Health check | `health-check.ps1` | `health-check` |
| Memory culprits | `scan-memory.ps1` | `scan-memory` |

Run the memory scan first when the user says the computer is slow or low on memory. Command lines in its result have common secret forms masked by pattern matching, which can miss one, so look before passing a command line on.

Do not tell the user "you can free X GB" while scans are still running. Wait until all results are in and double counting has been removed.

### 2. Tiered report; let the user decide

Group the results into three categories and present them as a table (item, size, actual location, how to clean, whether it can be undone):

- **Category A (low risk)**: caches and temp files that rebuild automatically when deleted. For example: temp files older than 7 days, browser and editor caches (close the program first), package manager caches (use the official commands).
- **Category B (user's judgment)**: caches the scripts do not recognize, old app versions and large data folders, downloaded models, git projects and their project artifacts (only after the user has checked with git that the work is pushed), old environments, virtual machines, emulators, games, installers and duplicates in Downloads, old session temp data from AI tools. For each item, give the user something to decide with (last used, likely purpose, what the config files say), not just a size.
- **Category C (user must do it, or needs admin rights)**: everything from `scan-system-items`, system temp and update caches, compacting virtual disks, replacing the battery, updating drivers. Give the official method and let the user do it. Page and swap files are listed for reference only: never suggest deleting them.

Results from `scan-dev-artifacts` go into the same three categories using each item's `Risk`, but present them as their own group ("Build artifacts and AI workspaces") with `InUse`, last write and `CheckBefore`, because the user has to judge whether each project or session is finished.

Use `AskUserQuestion` (multi-select) to let the user pick. When the user asks "what is this?", investigate read-only before answering; do not guess.

How to clean each location: [references/cleanup-catalog.md](references/cleanup-catalog.md) (Windows) and "Cleanup locations" in [references/unix-guide.md](references/unix-guide.md) (macOS, Linux).

### 3. Carry out the approved items

Dry run first, show the numbers, get the approval, then run the same command again with `-Apply` / `--apply`.

| Task | Windows | macOS, Linux |
|---|---|---|
| Old temp files (permanent) | `clean-old-files.ps1 -Path $env:TEMP -OlderThanDays 7 -ExcludeTopLevel claude` | `clean-old-files --path <folder> --older-than-days 7` |
| Empty one cache folder (permanent) | `clear-folder.ps1 -Path <path> -ProcessNames <program>` | `clear-folder --path <path> --process-names <program>` |
| Move to the Recycle Bin / Trash | `clean-old-files.ps1 ... -Recycle`; whole folders: File Explorer, by the user | `trash --path <path>` |
| Measure free space | `measure-free.ps1` | `measure-free` |
| Log an action done another way | `log-action.ps1` | `log-action` |

- Right before each item, check again that the related program is not running. If it is, skip the item and log it as `skipped`.
- The scripts refuse system folders, personal folders and other protected locations. If a script refuses, do not look for a way around it; tell the user why and leave it to them.
- macOS and Linux: `clear-folder` and `clean-old-files` accept only caches on a checked list plus temp locations. A cache the script does not recognize is only listed; it can be moved to the Trash with `trash`, never deleted permanently.
- Package managers and Docker: use the official commands (each scan result names one). Run `measure-free` before and after, then log the measured difference.
- Software: always use the official uninstaller or package manager; never just delete the program folder. Let the user do it.
- Before handling anything from `scan-dev-artifacts`, read "Build artifacts and AI workspaces" in [references/windows-guide.md](references/windows-guide.md), or "Cleaning" and "Cleanup locations" in [references/unix-guide.md](references/unix-guide.md). The next three points are only the minimum.
- **Items with `InUse = true` are off limits.** Report them and do not touch them, even if they look abandoned.
- Build artifacts and AI workspaces: ask the user about every item, never a whole category at once, and go through `CheckBefore` with them.
- Never delete a git repository or worktree with a script, and do not run git in the user's repositories to decide for them. The user checks that the work is pushed and deletes it themselves. On macOS and Linux, a cache folder that contains git clones needs `--allow-git-repos`; add it only after the user confirms none of them are needed.
- Recycle Bin or Trash: emptying it is **permanent deletion**. Suggest it, confirm it separately, and on macOS and Linux let the user do it.

### 4. File organization (e.g. Downloads)

**Windows only for now.** The order is: plan, agree on the layout, preview (call out sensitive files), then `organize-apply.ps1 -Plan <plan> -Apply` after the user agrees, verify, and `organize-undo.ps1` to undo. Follow "File organization" in [references/windows-guide.md](references/windows-guide.md).

On macOS and Linux, tell the user this is not available yet. Do not replace it with your own bulk moves; `scan-large-items --roots <folder>` can list what takes space there, and `trash` can move single items the user picks.

#### Moving large folders to another drive

**Windows only for now.** When C: is short of space and the PC has another internal drive, a large folder in the user folder (`.cargo`, `.rustup`, conda, VirtualBox VMs ...) can be moved there, leaving a link (junction) so the original path keeps working. This is a move, not a deletion: never add it to the "deleted" total.

1. `relocate-scan.ps1` (read-only) lists candidates, folders already moved, usable drives and unfinished moves. If an item shows an official way to change its location, suggest that first.
2. `relocate-apply.ps1 -Path <folder> -DestinationParent <folder on the other drive>` is a dry run. Show the result, ask the user to close related programs, and say explicitly: **the copy on C: is permanently removed only after every file has been verified to match**. After approval, run it again with `-Apply`.
3. To undo, or to clean up after an interruption: `relocate-undo.ps1 -Record <relocate-*.json>`.

Details and refusals: "Moving large folders to another drive" in [references/windows-guide.md](references/windows-guide.md). On macOS and Linux this is not available; do not imitate it with your own copies and links.

### 5. Hardware and software health check

1. Run `health-check`. It produces findings (critical / warning / info), each with a recommendation. For memory problems run `scan-memory` too, and walk the user through its `findings` in order: who, how much, why it is a problem, what to do. Always label freeable amounts as estimates.
2. How to interpret results and common false alarms: [references/health-check-guide.md](references/health-check-guide.md) (Windows) and "Health check and memory" in [references/unix-guide.md](references/unix-guide.md) (macOS, Linux).
3. **Before ending any process** (including orphans and leftover bash / node / python): confirm whose it is and whether anyone is using it. AI agent sessions, dev servers and editors may be in use by the user or another agent. Show the user the command line, start time and likely source and let the user decide and end it themselves; never end processes for the user, and never run `wsl --shutdown` or change `.wslconfig`, page file or swap settings.

### 6. HTML report

Windows:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/windows/build-report.ps1 -SessionDir $S
```

macOS, Linux:

```bash
python3 scripts/unix/pc_cleanup.py build-report --session-dir "$S"
```

This produces `report.html`: a single file that works fully offline and supports dark mode and printing. It covers disk space before and after, every action (time, command, measured space freed, result, how to undo), skipped and pending items, health findings, where organized files went (Windows), a scan summary, and the SHA256 of every log file.

Open the report in a browser to confirm it renders correctly, then give the user its path. The report contains local paths and file names; remind the user to review it before sharing.

### 7. Final summary

In the user's language, explain:

- What was done (commands, files) and how much each freed (measured).
- Why it was done that way; which estimates differed from the actual results, and why.
- What was not done, was skipped, or needs the user to handle it (with steps).
- Where the report and log files are, and how to undo.

## References

- [references/windows-guide.md](references/windows-guide.md): Windows: details of every script
- [references/unix-guide.md](references/unix-guide.md): macOS and Linux: Python, subcommands, cleanup locations, exit codes, interrupted runs
- [references/safety-rules.md](references/safety-rules.md): all systems: confirmation checkpoints and things never to do
- [references/cleanup-catalog.md](references/cleanup-catalog.md): Windows: risk, method, and pitfalls for each cleanup location
- [references/health-check-guide.md](references/health-check-guide.md): Windows: how to read health check results
- [references/powershell-pitfalls.md](references/powershell-pitfalls.md): Windows: pitfalls when writing and running the scripts
- [references/prior-art.md](references/prior-art.md): open-source projects and official docs consulted
