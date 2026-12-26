# Connecting PC Cleanup to AI agents

English | [繁體中文](agent-integration.zh-TW.md)

There are three ways for an agent to use this tool. Pick the first one your agent supports:

| Route | Works with | What you need |
|---|---|---|
| **Skill** (scripts + instructions) | Claude Code | This repo, installed as a plugin |
| **MCP server** (`pc-cleanup --mcp`) | Claude Desktop, Claude Code, OpenAI Codex CLI, Cursor, VS Code / GitHub Copilot, any stdio MCP client | The desktop app |
| **Command line** (`pc-cleanup-cli`) or the scripts | Agents without MCP that can run shell commands | The desktop app, `pc-cleanup-cli.exe` from the release (Windows), or this repo |

With MCP and the command line, **anything that changes the computer shows a native confirmation dialog on this computer**, and a person has to click OK (calling the scripts directly has no dialog). See [Safety](#safety) for what the dialog does and does not protect against.

In the examples below, replace `C:\path\to\pc-cleanup.exe` with the real path. The desktop app shows it under **Settings → MCP**, together with a ready-to-paste JSON snippet; `pc-cleanup-cli mcp-config` prints the same snippet.

| System | Path of the MCP server | Command line tool |
|---|---|---|
| Windows, installed | `%LOCALAPPDATA%\PC Cleanup\pc-cleanup.exe` (write the full path) | `pc-cleanup-cli.exe` in the same folder |
| Linux, deb | `/usr/bin/pc-cleanup` | `/usr/bin/pc-cleanup-cli` |
| Linux, AppImage | the AppImage file | the AppImage file with `--cli` |
| macOS | `/Applications/PC Cleanup.app/Contents/MacOS/pc-cleanup` | `pc-cleanup-cli` in the same folder |

The rest of this page is written for Windows. [Linux and macOS](#linux-and-macos) lists what is different there; the desktop app for those systems is a preview.

**The MCP server used to be called `windows-pc-cleanup` (0.2.0 and earlier).** In Claude Desktop, choose **Reconnect** in the app's settings: the old entry is renamed, not duplicated. In other clients, rename the entry yourself; if you add a second one, both servers start. Tool permissions saved under the old name have to be granted again.

## Claude Code

### Skill (plugin marketplace)

Inside Claude Code:

```
/plugin marketplace add ChiJiun/pc-cleanup-skill
/plugin install pc-cleanup@pc-cleanup-skill
```

From a shell, the equivalent is `claude plugin marketplace add ChiJiun/pc-cleanup-skill` and `claude plugin install pc-cleanup@pc-cleanup-skill`. The install id is `<plugin name>@<marketplace name>`; both names come from [`.claude-plugin/marketplace.json`](../.claude-plugin/marketplace.json), which `claude plugin validate .` passes. The skill then appears as `pc-cleanup:pc-cleanup`.

Without the marketplace, copy `skills/pc-cleanup` into `%USERPROFILE%\.claude\skills\` (Windows) or `~/.claude/skills/` (macOS, Linux).

Source: <https://code.claude.com/docs/en/plugin-marketplaces>, <https://code.claude.com/docs/en/plugins/marketplace-reference>

### MCP server

```powershell
claude mcp add --transport stdio --scope user pc-cleanup -- "C:\path\to\pc-cleanup.exe" --mcp
```

Everything after `--` is passed to the server unchanged, so `--mcp` reaches `pc-cleanup.exe`. `--scope` is `local` (default, this project only), `project` (written to `.mcp.json` in the project), or `user` (all projects). Both `local` and `user` entries are stored in `~/.claude.json`. Check it with `claude mcp list`.

For a project-scoped `.mcp.json`:

```json
{
  "mcpServers": {
    "pc-cleanup": {
      "command": "C:\\path\\to\\pc-cleanup.exe",
      "args": ["--mcp"]
    }
  }
}
```

You don't need both the skill and the MCP server; the skill runs the same scripts directly.

Source: <https://code.claude.com/docs/en/mcp>

## Claude Desktop

**One-click:** in the desktop app, open **Settings → Add to Claude Desktop**. It shows a confirmation dialog, backs up `claude_desktop_config.json`, then adds the entry. Restart Claude Desktop afterwards.

**Manually:** in Claude Desktop open **Settings → Developer → Edit Config** (the file is `%APPDATA%\Claude\claude_desktop_config.json`; the Microsoft Store version keeps it inside its package folder, which the one-click button finds for you) and add:

```json
{
  "mcpServers": {
    "pc-cleanup": {
      "command": "C:\\path\\to\\pc-cleanup.exe",
      "args": ["--mcp"]
    }
  }
}
```

Keep any other entries already under `mcpServers`. Quit Claude Desktop completely and start it again. Server logs are in `%APPDATA%\Claude\logs\mcp-server-pc-cleanup.log`.

Source: <https://modelcontextprotocol.io/docs/develop/connect-local-servers>

## OpenAI Codex CLI

Add to `~/.codex/config.toml` (or a trusted project's `.codex/config.toml`):

```toml
[mcp_servers.pc-cleanup]
command = 'C:\path\to\pc-cleanup.exe'
args = ["--mcp"]
# Codex waits 60 s per tool call by default; large scans can take several minutes
tool_timeout_sec = 900
```

Single quotes make a TOML literal string, so backslashes need no escaping. Or from a shell: `codex mcp add pc-cleanup -- "C:\path\to\pc-cleanup.exe" --mcp`, then add `tool_timeout_sec` to the generated table.

Source: <https://learn.chatgpt.com/docs/extend/mcp?surface=cli> (the old address `developers.openai.com/codex/mcp` redirects here; checked 2026-12)

## Cursor

Create `.cursor/mcp.json` in a project, or `~/.cursor/mcp.json` for every project:

```json
{
  "mcpServers": {
    "pc-cleanup": {
      "type": "stdio",
      "command": "C:\\path\\to\\pc-cleanup.exe",
      "args": ["--mcp"]
    }
  }
}
```

Source: <https://docs.grok.com/build/agents-window/mcp> (Cursor's documentation; `cursor.com/docs/mcp` currently redirects there; checked 2026-12)

## VS Code / GitHub Copilot

`.vscode/mcp.json` in the workspace uses a top-level `servers` key:

```json
{
  "servers": {
    "pc-cleanup": {
      "type": "stdio",
      "command": "C:\\path\\to\\pc-cleanup.exe",
      "args": ["--mcp"]
    }
  }
}
```

You can also run **MCP: Add Server** from the Command Palette. Current VS Code documentation calls `.vscode/mcp.json` the editor-managed format and recommends the Copilot files for new setups: a workspace-root `.mcp.json` or `~/.copilot/mcp-config.json`. Those use a top-level `mcpServers` key with the same `type`, `command` and `args` fields.

Source: <https://code.visualstudio.com/docs/agents/reference/mcp-configuration>

## Other MCP clients

Any client that can launch a **stdio** MCP server works:

- command: the full path to `pc-cleanup.exe`
- arguments: `--mcp` (optionally `--lang en` or `--lang zh-TW` for tool descriptions and messages; the default follows the app setting or the Windows display language)
- no environment variables, network access or API keys are needed

Protocol details for client authors:

- Protocol versions 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05 (initialize handshake). An unsupported version gets the newest one in reply. Requests other than `initialize` and `ping` before `initialize` are refused with `-32600`. A `server/discover` probe from a newer client always gets `-32601` (method not found), before or after `initialize`, which tells it to fall back to `initialize`. A request `id` must be a string or a number; `null` is refused with `-32600`.
- Tools come from the same list as the desktop app, so new tools appear automatically. Tools that can change the computer (they take `apply`) are marked `readOnlyHint: false, destructiveHint: true`; the others are marked `readOnlyHint: true` (they only read, or write into this app's own session folder). `log_action` is the exception: it takes no `apply` and deletes or moves nothing, but it writes text supplied by the caller into the report the user reads later, so it is marked `readOnlyHint: false, destructiveHint: false` and is not labelled read-only. These annotations are only hints to the client; whether a client asks the user before calling a tool is the client's decision, and this app cannot guarantee it.
- Current tools (`tools/list` or `pc-cleanup-cli.exe list-tools` gives the descriptions and input schemas):
  - Read-only scans: `scan_overview`, `scan_cleanup_targets`, `scan_large_items`, `scan_system_items`, `scan_installed_apps`, `scan_dev_artifacts`, `scan_git_projects`, `scan_app_data`, `scan_startup`, `health_check`, `scan_memory`, `measure_free`, `relocate_scan`. `scan_git_projects` (git repositories, their sizes and rebuildable artifacts; `roots`, `maxDepth`, `recentDays`) never runs git and never reads inside `.git`, so **it does not tell whether a repository is pushed: the user has to check that themselves**. `scan_app_data` (caches, old versions and large data folders in `AppData` and the user folder, found by general rules; `top`, `unusedDays`) gives the official cleanup method in `Hint` where one is known. Items from `scan_dev_artifacts`, `scan_git_projects` and `scan_app_data` cannot be cleaned with `clear_folder` / `clean_old_files`. Path arguments are checked as text before anything is opened or run: every path argument must be an absolute path on a local drive such as `C:\Users\me\Code`. UNC paths (`\\host\share`, `//host/share`), `\\?\` / `\\.\` forms, relative paths, the characters `? * " < > |` and a `:` anywhere after the drive letter (NTFS alternate data streams such as `C:\x:ads` or `C:\x::$DATA`) make the call fail. `roots`, `root` (`organize_plan`), `plan`, `quarantineDir` (`organize_apply`) `log` (`organize_undo`), `destinationParent` (`relocate_apply`) and `record` (`relocate_apply`, `relocate_undo`) also must not contain `~` (8.3 short names); for `plan`, `quarantineDir`, `log` and `record` a `~` inside the sessions folder path itself is allowed, because that folder is chosen by the app (it contains `~` when the user name does). `path` (`clear_folder` / `clean_old_files`) may contain `~`, because it is only opened when it matches an item listed by `scan_cleanup_targets` as text. `plan` must be directly inside the current session folder and `log` inside the sessions folder, also checked as text before the file is opened. `<user>` and `<computer>` placeholders are replaced with the real names first; when there are two possible user names, the app only checks which path exists for paths on a local disk volume with no link on the way, so nothing is opened over the network at that step either. The scripts then check again that the drive is a fixed local drive (a mapped network drive is skipped by `scan_large_items`, `scan_dev_artifacts` and `scan_git_projects`, and refused by `organize_plan`) and that no junction on the path leads elsewhere.
  - Session and report (write only into the session folder): `start_session`, `organize_plan`, `build_report`, `log_action`.
  - Can change the computer (`apply`, confirmation dialog): `clear_folder`, `clean_old_files`, `organize_apply`, `organize_undo`, `relocate_apply`, `relocate_undo`.
  - Moving large folders to another drive: `relocate_scan` (`minSizeMB`, `top`) lists folders in the user folder, usable drives and unfinished moves. `relocate_apply` takes `path` (the `Path` of an item whose `Status` is `candidate`) and `destinationParent` (a folder on another internal drive), or only `record` to finish a move that stopped at `removing`. `relocate_undo` takes `record`. The files are copied and verified, then the copy on C: is permanently removed and a link is left in its place. It is a move, not a deletion: do not report the size as space saved overall. Suggest the item's `Official` setting first when there is one. A large folder can take many minutes; the call returns when it is finished. If your client times out, the move may still be running: a second call is refused until it ends, so wait and check with `relocate_scan`. When `relocate_apply` or `relocate_undo` reports items that could not be matched, nothing was lost and both copies are kept: show the list to the user.
  - More limits on path arguments (they all err on the side of refusing; a refused path is never opened):
    - `path` (`clear_folder` / `clean_old_files`) must be the **exact text** of the item's `RealPath` (or `Path`) in the `scan_cleanup_targets` result. Only letter case and a trailing `\` may differ; writing `/` instead of `\`, switching to an 8.3 short name or a long name, or adding a `\\?\` prefix makes it "not on the list", even when it points at the same folder.
    - `clear_folder`, `clean_old_files` and `organize_apply` only work on a list or plan that already exists in the current session. With no session yet (MCP: no session tool has run on this connection; CLI: no `--session`) they return an error right away and do not create a session. Run `scan_cleanup_targets` or `organize_plan` in the same session first. The same goes for `relocate_apply` with `path`: run `relocate_scan` first.
    - In `quarantineDir`, `~` is only allowed in the part that is the sessions folder path itself. When the organized folder's own path contains `~` (for example a user folder name with `~` in it), a `quarantineDir` inside the organized folder (such as `<root>\_quarantine`) is refused; use a folder inside the sessions folder, or leave `quarantineDir` out (items to remove then go to the Recycle Bin).
    - Sources and destinations in an organize plan, items to move back in an organize log, and `quarantineDir` must not contain `:` after the drive letter. If a move destination in a plan goes through a junction or symbolic-link folder that leads outside the organized folder (for example you made `<root>\Pictures` a junction to another drive), the whole plan is refused and the error says a link is the cause.
    - When the `<user>` placeholder has two possible names (the sign-in name and the user folder name differ), the app only checks which path exists when the drive letter maps to an ordinary local disk volume and no part of the path is a link or reparse point. For a mapped network drive, a `subst` drive letter, a RAM disk, a VeraCrypt volume or any other drive letter that is not an ordinary volume, and for paths through a junction, symbolic link or other reparse point (for example OneDrive Files On-Demand items that show up as reparse points), nothing is checked and the sign-in name is used. If the user folder name differs from the sign-in name in that case, pass the real absolute path or use `%USERPROFILE%`.
- Tool calls run in the background; `ping` and `notifications/cancelled` are still handled while a tool runs. A cancelled call gets no reply, but a PowerShell step that has already started runs to completion.
- If the call carries `_meta.progressToken`, the server sends `notifications/progress` every 10 seconds while the tool runs. **Allow long timeouts**: `scan_large_items`, `scan_installed_apps`, `scan_dev_artifacts` and `scan_app_data` can take several minutes, and `health_check` from 30 seconds to a few minutes.
- The `[data]` part of a result is cut at 20,000 characters, with a `[data truncated ...]` note; the full result stays in the session folder.
- When a tool has run, `_meta.errorLines` in the result is the number of error lines the script printed (an integer, `0` when there were none; not the number of affected items), with the same meaning as [`errorLines`](#pc-cleanup-cliexe-command-line) in the command-line output. When it is greater than 0, the text result starts with one extra sentence (for example `[note] The script reported 2 error(s); the result may be incomplete or wrong. ...`). `isError` is not affected: `isError: false` only means that the script finished normally, and when `errorLines` is greater than 0 the result may be incomplete or wrong, so read the lines starting with `ERROR:` in the output. There is no `_meta` when the tool returns an error without running (for example a rejected path argument). The number is in `_meta` rather than `structuredContent` because some clients stop passing the text result to the model when `structuredContent` is present.
- stdout carries only newline-delimited JSON-RPC messages.

## Agents without MCP

### `pc-cleanup-cli.exe` (command line)

`pc-cleanup-cli.exe` is a console program that uses the same tools as MCP and prints one JSON object to stdout. It never opens the app window. Download `pc-cleanup-<version>-windows-x64-cli.exe` from the release and rename it (the installer also puts the same file, `pc-cleanup-cli.exe`, next to `pc-cleanup.exe`), or build it with `cargo build --release --bin pc-cleanup-cli` in `app/src-tauri`.

```powershell
# List tools with their input schemas; "mutating": true means the tool can change the computer
pc-cleanup-cli.exe list-tools --lang en

# Read-only tools run right away
pc-cleanup-cli.exe scan_overview --arg top=5

# Arguments as JSON: from a file, inline, or from stdin
pc-cleanup-cli.exe scan_large_items --json-file args.json
pc-cleanup-cli.exe scan_large_items --json '{"minSizeMB":500}'   # PowerShell 7.3+, cmd, Bash
'{"minSizeMB":500}' | pc-cleanup-cli.exe scan_large_items --json -
```

- `--arg key=value` sets one argument; the value is read as JSON when it parses (`true`, `5`, `["D:\\"]`), otherwise as a string (handy for Windows paths). `--arg` overrides the same key from `--json`.
- Output: `{"ok", "tool", "cancelled", "exitCode", "errorLines", "output", "data", "sessionDir"}`; `{"ok": false, "tool", "cancelled": false, "error", "sessionDir"}` when the tool returns an error without running (for example a rejected path argument, or no list or plan to work on yet); or `{"ok": false, "error", "usage"}` for command-line usage errors. `data` is never truncated, so large scans can print a lot.
- `errorLines` is the number of lines in `output` that start with `ERROR: `, that is, how many error lines the script printed (an integer, `0` when there were none). It is not the number of affected items: one cause can print several lines. `ok: true` only means that the script finished normally (exit code `0`); when `errorLines` is greater than 0 the result may be incomplete or wrong, so read `output`. It does not change `ok` or the exit code. The two other output shapes (an error without running, and command-line usage errors) do not have this field. Only the marker at the start of a line counts: the word "ERROR" elsewhere in normal output is ignored, but `log_action` echoes the text you pass, so a line in that text that starts with `ERROR: ` is counted too. The `output` of `start_session` is only the folder path, so its `errorLines` is always `0`.
- `errorLines: 0` does not mean that the tool did something either. Tools that change the computer can return `ok: true` when nothing was done, for example when `clear_folder` stops because a related app is running, when every item of `organize_apply` failed, or when `clean_old_files` skipped every file. The scripts handle these cases themselves, so there is usually no `ERROR:` line. Read the actual numbers in `output` (size freed, items done / failed / skipped); for `organize_apply` you can also read the log file in `data.logFile`, which has a `Status` for each item. The same applies to MCP.
- `sessionDir` is the session folder this run used or created, or `null` when there is none.
  - With a valid `--session`, `sessionDir` is that folder for every tool except `start_session`, whether or not the tool uses it and whether it succeeds or returns an error (including a rejected path argument). It is the normalized path: letter case and a trailing `\` may differ from what you passed, so do not compare the two as plain strings. `start_session` always creates a new session and returns its folder; it does not reuse the one passed with `--session`.
  - Without `--session`, it is `null` for `measure_free`, `organize_undo` and calls with `record` (`relocate_undo`, `relocate_apply`), which do not need a session, and for a call that is refused before a session is created (a rejected path argument, or `clear_folder` / `clean_old_files` / `organize_apply` with no list or plan to work on yet).
- An error does not always mean `sessionDir` is `null`: some checks run after the session is created. For example, `log_action` without `--session` and without the required `category` or `action` returns an error (exit code `1`), `sessionDir` is the folder that was just created, and that session folder, containing only `baseline.json`, stays on disk.
- Exit codes: `0` success, `1` the tool failed, `2` bad arguments, `3` the user clicked Cancel in the confirmation dialog.
- Tools that change the computer still show the confirmation dialog. There is no flag to skip it, and `pc-cleanup-cli.exe` does not exit until someone answers.

**Sessions.** Each run is a separate process. Without `--session <sessionDir>` (the `sessionDir` of an earlier result) or `--session latest`, tools fall into three groups:

- `start_session`, the scans (except `measure_free`; including `relocate_scan`), `health_check`, `organize_plan`, `build_report` and `log_action` **create a new session folder under `%USERPROFILE%\PCCleanup` on every run**; it is the `sessionDir` of the result.
- `measure_free` and `organize_undo` do not use a session and create no folder. `relocate_undo`, and `relocate_apply` with `record`, create none either: without `--session` the action is logged in the session folder that holds the record.
- `clear_folder`, `clean_old_files` and `organize_apply` only work on a list or plan in an existing session, so they **do not create a session**. They return an error right away (exit code `1`, `"sessionDir": null`, with the message `Run scan_cleanup_targets first.`, `Run organize_plan first.` or `Only organize-plan-*.csv files in the current session ...`). Those are the `--lang en` texts; messages follow `--lang`, or the desktop app's setting or the Windows display language when it is not given, and the wording may change between versions. Check the exit code, `ok` and `sessionDir` to tell what happened; do not match on message text. `relocate_apply` with `path` works the same way: it needs the `relocate_scan` result of that session.

`clear_folder` / `clean_old_files` only accept folders listed by `scan_cleanup_targets` **in the same session**, and `organize_apply` only accepts a plan made by `organize_plan` in the same session, so pass the same `--session` to both calls. `--session latest` picks the single newest session folder by name (it must contain `baseline.json`), which may be one the desktop app left behind; if that one cannot be used (for example it is a link that leads outside the sessions folder) you get an error, and it does **not** fall back to an older session. Prefer the explicit path. An explicit `--session` must be an absolute path inside the sessions folder, and `--json-file` must be an existing file on a local disk volume (a relative path is resolved against the current folder), not a UNC or `\\?\` / `\\.\` path, a mapped network drive or a path through a junction or symbolic link; both are checked before the file is opened.

Common reasons `--json-file` is refused (the message is `--json-file must be an existing file on a local drive ...`):

- Any part of the path, including the file itself, that is a link or reparse point stops the read: junctions, symbolic links and any other item with the reparse attribute, such as OneDrive Files On-Demand placeholders that show up as reparse points. A file in OneDrive, or in a Documents or Desktop folder that has been moved into OneDrive, may therefore be refused.
- The drive letter must map to an ordinary local disk volume. A mapped network drive, a `subst` drive letter, a RAM disk, or a drive letter mounted by tools such as VeraCrypt is not accepted (BitLocker, Dev Drive, VHD, Storage Spaces and USB drives are ordinary volumes and work).
- `\x` (root of the current drive) and `C:x` (drive letter followed by a relative path) are not accepted.

In these cases pass the arguments with `--json '<JSON>'`, on stdin (`--json -`) or with `--arg`, or put the file in an ordinary folder on a local disk. These limits are intentional and will not be relaxed: the check runs before the file is opened, so that a path supplied by the caller cannot make the app connect to another computer over SMB.

**Calling it from Windows PowerShell 5.1.** These are PowerShell behaviors, not bugs in the tool:

- PowerShell 5.1 strips the double quotes inside `--json '...'` when it starts a program. Use `--json-file` or `--arg` instead.
- Piping text into a program uses `$OutputEncoding`, which is US-ASCII in 5.1, so non-ASCII characters (for example Chinese folder names) become `?`. Prefer `--json-file` (read as UTF-8) or `--arg`, or set `$OutputEncoding = [Text.UTF8Encoding]::new($false)` first.
- PowerShell decodes a program's output with `[Console]::OutputEncoding`. The tool writes UTF-8, so when the console code page is not UTF-8, set `[Console]::OutputEncoding = [Text.Encoding]::UTF8` before capturing it (for example `$r = pc-cleanup-cli.exe list-tools | ConvertFrom-Json`), or non-ASCII text is garbled.

**`pc-cleanup.exe --cli`.** The desktop app accepts the same commands after `--cli` (it must be the first argument). Its release build is a Windows GUI program, so **PowerShell does not wait for it and drops its exit code** when you run it directly or assign its output (`$o = pc-cleanup.exe --cli ...` returns at once with an empty `$o`). Output and exit codes are only reliable when the output is piped (`pc-cleanup.exe --cli list-tools | Out-String`), when you use `Start-Process -Wait -RedirectStandardOutput`, or from programs that start it with redirected output. Agents should use `pc-cleanup-cli.exe`.

### PowerShell scripts directly

Agents that can run PowerShell can also call the skill's scripts in `skills/pc-cleanup/scripts/windows/` directly, following [SKILL.md](../skills/pc-cleanup/SKILL.md). Scripts that change files take `-Apply` and do a dry run without it. **This route has no confirmation dialog**; the skill's rule to ask before every change is enforced only by the agent following SKILL.md. Prefer `pc-cleanup-cli.exe` or MCP when you want the dialog.

## Linux and macOS

The desktop app, the MCP server and the command line work the same way, with these differences.

- **Requirement:** Python 3.9 or later in a standard system location. Without it, every tool that runs a script returns an error that explains how to install it.
- **Claude Desktop settings:** `~/Library/Application Support/Claude/claude_desktop_config.json` on macOS, `~/.config/Claude/claude_desktop_config.json` on Linux. If the file is a link, the dialog shows the file that will really be rewritten. **Add to Claude Desktop** refuses when the app runs from a dmg, from a temporary macOS location, or from an AppImage whose file cannot be determined.
- **Tools:** `move_to_trash` is added. `scan_installed_apps`, `scan_git_projects`, `scan_app_data`, `organize_plan`, `organize_apply`, `organize_undo`, `relocate_scan`, `relocate_apply` and `relocate_undo` do not exist there and are not listed.
- **Paths:** absolute paths that start with `/`, without `.` or `..` parts.
- **`clear_folder` and `clean_old_files`** delete permanently and accept only caches on a checked list. **`move_to_trash`** can be undone. It takes one item at a time, listed by a scan in the same session, and allows only caches and temp files, recognized build artifacts (`node_modules`, `target`, venv, ...), and single items inside Downloads, Desktop, Documents, Pictures, Music and Movies / Videos. Cloud sync folders and items on a different disk from the Trash are refused.
- **Before asking,** these three tools do a dry run. If the script would refuse, or a related app is running, the result comes back without a dialog.
- **Results** that are not a success carry `outcome` (in `_meta.outcome` for MCP):

| `outcome` | Meaning | CLI exit code |
|---|---|---|
| `not-confirmed` | The dialog was closed by something else, timed out after 5 minutes, or could not be shown | `3` |
| `refused` | The safety check refused the item, or the result could not be recorded; read `output` | `1` |
| `busy` | A related app is running; nothing was changed | `1` |
| `incomplete` | Only part of it was done; read `output` | `1` |
| `interrupted`, `killed` | Stopped midway; read `output` and the session log | `1` |

  A click on Cancel is `"cancelled": true` with exit code `3`, as on Windows.
- **No graphical session, no changes.** The dialog needs a desktop. MCP clients often do not pass `DISPLAY` or `WAYLAND_DISPLAY`; the app then looks for your own graphical session. Over SSH, in a container or in a cron job, changes are refused. Known limitation: on X11 systems that need an `XAUTHORITY` file in a non-standard place, the dialog cannot be shown unless the client passes it.
- **Scripts directly:** `skills/pc-cleanup/scripts/unix/pc_cleanup.py <subcommand>`; changes need `--apply`. This route has no confirmation dialog either.

## Safety

- **Confirmation dialog:** every call with `apply: true` (in MCP, CLI and the desktop app) shows a native dialog with the exact folder or plan. Cancel is the default button. The dialog says whether the request came from an MCP client or the command line. The dialog guards against a model misjudging what to clean; it is **not** a defense against an agent that can run arbitrary commands on this PC, since such an agent could also delete files or drive the screen without this tool.
- **Scope checks** are enforced in the app, not by the agent: `clear_folder` / `clean_old_files` only accept folders from `scan_cleanup_targets`; organize plans and logs must be inside the session folder; `relocate_apply` only accepts candidates from `relocate_scan`, and move records must be inside the sessions folder.
- **No redaction in MCP or CLI mode.** The desktop app's chat can mask user names, paths, the computer name and email addresses before sending to a cloud model. That only applies to the built-in chat. **In MCP and CLI mode, tool results (local paths, file names, program lists) are passed unchanged to the MCP client or calling program**, and from there to whatever model it uses. Choose an agent and model you trust with that data.
- Reports and logs contain local paths and file names. Review them before sharing.
