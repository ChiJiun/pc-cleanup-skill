English | [繁體中文](zh-TW/safety-rules.md)

# Safety Rules and Confirmation Checkpoints

Applies to **Windows, macOS and Linux**. "Recycle Bin" also means the Trash, and `-Apply` also means `--apply`. Rules that name a `.ps1` script or a Windows feature apply to Windows only.

## Always ask the user first

| Action | What the confirmation must make clear |
|---|---|
| Deleting or emptying any file or folder | Path, count, size, whether it rebuilds automatically, whether it can be undone |
| Permanently deleting user data (emptying the Recycle Bin, deleting a VM, deleting user files without the Recycle Bin) | Confirm separately, and state plainly that it **cannot be undone** |
| Direct deletion of Category A temp files and caches (`clean-old-files` without `-Recycle`, `clear-folder`) | May be asked together with the rest of Category A, but you must say explicitly that it is "deleted directly and does not go to the Recycle Bin"; if you did not say so, it does not count as approval |
| Uninstalling software | Which official uninstaller will be used, and whether data inside the program goes with it (game saves, apps inside an emulator) |
| Ending a process | Who started it and whether someone might be using it; processes belonging to other sessions are left alone by default |
| Changing settings (startup, scheduled tasks, registry, power plan, services) | The original value, the new value, and how to change it back |
| Moving user files | Show a preview list first; call out sensitive files separately |
| (Windows) Moving a folder to another drive (`relocate-apply.ps1`), or back (`relocate-undo.ps1`) | From where to where, size, which programs to close, that the copy on C: is **permanently removed only after the contents are verified to match**, and that the data cannot be read if the other drive fails or is disconnected |
| Actions that need administrator rights | Hand them to the user to do, with steps |

Approval covers only what was asked at that moment. For example, approving "Category A" does not approve Category B, and approving deletion of the TEST1 VM does not approve deleting any other VM.

## Never do

- Delete, move, end a process, or change a setting without confirmation.
- Delete data that a junction points to on another drive and that is still in use (for example `C:\Users\<user>\anaconda3` → `D:\...\anaconda3`).
- Delete a folder with `Remove-Item -Recurse`. In Windows PowerShell 5.1 it follows junctions and directory symlinks inside the folder and deletes what they point to. Use `clear-folder.ps1` or `Remove-PccTree` (in `common.ps1`), which remove links as links.
- Work around a refusal from `clean-old-files.ps1`, `clear-folder.ps1`, `organize-plan.ps1` or `relocate-apply.ps1` (for example by pointing a junction at the folder or deleting by hand). The refusal means the location holds system, program or personal data.
- "Uninstall" a program by deleting its install folder.
- Open or read files that look like they contain passwords, recovery codes, IDs, or financial data; or send such file names or contents to any external service.
- Try to bypass UIPI, UAC, or any other permission boundary (for example by scripting clicks on an elevated window).
- Report estimates to make the numbers look better; report only measured values, and label any estimate as such.
- Report a folder moved to another drive as deleted, or its size as space saved overall. It frees C: and uses the other drive.
- Delete `*.pcc-old-*` or `*.pcc-restoring-*` folders by hand. They can hold the only complete copy of an interrupted move; use `relocate-undo.ps1`.
- Clean temp data or processes of AI tools, IDEs, or dev servers that are currently running.
- Run git in a repository, or open any file inside `.git`, while scanning. `scan-git-projects.ps1` lists repositories from the file system only (names, sizes, times; no junction or symbolic link is followed), because a repository may come from someone else and its settings or pointer files can make git or PowerShell connect to another computer over SMB, or run commands named in the repository. Whether a repository is pushed is for the user to check with git themselves.
- Delete a git repository or a worktree by script, or call a repository pushed or safe to delete; the user checks with git and deletes it themselves. The same goes for project artifacts on Windows, where this version has no script for that. On macOS and Linux, `trash` can move recognized build artifacts to the Trash after the user agrees.
- (Windows) Look for git repositories in `Downloads`, `Desktop`, OneDrive, temp folders or `AppData`. By default the git scan looks only in common developer folders (see cleanup-catalog); `-Roots` must be on a local fixed drive and should not point at places with files of unknown origin.

### macOS and Linux

- Run the script with `sudo` or as root, or run a `sudo` command for the user. Give them the official command instead.
- Install Python, the Xcode Command Line Tools or any package for the user.
- Delete a cache permanently when the script does not recognize it, or use `rm -rf` after `clear-folder`, `clean-old-files` or `trash` refused. The refusal means the data may not be rebuildable or is not the script's to handle.
- Add `--allow-git-repos` before the user has confirmed that no git repository inside is needed.
- Empty the Trash for the user.
- Organize files with your own bulk moves. File organization is available on Windows only.
- Move a folder to another drive and link it yourself. That feature is available on Windows only.

## Dry runs and logging

- Every script that changes files runs as a dry run by default; `-Apply` (Windows) or `--apply` (macOS, Linux) is required to act.
- Every real action must appear in `actions.jsonl`, including skipped and pending items, so the report is complete.
- Deleting old files, organizing files and moving folders to another drive must leave a per-file record (`clean-old-files-*.log`, `organize-log-*.csv`, `relocate-*-files.csv`).
- macOS and Linux: `trash` writes a `pending` entry before each move. If no result for the same item follows, the move was cut short; see "After an interruption" in [unix-guide.md](unix-guide.md).
- A copy of the organize log and the undo script must also be kept inside the organized folder, so the changes can still be undone if the session folder is cleaned up.
