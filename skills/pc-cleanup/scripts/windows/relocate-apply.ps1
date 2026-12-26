# 把 C 槽的一個大資料夾搬到另一顆本機磁碟，原位置留下 junction，原本的路徑照常可用。可用 relocate-undo.ps1 搬回來。
# 預設只試跑（只檢查，不複製）；加上 -Apply 才執行。
# 步驟（每一步之前先把 state 寫進 relocate-*.json，中途當機或斷電時看得出停在哪裡）：
#   檢查 → copying：複製並逐檔核對（相對路徑、大小、時間、屬性、SHA256）→ renaming：原位置改名，失敗代表使用中，停下
#   → 再確認原本那份在複製之後沒有變動 → linking：建立 junction 並經由它讀一遍 → removing：移除改名後的原本那份 → done
# 連結建立之前失敗：原本那份就是正本，一律改回原名。removing 移除每個檔案之前，都當場確認新位置有獨立而且內容相同的一份。
# -Record：接續停在 removing 的搬移，把剩下的原本那份清掉。其他步驟中斷時用 relocate-undo.ps1 復原。
# 試跑的最後會印出 [plan <代號>]；-ExpectPlan 是 App 用的：使用者確認之後情況變了（代號不同）就不執行。
param(
    [Parameter(Mandatory)][string]$SessionDir,
    [string]$Path,
    [string]$DestinationParent,
    [string]$Record,
    [switch]$AllowExternal,
    [switch]$Apply,
    [string]$ExpectPlan,
    [ValidateSet('zh-TW', 'en')][string]$Lang
)
. "$PSScriptRoot\common.ps1"
$ErrorActionPreference = 'Stop'   # C# 的例外預設不會中止腳本；沒有接住的錯誤一定要停下，不能繼續往下印成功
$SessionDir = Get-PccSessionDir $SessionDir
Initialize-PccRelocate
$category = Msg '搬到其他磁碟' 'Move to another drive'

function Complete-Relocation($Rec) {
    # 連結已經能用之後：移除改名後的原本那份，量測釋放的空間，寫紀錄
    $old = (Get-PccRelocateNames $Rec).Old
    $gone = if ([PccRelocate]::Kind($old) -ne 'none') { Get-PccRelocateGoneText $Rec @($Rec.dest, $old) }
    Save-PccRelocateRecord $Rec 'removing'
    $before = Get-PccFreeBytes $Rec.source; $r0 = [PccRelocate]::Removed
    $left = @(Remove-PccRelocateCopy $old $Rec.dest -Whole)
    $measured = [int64][math]::Max([int64]0, (Get-PccFreeBytes $Rec.source) - $before)
    $removed = [PccRelocate]::Removed - $r0
    # 釋放量不會比移除的檔案還多；多出來的是其他程式同時刪除的
    $freed = [int64][math]::Min($measured, $removed)
    $Rec.freedBytes = [int64]$Rec.freedBytes + $freed
    $dd = $Rec.dest.Substring(0, 2); $sd = $Rec.source.Substring(0, 2)
    $size = Format-PccSize $Rec.bytes
    if (-not $left.Count) { Save-PccRelocateRecord $Rec 'done' }
    $note = Msg "搬移，不是刪除：$sd 釋放 $(Format-PccSize $freed)，資料（$size，$($Rec.files) 個檔案）改為佔用 $dd。$dd 損壞或中斷連接時這些資料會讀不到。" "Moved, not deleted: $(Format-PccSize $freed) freed on $sd; the data ($size, $($Rec.files) files) now takes up space on $dd. It cannot be read if $dd fails or is disconnected."
    $odd = Get-PccRelocateMeasureNote $measured $removed
    $note += "$odd$gone"
    if ($left.Count) { $note = Msg "還沒完成：新位置和原本那份有 $($left.Count) 個項目對不起來，所以原本那份沒有移除：$old" "Not finished: $($left.Count) item(s) of the original could not be matched at the new location, so the original was not removed: $old" }
    Write-PccRelocateAction @{ SessionDir = $SessionDir; Category = $category; Action = (Msg "把 $($Rec.source) 搬到 $($Rec.dest)" "Move $($Rec.source) to $($Rec.dest)"); Target = $Rec.source
        Command = $(if ($Record) { "relocate-apply.ps1 -Record `"$($Rec.file)`" -Apply" } else { "relocate-apply.ps1 -Path `"$($Rec.source)`" -DestinationParent `"$(Split-Path $Rec.dest -Parent)`" -Apply" })
        BytesFreed = $freed; Result = $(if ($left.Count -or $gone) { 'partial' } else { 'done' }); Reversible = 'undo-script'; UndoHint = (Get-PccRelocateUndoHint $Rec); Evidence = (Split-Path $Rec.file -Leaf); Note = $note }
    if ($left.Count) {
        Msg "沒有完成。連結 $($Rec.source) 已經指向 $($Rec.dest)，但原本那份沒有移除，仍在：$old" "Not finished. The link $($Rec.source) leads to $($Rec.dest), but the original was not removed and is still in: $old"
        Show-Unmatched $Rec $left
        Msg "紀錄：$($Rec.file)" "Record: $($Rec.file)"
        exit 1
    }
    Msg "已搬到 $($Rec.dest)，原位置 $($Rec.source) 是連結，原本的路徑照常可用。" "Moved to $($Rec.dest). $($Rec.source) is now a link, so the original path keeps working."
    Msg "$sd 釋放 $(Format-PccSize $freed)；$dd 多佔用約 $size。" "$(Format-PccSize $freed) freed on $sd; about $size more is used on $dd."
    if ($odd) { $odd.Trim() }
    if ($gone) { $gone }
    Msg "紀錄（還原時需要）：$($Rec.file)" "Record (needed to undo): $($Rec.file)"
}
function Show-Unmatched($Rec, $Left) {
    Get-PccRelocateLeftText (Get-PccRelocateNames $Rec).Old $Left
    Msg '可能是搬移之後正常的修改或刪除，也可能是新位置的檔案損壞或遺失。請逐項比對：要保留的複製到新位置或別的地方，確定不需要的從上面那個資料夾刪掉，再用 -Record 執行一次；也可以用 relocate-undo.ps1 搬回來。' 'These may be ordinary edits or deletions made after the move, or files damaged or lost at the new location. Compare them one by one: copy what you need to the new location or elsewhere, delete what you do not need from the folder above, then run again with -Record. You can also move everything back with relocate-undo.ps1.'
}
function Assert-Plan([string]$Plan) {
    if ($ExpectPlan -and $ExpectPlan -ne $Plan) { throw (Msg "情況和確認時不同（$ExpectPlan → $Plan），什麼都沒有改動。請重新試跑再確認。" "The situation is no longer what was confirmed ($ExpectPlan -> $Plan); nothing was changed. Do a dry run and confirm again.") }
}

function Resume-Relocation {
    # ---- 接續：只清掉剩下的原本那份 ----
    $rec = Read-PccRelocateRecord (Resolve-Path -LiteralPath $Record).ProviderPath $SessionDir
    $old = (Get-PccRelocateNames $rec).Old
    if ($rec.state -ne 'removing' -or [PccRelocate]::JunctionTarget($rec.source) -ne $rec.dest -or [PccRelocate]::Kind($rec.dest) -ne 'dir') {
        throw (Msg "這筆搬移不能接續（目前的狀態是 $($rec.state)，或連結、新位置不在）。要復原請用 relocate-undo.ps1。" "This move cannot be continued (its state is $($rec.state), or the link or the new location is missing). Use relocate-undo.ps1 to put things back.")
    }
    Assert-Plan 'finish-move'
    if ($Apply) {
        Assert-PccLogWritable $SessionDir @($rec.source, $rec.dest)
        Msg "接續搬移：重新核對新位置，內容都相同才移除原本那份 $old" "Continuing the move: checking the new location again; the original $old is removed only if everything matches"
        Complete-Relocation $rec
        return
    }
    $left = @(Remove-PccRelocateCopy $old $rec.dest -Test)
    if ([PccRelocate]::Kind($old) -ne 'none') { Get-PccRelocateGoneText $rec @($rec.dest, $old) }
    Show-PccSessionConflict $SessionDir $rec.source
    if ($left.Count) {
        Show-Unmatched $rec $left
        Msg '試跑模式：沒有改動任何檔案。上面的項目處理好之前，加上 -Apply 也不會移除任何東西。' 'Dry run: nothing was changed. Until the items above are dealt with, -Apply will not remove anything either.'
        exit 1
    }
    Msg "剩下的原本那份（$old）每個檔案在新位置都有相同的內容，會永久移除（不進資源回收筒）。" "Every file left in the original ($old) has an identical copy at the new location; it will be removed permanently (not to the Recycle Bin)."
    Msg '試跑模式：沒有改動任何檔案。確認後加上 -Apply 執行。 [plan finish-move]' 'Dry run: nothing was changed. Add -Apply after confirming. [plan finish-move]'
}

function Start-Relocation {
    # ---- 檢查 ----
    if (-not $Path -or -not $DestinationParent) { throw (Msg '需要 -Path（要搬的資料夾）與 -DestinationParent（另一顆磁碟上的上層資料夾），或 -Record。' '-Path (the folder to move) and -DestinationParent (a parent folder on another drive), or -Record, are required.') }
    $source = Resolve-PccRelocatePath $Path
    $parent = Resolve-PccRelocatePath $DestinationParent
    function Deny([string]$Why) { throw (Msg "拒絕搬移，什麼都沒有改動：$source（$Why）。" "Refused to move, nothing was changed: $source ($Why).") }
    switch ([PccRelocate]::Kind($source)) {
        'none' { Deny (Msg '找不到這個資料夾' 'folder not found') }
        'link' { Deny (Msg "已經是連結，指向 $([PccRelocate]::JunctionTarget($source))" "already a link, pointing to $([PccRelocate]::JunctionTarget($source))") }
        'other' { Deny (Msg '不是資料夾' 'not a folder') }
    }
    $source = Get-PccFinalPath $source   # 用磁碟上實際的大小寫
    $why = Get-PccRelocateSourceReason $source
    if ($why) { Deny $why }
    $dest = Join-Path $parent (Split-Path $source -Leaf)
    $testRoot = Get-PccRelocateTestRoot
    $testMode = [bool]($testRoot -and (Test-PccUnder $source $testRoot) -and (Test-PccUnder $dest $testRoot))
    if ($testMode) { Msg '【測試模式】允許搬到同一顆磁碟，只用於自動測試。' '[TEST MODE] Moving within the same drive is allowed; for automated tests only.' }
    if ((Test-PccUnder $dest $source) -or (Test-PccUnder $source $dest)) { Deny (Msg '目的地和來源重疊' 'the destination overlaps the source') }
    $anchor = Get-PccRelocateAnchor $dest
    if (-not $testMode) {
        $sv = Get-PccVolumeId $source; $dv = Get-PccVolumeId $anchor
        if (-not $sv -or -not $dv) { Deny (Msg '無法確認來源與目的地在哪個磁碟區' 'cannot tell which volumes the source and destination are on') }
        if ($sv -eq $dv) { Deny (Msg '目的地和來源在同一顆磁碟，搬了不會釋放空間' 'the destination is on the same drive, so no space would be freed') }
        $why = Get-PccRelocateDriveReason $parent.Substring(0, 1) -AllowExternal:$AllowExternal
        if ($why) { Deny (Msg "目的磁碟 $($parent.Substring(0, 2))：$why" "destination drive $($parent.Substring(0, 2)): $why") }
    }
    if ((New-Object System.IO.DriveInfo $source.Substring(0, 1)).DriveFormat -ne 'NTFS') { Deny (Msg '來源不在 NTFS 磁碟上，無法建立連結與確認硬連結' 'the source is not on an NTFS drive, so links cannot be created or checked') }
    $why = Get-PccRelocateDestReason $dest
    if ($why) { Deny (Msg "目的地 $dest：$why" "destination ${dest}: $why") }
    $why = Get-PccRelocateOverlap $SessionDir $source $dest
    if ($why) { Deny $why }
    if ([PccRelocate]::Kind($dest) -ne 'none') { Deny (Msg "目的地已經有同名項目：$dest" "something already exists at the destination: $dest") }
    if ([System.IO.File]::GetAttributes($anchor) -band ([System.IO.FileAttributes]::Compressed -bor [System.IO.FileAttributes]::Encrypted)) { Deny (Msg "目的地的上層資料夾有開啟 NTFS 壓縮或加密：$anchor" "the destination's parent folder has NTFS compression or encryption turned on: $anchor") }
    # 5.1 的檔案指令有 260 字上限；暫存名稱會多 22 個字
    if ($source.Length -gt 200 -or $dest.Length -gt 200) { Deny (Msg '路徑太長' 'the path is too long') }

    $known = Get-PccRelocateKnown $source
    $users = @(Get-PccRelocateUsers -Paths $source -Names $(if ($known) { $known.Procs } else { @() }))
    if ($known -and $known.Official) { Msg "提示：$($known.Name) 有官方的改位置方式，建議優先使用：$($known.Official)" "Note: $($known.Name) has an official way to change its location, which is preferred: $($known.Official)" }
    $list = [PccRelocate]::List($source, $false)
    $need = Get-PccRelocateNeed $list
    Msg "來源：$source（$(Format-PccSize $list.Bytes)，$($list.Files) 個檔案、$($list.Dirs) 個資料夾）" "From: $source ($(Format-PccSize $list.Bytes), $($list.Files) files, $($list.Dirs) folders)"
    $di = New-Object System.IO.DriveInfo $dest.Substring(0, 1)
    Msg "搬到：$dest（可用空間 $(Format-PccSize $di.AvailableFreeSpace)，搬完約剩 $(Format-PccSize ([math]::Max([int64]0, $di.AvailableFreeSpace - $need)))）" "To: $dest ($(Format-PccSize $di.AvailableFreeSpace) free, about $(Format-PccSize ([math]::Max([int64]0, $di.AvailableFreeSpace - $need))) left afterwards)"
    if ($list.Problems.Count) {
        Get-PccRelProblemText $list
        Deny (Msg "裡面有 $($list.Problems.Count) 個不能搬的項目，見上面" "it contains $($list.Problems.Count) item(s) that cannot be moved, listed above")
    }
    # 有些程式會用搬移後的實際位置（而不是原本的路徑）開檔，不能因此多出超過 260 字的路徑
    if ($dest.Length + 1 + $list.LongestRel.Length -ge 260 -and $source.Length + 1 + $list.LongestRel.Length -lt 260) { Deny (Msg '搬過去之後有檔案的路徑會超過 260 字，請選比較短的目的地' 'some file paths would exceed 260 characters at the destination; choose a shorter one') }
    $why = Get-PccRelocateSpaceReason $need $di.AvailableFreeSpace $di.TotalSize
    if ($why) { Deny (Msg "目的磁碟$why" "destination drive: $why") }
    if ($users.Count) {
        Msg "中止：這些程式看起來正在使用這個資料夾，請先關閉：$($users -join ', ')" "Aborted: these programs seem to be using this folder; close them first: $($users -join ', ')"
        if ($Apply) { Write-PccRelocateAction @{ SessionDir = $SessionDir; Category = $category; Action = (Msg "把 $source 搬到 $dest" "Move $source to $dest"); Target = $source; Result = 'skipped'; Note = (Msg "使用中：$($users -join ', ')" "In use by: $($users -join ', ')") } }
        exit 1
    }
    if (-not $Apply) {
        Show-PccSessionConflict $SessionDir @($source, $dest)
        Msg '試跑模式：沒有搬動任何檔案。實際執行時會先複製並逐檔核對，內容相同後才永久移除原位置那份（不進資源回收筒），並在原位置留下連結。確認後加上 -Apply 執行。 [plan move]' 'Dry run: nothing was moved. The real run copies first, verifies every file, permanently removes the original only after the contents match (not to the Recycle Bin), and leaves a link in its place. Add -Apply after confirming. [plan move]'
        return
    }
    Assert-PccLogWritable $SessionDir @($source, $dest)

    # ---- 執行 ----
    $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $base = "relocate-$(Get-Date -Format 'yyyyMMdd-HHmmss')-$id"
    $rec = [pscustomobject][ordered]@{
        tool = 'pcc-relocate'; schemaVersion = 1; id = $id; state = ''; createdAt = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK'); updatedAt = ''
        source = $source; dest = $dest; bytes = $list.Bytes; files = $list.Files; dirs = $list.Dirs; freedBytes = [int64]0; attributes = $list.Root.Attr
        manifest = "$base-files.csv"; undoManifest = "$base-undo-files.csv"; testMode = $testMode; error = ''
        file = Join-Path $SessionDir "$base.json"
    }
    $names = Get-PccRelocateNames $rec
    $manifest = Join-Path $SessionDir $rec.manifest
    $made = New-Object System.Collections.Generic.List[string]
    $stage = Msg '複製與核對' 'copying and verifying'
    try {
        $up = $parent; while (-not [System.IO.Directory]::Exists($up)) { $made.Add($up); $up = Split-Path $up -Parent }
        [void][System.IO.Directory]::CreateDirectory($parent)
        [PccRelocate]::SaveList($list, $manifest)
        Save-PccRelocateRecord $rec 'copying'
        Msg '複製並核對中…' 'Copying and verifying...'
        Copy-PccRelocateTree $list $source $dest $manifest

        $stage = Msg '原位置改名' 'renaming the original'
        Save-PccRelocateRecord $rec 'renaming'
        $e = [PccRelocate]::Rename($source, $names.Old)
        if ($e) { throw (Msg "資料夾正在使用中，或沒有權限改名（Windows $e）。請關閉使用它的程式、終端機與檔案總管視窗後再試" "the folder is in use or may not be renamed (Windows $e). Close programs, terminals and Explorer windows using it and try again") }
        Invoke-PccRelocateTestStop $rec 'renamed'
        # 改名成功代表裡面沒有開著的檔案，之後不會再有人從原本的路徑寫入；這時再比一次才不會漏掉複製期間的變動
        $diff = [PccRelocate]::Compare($list, [PccRelocate]::List($names.Old, $false), $names.Old, 'same')
        if ($diff.Count) { throw (Msg "複製期間原本的資料夾有變動（$(@($diff | Select-Object -First 3) -join '; ')）" "the original folder changed while it was being copied ($(@($diff | Select-Object -First 3) -join '; '))") }

        $stage = Msg '建立連結' 'creating the link'
        Save-PccRelocateRecord $rec 'linking'
        [PccRelocate]::CreateJunction($source, $dest, $rec.attributes)
        Invoke-PccRelocateTestStop $rec 'linked'
        if ((Get-PccFinalPath $source) -ne $dest) { throw (Msg '連結沒有指向新位置' 'the link does not lead to the new location') }
        $diff = [PccRelocate]::Compare($list, [PccRelocate]::List($source, $false), $source, 'light')
        if ($diff.Count) { throw (Msg "經由連結讀到的內容不符（$(@($diff | Select-Object -First 3) -join '; ')）" "what is read through the link does not match ($(@($diff | Select-Object -First 3) -join '; '))") }
    } catch {
        $why = Get-PccRelError $_
        $stuck = Restore-PccRelocateOriginal $rec -Mine:([PccRelocate]::Created -eq $dest)
        if (-not $stuck) { foreach ($d in $made) { try { [System.IO.Directory]::Delete($d, $false) } catch { } } }
        $rec.error = $why
        # 沒有完全復原時保留原來的 state，relocate-undo.ps1 才知道停在哪裡
        try { Save-PccRelocateRecord $rec $(if ($stuck) { $rec.state } else { 'failed' }) } catch { }
        if (-not $stuck) { Remove-PccRelocateSideRecord $rec }
        $where = if ($stuck) { Msg "沒有完全復原：$stuck。紀錄：$($rec.file)（可用 relocate-undo.ps1 處理）" "Not fully put back: $stuck. Record: $($rec.file) (use relocate-undo.ps1)" } else { Msg "已復原，資料完整留在原位置 $source" "Everything was put back; the data is intact at $source" }
        Write-PccRelocateAction @{ SessionDir = $SessionDir; Category = $category; Action = (Msg "把 $source 搬到 $dest" "Move $source to $dest"); Target = $source; Result = 'failed'
            Reversible = $(if ($stuck) { 'undo-script' } else { 'yes' }); UndoHint = $(if ($stuck) { Get-PccRelocateUndoHint $rec } else { Msg '沒有改動，不需要還原' 'Nothing changed; no undo needed' }); Evidence = (Split-Path $rec.file -Leaf); Note = "$stage：$why。$where" }
        throw (Msg "搬移失敗（$stage）：$why。$where。" "The move failed ($stage): $why. $where.")
    }
    try { Complete-Relocation $rec } catch {
        # 資料已經搬好、連結也能用；原本那份還在（全部或一部分）
        throw (Msg "資料已搬到 $dest，連結可以使用，但移除原本那份時失敗：$(Get-PccRelError $_)。剩下的在 $($names.Old)。可以用 -Record 接續，或用 relocate-undo.ps1 搬回來。紀錄：$($rec.file)" "The data was moved to $dest and the link works, but removing the original failed: $(Get-PccRelError $_). What is left is in $($names.Old). Continue with -Record, or move it back with relocate-undo.ps1. Record: $($rec.file)")
    }
}

Enter-PccRelocateLock
try { if ($Record) { Resume-Relocation } else { Start-Relocation } } finally { Exit-PccRelocateLock }
