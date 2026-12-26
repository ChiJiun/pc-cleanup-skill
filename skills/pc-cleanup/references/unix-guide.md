English | [繁體中文](zh-TW/unix-guide.md)

# macOS and Linux Guide

Applies to **macOS and Linux only** (`scripts/unix/pc_cleanup.py`). For Windows see [windows-guide.md](windows-guide.md). The workflow, the core principles and the confirmation rules are in [SKILL.md](../SKILL.md).

The macOS part has been tested only on GitHub's virtual machines, not on a real Mac. On a Mac, check each dry run with extra care.

## Python

The script needs Python 3.9 or later and nothing else; there is no package to install. Check first:

```bash
command -v python3    # which python3 would run; prints nothing if there is none
xcode-select -p       # macOS only: prints a path if Apple's developer tools are installed
python3 --version     # on macOS, only after the check below
```

- **macOS**: `/usr/bin/python3` belongs to Apple's developer tools ([Python docs](https://docs.python.org/3/using/mac.html)). If `command -v python3` prints `/usr/bin/python3` and `xcode-select -p` fails, running `python3` only opens an install window, so do not run it. If it prints another path (Homebrew, python.org), that is a separately installed Python and is fine to run.
- If there is no Python 3.9 or later, stop and ask the user to install it themselves: on macOS with `xcode-select --install` (Command Line Tools for Xcode) or from [python.org](https://www.python.org/downloads/); on Linux with the distribution's package manager. **Never install it for them.** A newer version may already be there under its own name, such as `python3.12`.
- Until then you may look around with read-only commands such as `df -h`, but do not clean anything by hand as a replacement for the script.

With an older Python the script prints a message and exits with code 1.

## Running it

```bash
S="$(python3 scripts/unix/pc_cleanup.py new-session --lang en)"
python3 scripts/unix/pc_cleanup.py scan-overview --session-dir "$S"
python3 scripts/unix/pc_cleanup.py clear-folder --help
```

- Sessions are stored in `~/PCCleanup/<timestamp>` (only the user can read them). `new-session --root <folder>` uses another place.
- Do not run it as root and do not use `sudo`. As root, `clear-folder`, `clean-old-files` and `trash` always refuse.
- `--lang zh-TW` or `--lang en` works on every subcommand.

## Subcommands

All need `--session-dir`, except `new-session` (which creates it) and `measure-free` (optional).

| Subcommand | Useful options | Result file |
|---|---|---|
| `scan-overview` | `--top 15` | `overview.json` |
| `scan-cleanup-targets` | `--older-than-days 7`, `--min-size-mb 50` (smaller unknown caches are only added up), `--tool-queries` | `cleanup-targets.json` |
| `scan-large-items` | `--roots <folder> ...`, `--min-size-mb 200`, `--max-depth 4`, `--max-seconds 600` | `large-items.json` |
| `scan-dev-artifacts` | `--roots <folder> ...` (default: the home folder), `--recent-hours 24`, `--max-seconds 600` | `dev-artifacts.json` |
| `scan-system-items` | | `system-items.json` |
| `scan-startup` | | `startup.json` |
| `scan-memory` | `--sample-seconds 30` (find growing apps; default 0, no sampling) | `memory.json` |
| `health-check` | `--sample-seconds 3` | `health.json` |
| `clear-folder` | `--path`, `--label`, `--process-names`, `--allow-git-repos`, `--apply` | `actions.jsonl`, `clear-folder-*.log` if something was skipped |
| `clean-old-files` | `--path`, `--older-than-days 7`, `--exclude-top-level <names>`, `--process-names`, `--allow-git-repos`, `--apply` | `actions.jsonl`, `clean-old-files-*.log` |
| `trash` | `--path` (repeatable), `--process-names`, `--allow-git-repos`, `--apply` | `actions.jsonl` |
| `measure-free` | | |
| `log-action` | `--category`, `--action` (both required), `--target`, `--command`, `--bytes-freed`, `--result`, `--reversible`, `--undo-hint`, `--evidence`, `--note` | `actions.jsonl` |
| `build-report` | `--title` | `report.html` |

- Scans do not follow symbolic links and do not enter network drives, other mounts under a scanned folder, or Windows drives in WSL. What could not be read is counted, and sizes are then lower bounds.
- `--tool-queries` asks pip, npm, go and similar tools for their real cache location. It is off by default because those tools may write their own log files.
- **Not available on macOS and Linux yet**: file organization, the installed programs list, the general-rule scan, the git project list, and the desktop app.

## Reading `scan-cleanup-targets`

The terminal shows a short list. For each item the JSON also has `Risk`, `Action`, `ActionReason`, `Method`, `GitRepos` and `RunningApps`. Read `Method` before you suggest anything: some caches come with a warning there.

| `Action` | Meaning |
|---|---|
| `clear-folder` | On the checked list of rebuildable caches: may be emptied permanently |
| `clean-old-files` | A temp folder: only old files may be deleted |
| `trash` | **Not a known cache.** Only list it, or move it to the Trash after the user has checked which app it belongs to |
| `manual` | The scripts do not handle it. Give the user the official command in `Method` |

The checked list, with the source for each entry, is `scripts/unix/pcclib/allowlist.py`. Do not work around it: some programs keep things in `~/.cache` or `~/Library/Caches` that cannot be rebuilt, such as browser sign-ins of automation tools or the local history of an IDE.

## Cleaning

Always do the dry run first, show the numbers, and add `--apply` only after the user agrees.

```bash
# known cache: deleted permanently, the folder itself stays (on macOS pip's cache is ~/Library/Caches/pip)
python3 scripts/unix/pc_cleanup.py clear-folder --session-dir "$S" --path "$HOME/.cache/pip" --process-names pip
# old files in a temp folder: deleted permanently
python3 scripts/unix/pc_cleanup.py clean-old-files --session-dir "$S" --path "/tmp/my-tool" --older-than-days 7
# anything the user wants to be able to restore
python3 scripts/unix/pc_cleanup.py trash --session-dir "$S" --path "$HOME/Downloads/old.iso" --path "$HOME/.cache/some-app"
```

- **`clear-folder` and `clean-old-files` delete permanently.** Say so when you ask. For a category B item, confirm it separately.
- **`trash`** handles three kinds of items: caches and temp files, recognized build artifacts (`node_modules`, `target`, venv and so on), and items inside Downloads, Desktop, Documents, Pictures, Music and Movies / Videos. On macOS, items in Desktop and Documents are refused when iCloud appears to sync these folders; if the script cannot tell, it prints a note, and the user should check first. It refuses items on another disk than the Trash and never copies or deletes instead. No space is freed until the Trash is emptied; the user does that themselves, and it is permanent.
- **Temp files**: `/tmp` as a whole is refused; only single folders inside it that belong to the user are accepted. On macOS the user's temp folder also works: `clean-old-files --path "$TMPDIR" --exclude-top-level 'claude*'`. `clean-old-files` keeps a file if either its modification time or its change time is recent, so files that were just unpacked or moved there stay.
- **Claude Code temp** (`/tmp/claude-<uid>`): only a single ended session folder, `/tmp/claude-<uid>/<project>/<session id>`.
- `--process-names` aborts if one of these programs is running. For known caches the owning app is checked even without it, and so are programs whose working folder is inside the target.
- `--allow-git-repos` is needed when the folder contains git repositories. Add it only after the user has confirmed that none of them are needed. The root of a git repository is always refused.
- If a command refuses, tell the user the reason it prints. Do not move the folder, make a link, or delete by hand to get around it.

Official commands (npm, uv, go, brew, docker and so on): measure before and after, then log it.

```bash
python3 scripts/unix/pc_cleanup.py measure-free --session-dir "$S"
python3 scripts/unix/pc_cleanup.py log-action --session-dir "$S" --category "Cleanup" --action "npm cache" --command "npm cache clean --force" --bytes-freed 1200000 --reversible no
```

## Cleanup locations

Risk levels: **A** = cache / temp, rebuilds automatically; **B** = needs the user's judgment; **C** = the user must do it. The scan prints the method for each item; follow that when it differs from this table.

| Location | Level | Method |
|---|---|---|
| pip, Yarn, Go build, Homebrew, Composer, golangci-lint, Coursier, sccache, Corepack, node-gyp, Electron downloads, pnpm metadata; CocoaPods (macOS); thumbnails, Fontconfig, Mesa shaders (Linux) | A | `clear-folder`, or the tool's own command |
| Chrome, Chromium, Brave, Firefox, VS Code, VSCodium, Slack, Discord, Claude Desktop caches | A | Close the app, then `clear-folder`. Only cache folders are listed, never profiles |
| npm, uv, pnpm store, Cargo registry, Go modules, Gradle | A | The official command in `Method` |
| User temp folder (`$TMPDIR`, macOS) | A | `clean-old-files` |
| Hugging Face `hub` and `xet`, Cypress, Puppeteer; Xcode DerivedData (macOS) | B | `clear-folder` after a separate confirmation. Models must be downloaded again. Do not clear `hub/blobs` alone. Old build logs and test results in DerivedData do not come back |
| Maven repository, JetBrains caches, Playwright browsers; Xcode Archives, device support, simulators, `~/Library/Logs` (macOS) | B | The official method in `Method`. JetBrains caches can hold Local History |
| Any other folder in `~/.cache` or `~/Library/Caches`, also of Flatpak and snap apps | B | List only, or `trash` |
| `node_modules`, `.next`, `build`, venv and other build artifacts | A / B | `trash`; `cargo clean` for a Rust `target`. Run `pip freeze > requirements.txt` in a venv first |
| Large images and archives (`.iso`, `.dmg`, `.qcow2`, `.zip` ...) | B | `trash`. It may be a virtual machine's disk: check in the VM app first |
| Linux: APT / DNF / pacman / zypper cache, systemd journal, old snap revisions, unused Flatpak runtimes, core dumps, old kernels, Docker data | C | `scan-system-items` prints the official command; the user runs it. Old kernels are information only |
| macOS: Time Machine local snapshots, `/Library/Caches`, system logs, simulator runtimes, iPhone / iPad backups, core dumps | C | `scan-system-items` prints the official method; the user does it |
| Swap files, macOS sleep image | C | For reference only; never suggest deleting them |

## Health check and memory

- `health-check` looks at CPU, disk space (a warning below 10% free, critical below 5%, only when less than 50 GB is left), battery (a warning below 80%, critical below 60%), uptime and memory. Linux adds failed systemd services, processes killed for lack of memory, and a pending restart. SMART status is read on macOS only; on Linux it needs root, so give the user the command.
- It reuses `memory.json` if `scan-memory` already ran in this session.
- macOS memory figures are resident size, so shared memory is counted more than once and they differ from Activity Monitor. Little "available" memory with little swap in use is normal.
- A growing app during a short sample is not yet a leak. Processes listed as possibly left over may be running on purpose. The user decides and ends them.
- Login items on macOS cannot be listed without extra permissions; ask the user to look in System Settings > General > Login Items & Extensions.

## Exit codes

| Code | Meaning | What to do |
|---|---|---|
| 0 | Success, or the dry run finished | |
| 1 | Partly done or failed, including a permanent deletion interrupted halfway (logged as `partial`) | Read the message and `actions.jsonl`, and tell the user which items are left |
| 2 | Wrong options, or refused by a safety rule; that item was not touched. One exception: the files were deleted but the log could not be written afterwards; the message then starts with "Deleted" | Fix the option, or tell the user why it was refused. In the exception, tell the user what the message says was deleted |
| 3 | The related app is running or using the folder; nothing was changed for that item | Ask the user to close it, then start again from the dry run |
| 130 | Interrupted (Ctrl+C, `kill`, terminal closed). Usually nothing was deleted; with `trash`, items already moved stay in the Trash. Go by `actions.jsonl` | Read `actions.jsonl` before running it again |

`trash` with several paths returns one code for all of them, so read the message for each item.

## After an interruption

- `clear-folder` / `clean-old-files` stopped with Ctrl+C or a normal `kill`: what was already deleted cannot be restored. The log has a `partial` entry with the amount, and the screen says it was interrupted.
- `trash` writes a `pending` entry just before each move, with the location in the Trash in `note` and the restore command in `undoHint`. Normally a `done`, `partial` or `failed` entry for the same `target` follows. **If nothing follows, the process was killed or the computer lost power in the middle**: check whether the item is still at `target` or already at the location in `note`, tell the user, and log the result with `log-action`.
- If `clear-folder` was killed with `kill -9` or the power went out, there is no entry at all. Scan again to see what is left.
- `pending` entries logged with `log-action` are simply items the user wants to do later.

## Undo

Before any `mv -n` command below, make sure nothing exists at the original location (`ls -ld <original path>` must fail). If a folder is there again, `mv` moves the item **into** that folder instead; ask the user what to do with it first.

- `trash` on Linux: Restore in the file manager's Trash, or the `mv -n` command in `undoHint`.
- `trash` on macOS: use the `mv -n` command in `undoHint`. Finder's Put Back does not work for these items.
- `clear-folder` and `clean-old-files` cannot be undone; caches are rebuilt by their apps.

## Common problems

- **macOS says "Operation not permitted", or the Trash is unreadable**: the terminal needs Full Disk Access (System Settings > Privacy & Security). The user decides whether to allow it; without it the scans still work and mark what they could not read.
- **Free space did not grow**: items are still in the Trash, a hard link elsewhere keeps the data, or macOS keeps it in local snapshots for a while (see `scan-system-items`).
- **WSL**: freed space stays inside the virtual disk file. Compacting it is done on the Windows side by the user.
- **Docker**: only queried when it is already running locally; the scan never starts it.
