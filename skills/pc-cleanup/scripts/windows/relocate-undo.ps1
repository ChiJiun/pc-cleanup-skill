# 依搬移紀錄（relocate-*.json）把資料夾搬回原位置並移除連結，也用來處理中途中斷的搬移。
# 預設只試跑；加上 -Apply 才執行。
# 完整搬回：檢查 → undo-copying：從新位置複製回原位置旁邊並逐檔核對 → undo-swapping：新位置改名（失敗代表使用中，停下）、確認沒有變動、
#   移除連結、換上搬回的那份 → undo-removing：移除新位置那份 → undone。undo-removing 之前失敗會復原成搬移後的樣子（連結照常可用）。
# 中斷的搬移：依磁碟上實際的狀況判斷（Get-Situation），state 只用來縮小範圍。
# 移除任何一份之前，都當場確認另一邊有獨立而且內容相同的檔案（Remove-PccRelocateCopy），確認不了的留著、列出來，結束代碼是 1。
# -Record 也可以給新位置旁邊的 <新位置>.pcc-relocate.json（原本的工作階段資料夾已經刪掉時）。
# 試跑的最後會印出 [plan <代號>]；-ExpectPlan 是 App 用的：使用者確認之後情況變了（代號不同）就不執行。
param(
    [Parameter(Mandatory)][string]$SessionDir,
    [Parameter(Mandatory)][string]$Record,
    [switch]$Apply,
    [string]$ExpectPlan,
    [ValidateSet('zh-TW', 'en')][string]$Lang
)
. "$PSScriptRoot\common.ps1"
$ErrorActionPreference = 'Stop'   # C# 的例外預設不會中止腳本；沒有接住的錯誤一定要停下，不能繼續往下印成功
$SessionDir = Get-PccSessionDir $SessionDir
Initialize-PccRelocate
$category = Msg '從其他磁碟搬回' 'Move back from another drive'

function Get-Situation {
    # S：原位置，D：新位置，Old：搬移時改名的原本那份，Restoring：搬回到一半的複本，DestOld：還原時改名的新位置那份
    $s0 = [PccRelocate]::Kind($S); $d0 = [PccRelocate]::Kind($D); $old = [PccRelocate]::Kind($n.Old); $rest = [PccRelocate]::Kind($n.Restoring); $do = [PccRelocate]::Kind($n.DestOld)
    if ($s0 -eq 'link' -and [PccRelocate]::JunctionTarget($S) -ne $D) { return 'other-link' }
    if ($s0 -eq 'other') { return 'occupied' }
    if ($s0 -eq 'dir') {
        # 原位置是真正的資料夾
        if ($rec.state -eq 'undone') { return 'nothing' }
        if ($rec.state -in 'undo-swapping', 'undo-removing' -and $rest -eq 'none' -and $d0 -eq 'none') { if ($do -eq 'none' -and $old -eq 'none') { return 'close-record' } else { return 'finish-undo' } }
        if ($old -ne 'none' -or $rest -ne 'none' -or $do -ne 'none') { return 'occupied' }
        if ($rec.state -in 'copying', 'renaming', 'linking', 'failed') {
            if ($d0 -eq 'none') { if ($rec.state -eq 'failed') { return 'nothing' } else { return 'close-record' } }
            if (Test-PccRelocateDestOwned $rec) { return 'drop-copy' }
            if ($rec.state -eq 'failed') { return 'nothing' } else { return 'not-ours' }
        }
        return 'occupied'
    }
    # 原位置是連結，或什麼都沒有
    if ($old -eq 'dir') {
        # 連結還沒建立：原本那份就是正本
        if ($s0 -eq 'none' -and $rec.state -in 'renaming', 'linking') { return 'swap-back' }
        # 新位置的資料不見了：只剩原本那份
        if ($d0 -eq 'none' -and $do -eq 'none' -and $rest -eq 'none') { return 'swap-back' }
        # 連結用過了：新位置的每個檔案在原本那份都有相同的一份，才能直接換回來
        if ($d0 -eq 'dir' -and $rec.state -notlike 'undo-*' -and -not @(Remove-PccRelocateCopy $D $n.Old -Test).Count) { return 'swap-back' }
    }
    if ($d0 -eq 'dir' -and $do -ne 'none') { return 'occupied' }
    if ($d0 -eq 'dir' -or ($d0 -eq 'none' -and $do -eq 'dir')) { if (Test-PccRelocateDestOwned $rec) { return 'copy-back' } else { return 'not-ours' } }
    return 'lost'
}
function Get-Places {
    # 相關位置目前有哪些資料夾，讓使用者知道資料在哪裡
    @(foreach ($p in $S, $n.Old, $n.Restoring, $D, $n.DestOld) { if ([PccRelocate]::Kind($p) -ne 'none') { $p } }) -join (Msg '、' ', ')
}
function Stop-Undo([string]$Why) { throw (Msg "無法還原，什麼都沒有改動：$Why。" "Cannot undo, nothing was changed: $Why.") }
function Write-UndoAction([string]$Result, [int64]$Freed, [string]$Note) {
    Write-PccRelocateAction @{ SessionDir = $SessionDir; Category = $category; Action = (Msg "把 $D 搬回 $S" "Move $D back to $S"); Target = $S; Command = "relocate-undo.ps1 -Record `"$($rec.file)`" -Apply"
        BytesFreed = $Freed; Result = $Result; Reversible = $(if ($Result -eq 'done') { 'yes' } else { 'undo-script' }); UndoHint = $(if ($Result -eq 'done') { Msg '可以再用 relocate-apply.ps1 搬一次' 'It can be moved again with relocate-apply.ps1' } else { Get-PccRelocateUndoHint $rec }); Evidence = (Split-Path $rec.file -Leaf); Note = $Note }
}
function Show-KeepHelp {
    Msg '可能是正常的修改或刪除，也可能是檔案損壞或遺失。請逐項比對：要保留的先複製出來，確定不需要的從上面列出的資料夾刪掉，再執行一次。' 'These may be ordinary edits or deletions, or damaged or lost files. Compare them one by one: copy out what you need, delete what you do not need from the folder listed above, then run again.'
}

function Undo-Relocation {
    $rec = Read-PccRelocateRecord (Resolve-Path -LiteralPath $Record).ProviderPath $SessionDir
    $n = Get-PccRelocateNames $rec
    $undoManifest = Join-Path (Split-Path $rec.file -Parent) $rec.undoManifest
    $S = $rec.source; $D = $rec.dest; $dd = $D.Substring(0, 2); $sd = $S.Substring(0, 2)
    Msg "搬移紀錄：$S → $D（狀態 $($rec.state)，更新於 $($rec.updatedAt)）" "Move record: $S -> $D (state $($rec.state), updated $($rec.updatedAt))"
    $sit = Get-Situation
    switch ($sit) {
        'nothing' { Msg '資料已經在原位置，沒有需要還原的。' 'The data is already at its original location; there is nothing to undo.'; return }
        'close-record' { Msg '資料已經在原位置，也沒有殘留。只會把紀錄標成已處理，不動任何檔案。' 'The data is already at its original location and nothing is left over. Only the record will be marked as handled; no files are touched.' }
        'other-link' { Stop-Undo (Msg "原位置的連結指向別的地方：$([PccRelocate]::JunctionTarget($S))" "the link at the original location points somewhere else: $([PccRelocate]::JunctionTarget($S))") }
        'occupied' { Stop-Undo (Msg "這些位置的內容和紀錄對不起來，可能有別的資料夾占用了原本的名稱，請先自行比對並移開。目前有資料的位置：$(Get-Places)" "what is at these locations does not match the record; another folder may have taken one of the names. Compare them and move it away first. Locations that have data now: $(Get-Places)") }
        'not-ours' { Stop-Undo (Msg "沒辦法確認 $D 是這次搬移的資料：原位置沒有指向它的連結，旁邊也沒有這次搬移的紀錄。目前有資料的位置：$(Get-Places)" "$D cannot be confirmed as the data of this move: there is no link to it at the original location and no record of this move next to it. Locations that have data now: $(Get-Places)") }
        'lost' { Stop-Undo (Msg "找不到搬移後的資料（$D）。$(if ($x = Get-Places) { "目前有資料的位置：$x" })" "the moved data was not found ($D). $(if ($x = Get-Places) { "Locations that have data now: $x" })") }
        'drop-copy' { Msg "搬移沒有完成，資料在原位置。會移除新位置不完整或多餘的複本：$D（只刪「原位置現在有相同內容，或只是沒寫完」的檔案，其他的留著）" "The move did not finish and the data is at its original location. The incomplete or extra copy will be removed: $D (only files whose content exists at the original location now, or that were only partly written; anything else is kept)" }
        'swap-back' { Msg "會把原本那份 $($n.Old) 改回原名 $S（不用重新複製）$(if ([PccRelocate]::Kind($S) -eq 'link') { '，並移除連結' })；再移除新位置 $D 裡內容相同的複本，不同的留著。" "The original $($n.Old) will be renamed back to $S (nothing is copied again)$(if ([PccRelocate]::Kind($S) -eq 'link') { ' and the link removed' }); then the identical copies at the new location $D are removed and anything different is kept." }
        'finish-undo' { Msg "資料已經搬回原位置。會重新核對，內容相同才移除剩下的那份：$(@($n.DestOld, $n.Old | Where-Object { [PccRelocate]::Kind($_) -ne 'none' }) -join '、')" "The data is already back at its original location. What is left of the other copy is checked again and removed only if it matches: $(@($n.DestOld, $n.Old | Where-Object { [PccRelocate]::Kind($_) -ne 'none' }) -join ', ')" }
        'copy-back' { Msg "會把資料從 $D 複製回 $S，逐檔核對內容相同後，才移除連結與 $dd 那份（不進資源回收筒）。" "The data will be copied from $D back to $S; the link and the copy on $dd are removed only after every file matches (not to the Recycle Bin)." }
    }
    if ($ExpectPlan -and $ExpectPlan -ne $sit) { throw (Msg "情況和確認時不同（$ExpectPlan → $sit），什麼都沒有改動。請重新試跑再確認。" "The situation is no longer what was confirmed ($ExpectPlan -> $sit); nothing was changed. Do a dry run and confirm again.") }

    $from = if ([PccRelocate]::Kind($D) -eq 'dir') { $D } else { $n.DestOld }
    if ($sit -eq 'copy-back') {
        $known = Get-PccRelocateKnown $S
        $users = @(Get-PccRelocateUsers -Paths @($S, $D) -Names $(if ($known) { $known.Procs } else { @() }))
        if ($users.Count) { Stop-Undo (Msg "這些程式看起來正在使用，請先關閉：$($users -join ', ')" "these programs seem to be using it; close them first: $($users -join ', ')") }
        $list = [PccRelocate]::List($from, $false)
        if ($list.Problems.Count) { Get-PccRelProblemText $list; Stop-Undo (Msg "裡面有 $($list.Problems.Count) 個不能搬的項目，見上面。目前有資料的位置：$(Get-Places)" "it contains $($list.Problems.Count) item(s) that cannot be moved, listed above. Locations that have data now: $(Get-Places)") }
        Msg "大小：$(Format-PccSize $list.Bytes)，$($list.Files) 個檔案" "Size: $(Format-PccSize $list.Bytes), $($list.Files) files"
        $di = New-Object System.IO.DriveInfo $S.Substring(0, 1)
        $why = Get-PccRelocateSpaceReason (Get-PccRelocateNeed $list) $di.AvailableFreeSpace $di.TotalSize
        if ($why) { Stop-Undo (Msg "原磁碟$why" "original drive: $why") }
    }
    if (-not $Apply) {
        # 原本那份還在、連結又用過時，兩邊可能已經不同：列出來讓使用者先決定
        if ($sit -in 'copy-back', 'swap-back' -and [PccRelocate]::Kind($n.Old) -eq 'dir' -and [PccRelocate]::Kind($S) -eq 'link') {
            $miss = @(if ([PccRelocate]::Kind($from) -eq 'dir') { Remove-PccRelocateCopy $n.Old $from -Test })
            if ($miss.Count) {
                Get-PccRelocateLeftText $n.Old $miss
                if ($sit -eq 'swap-back') { Msg '還原後會以原本那份為準，上面這些檔案都會回到原位置。' 'The original is put back as it is, so the files above will be at the original location again.' }
                else { Msg '還原後原位置會是新位置目前的內容；上面這些檔案的原本版本會留在原來的資料夾，不會刪除。' 'After the undo the original location has the current content of the new location; the original versions of the files above are kept in the folder they are in now.' }
            }
            Get-PccRelocateGoneText $rec @($from, $n.Old)
        }
        if ($sit -eq 'finish-undo') { $bad = 0; foreach ($p in $n.DestOld, $n.Old) { $left = @(Remove-PccRelocateCopy $p $S -Test); if ($left.Count) { $bad++; Get-PccRelocateLeftText $p $left } }; if ($bad) { Show-KeepHelp } }
        Show-PccSessionConflict $SessionDir @($S, $D)
        Msg "試跑模式：沒有搬動任何檔案。確認後加上 -Apply 執行。 [plan $sit]" "Dry run: nothing was moved. Add -Apply after confirming. [plan $sit]"
        return
    }
    Assert-PccLogWritable $SessionDir @($S, $D)

    # ---- 不用重新複製的情況 ----
    if ($sit -eq 'close-record') { Save-PccRelocateRecord $rec 'undone'; Remove-PccRelocateSideRecord $rec; Msg '紀錄已標成處理完畢。' 'The record is marked as handled.'; return }
    if ($sit -in 'drop-copy', 'swap-back') {
        $gone = if ($sit -eq 'swap-back' -and $rec.state -eq 'removing') { Get-PccRelocateGoneText $rec @($D, $n.Old) }
        $stuck = Restore-PccRelocateOriginal $rec
        if ($stuck) { Write-UndoAction 'partial' 0 $stuck; throw (Msg "沒有完全復原：$stuck。" "Not fully put back: $stuck.") }
        Save-PccRelocateRecord $rec 'undone'; Remove-PccRelocateSideRecord $rec
        Write-UndoAction $(if ($gone) { 'partial' } else { 'done' }) 0 (Msg "搬移沒有完成，已復原成原本的樣子。$gone" "The move had not finished; everything was put back. $gone")
        Msg "已復原，資料在原位置 $S。" "Put back; the data is at its original location $S."
        if ($gone) { $gone }
        return
    }

    # ---- 完整搬回 ----
    $sfree = Get-PccFreeBytes $S
    if ($sit -eq 'copy-back') {
        $stage = Msg '複製與核對' 'copying and verifying'
        try {
            # 上一次還原在換位置時中斷：先把新位置改回原名，連結恢復可用，再重新開始
            if ($from -ne $D) { $e = [PccRelocate]::Rename($n.DestOld, $D); if ($e) { throw (Msg "無法把 $($n.DestOld) 改回 $D（Windows $e）" "could not rename $($n.DestOld) back to $D (Windows $e)") } }
            if ([PccRelocate]::Kind($S) -eq 'none') { [PccRelocate]::CreateJunction($S, $D, $rec.attributes) }
            # 上一次留下的複本：只刪新位置現在有相同內容，或只是沒寫完的檔案
            if ([PccRelocate]::Kind($n.Restoring) -ne 'none') {
                $left = @(Remove-PccRelocateCopy $n.Restoring $D -Partial)
                if ($left.Count) { throw (Msg "上一次還原留下的 $($n.Restoring) 有 $($left.Count) 個項目和新位置現在的內容不同（$(@($left | Select-Object -First 3 | ForEach-Object { $_.Rel }) -join '、')），請先比對，不需要的話刪掉它們再執行一次" "$($left.Count) item(s) left by the previous undo in $($n.Restoring) differ from what is at the new location now ($(@($left | Select-Object -First 3 | ForEach-Object { $_.Rel }) -join ', ')); compare them, delete them if they are not needed, and run again") }
            }
            [PccRelocate]::SaveList($list, $undoManifest)
            Save-PccRelocateRecord $rec 'undo-copying'
            Msg '複製並核對中…' 'Copying and verifying...'
            Copy-PccRelocateTree $list $D $n.Restoring $undoManifest

            $stage = Msg '換回原位置' 'putting it back'
            Save-PccRelocateRecord $rec 'undo-swapping'
            $e = [PccRelocate]::Rename($D, $n.DestOld)
            if ($e) { throw (Msg "資料夾正在使用中，或沒有權限改名（Windows $e）。請關閉使用它的程式後再試" "the folder is in use or may not be renamed (Windows $e). Close the programs using it and try again") }
            Invoke-PccRelocateTestStop $rec 'undo-renamed'
            $diff = [PccRelocate]::Compare($list, [PccRelocate]::List($n.DestOld, $false), $n.DestOld, 'same')
            if ($diff.Count) { throw (Msg "複製期間內容有變動（$(@($diff | Select-Object -First 3) -join '; ')）" "the content changed while it was being copied ($(@($diff | Select-Object -First 3) -join '; '))") }
            [PccRelocate]::RemoveJunction($S, $D)
            Invoke-PccRelocateTestStop $rec 'undo-unlinked'
            $e = [PccRelocate]::Rename($n.Restoring, $S)
            if ($e) { throw (Msg "無法換上搬回的那份（Windows $e）" "the restored copy could not be put in place (Windows $e)") }
            Invoke-PccRelocateTestStop $rec 'undo-swapped'
        } catch {
            # 復原成搬移後的樣子：新位置改回原名、連結放回去、清掉搬回到一半的複本
            $why = Get-PccRelError $_; $stuck = ''; $left = @()
            try {
                if ([PccRelocate]::Kind($D) -eq 'none' -and [PccRelocate]::Kind($n.DestOld) -eq 'dir') { $e = [PccRelocate]::Rename($n.DestOld, $D); if ($e) { throw "Windows $e" } }
                if ([PccRelocate]::Kind($S) -eq 'none') { [PccRelocate]::CreateJunction($S, $D, $rec.attributes) }
                if ([PccRelocate]::Kind($n.Restoring) -eq 'dir') { $left = @(Remove-PccRelocateCopy $n.Restoring $D -Partial) }
            } catch { $stuck = Get-PccRelError $_ }
            $where = if ($stuck) { Msg "沒有完全復原（$stuck）。目前有資料的位置：$(Get-Places)" "Not fully put back ($stuck). Locations that have data now: $(Get-Places)" } else { Msg "資料仍在 $D，連結照常可用" "The data is still in $D and the link works as before" }
            if ($left.Count) { $where += Msg "；複製到一半的 $($n.Restoring) 有 $($left.Count) 個項目和新位置現在的內容不同，沒有刪除，下次還原前請先比對" "; $($left.Count) item(s) of the unfinished copy $($n.Restoring) differ from what is at the new location now and were not deleted; compare them before the next undo" }
            $rec.error = $why
            if (-not $stuck -and $rec.state -like 'undo-*') { try { Save-PccRelocateRecord $rec $(if ([PccRelocate]::Kind($n.Old) -eq 'none') { 'done' } else { 'removing' }) } catch { } }
            Write-UndoAction 'failed' 0 "$stage：$why。$where"
            throw (Msg "還原失敗（$stage）：$why。$where。" "The undo failed ($stage): $why. $where.")
        }
    }
    # 到這裡，搬回的那份在原位置。移除另外兩份之前再確認一次，不只相信 state
    Save-PccRelocateRecord $rec 'undo-removing'
    $kept = New-Object System.Collections.Generic.List[string]; $count = 0
    foreach ($p in $n.DestOld, $n.Old) {
        $left = @(Remove-PccRelocateCopy $p $S -Whole)
        if ($left.Count) { $kept.Add($p); $count += $left.Count; Get-PccRelocateLeftText $p $left }
    }
    $used = $sfree - (Get-PccFreeBytes $S)
    if ($used -lt 0) { $used = [int64]0 }
    if (-not $kept.Count) { Save-PccRelocateRecord $rec 'undone'; Remove-PccRelocateSideRecord $rec }
    $note = Msg "$sd 實測多佔用 $(Format-PccSize $used)。" "$(Format-PccSize $used) measured as used again on $sd."
    if ($sit -eq 'copy-back' -and [PccRelocate]::Kind($n.Old) -eq 'none' -and $rec.state -eq 'undone') { $note += Get-PccRelocateMeasureNote $used $list.Bytes }
    if ($kept.Count) { $note = Msg "資料已在原位置；另外 $count 個項目無法確認，所以保留了整個資料夾：$($kept -join '、')" "The data is back at its original location; $count other item(s) could not be confirmed, so these folders were kept: $($kept -join ', ')" }
    # 釋放量記成負值，報告的合計才不會把搬走又搬回來的算成釋放
    Write-UndoAction $(if ($kept.Count) { 'partial' } else { 'done' }) (-$used) $note
    if ($kept.Count) {
        Msg "沒有完成：資料已在原位置 $S，但還保留了 $($kept -join '、')。" "Not finished: the data is at its original location $S, but these were kept: $($kept -join ', ')."
        Show-KeepHelp
        exit 1
    }
    Msg "已搬回原位置 $S。$note" "Moved back to $S. $note"
}

Enter-PccRelocateLock
try { Undo-Relocation } finally { Exit-PccRelocateLock }
