# 依搬移紀錄（relocate-*.json）把資料夾搬回原位置並移除連結，也用來處理中途中斷的搬移。
# 預設只試跑；加上 -Apply 才執行。
# 完整搬回：檢查 → undo-copying：從新位置複製回原位置旁邊並逐檔核對 → undo-swapping：新位置改名（失敗代表使用中，停下）、確認沒有變動、
#   移除連結、換上搬回的那份 → undo-removing：移除新位置那份 → undone。undo-removing 之前失敗會復原成搬移後的樣子（連結照常可用）。
# 中斷的搬移：依磁碟上實際的狀況判斷，還沒移除原本那份時直接換回來，不用再複製一次。
param(
    [Parameter(Mandatory)][string]$SessionDir,
    [Parameter(Mandatory)][string]$Record,
    [switch]$Apply,
    [ValidateSet('zh-TW', 'en')][string]$Lang
)
. "$PSScriptRoot\common.ps1"
$SessionDir = Get-PccSessionDir $SessionDir
$rec = Read-PccRelocateRecord (Resolve-Path -LiteralPath $Record -ErrorAction Stop).ProviderPath
if ($rec.testMode -and -not (Get-PccRelocateTestRoot)) { throw (Msg '這是測試產生的紀錄。' 'This record was made by a test.') }
$n = Get-PccRelocateNames $rec
$S = $rec.source; $D = $rec.dest
$category = Msg '從其他磁碟搬回' 'Move back from another drive'
$undoManifest = Join-Path (Split-Path $rec.file -Parent) $rec.undoManifest

function Get-Situation {
    # 只看磁碟上實際的狀況，不只相信紀錄寫的 state：寫完紀錄、做完動作之前都可能中斷
    $s0 = [PccRelocate]::Kind($S); $d0 = [PccRelocate]::Kind($D)
    if ($s0 -eq 'link' -and [PccRelocate]::JunctionTarget($S) -ne $D) { return 'other-link' }
    if ($s0 -eq 'other') { return 'occupied' }
    if ($s0 -eq 'dir') {
        # 原位置是真正的資料夾
        if ([PccRelocate]::Kind($n.Old) -ne 'none') { return 'occupied' }
        if ($rec.state -in 'undo-swapping', 'undo-removing') { if ([PccRelocate]::Kind($n.Restoring) -eq 'none') { return 'finish-undo' } else { return 'occupied' } }
        if ($rec.state -in 'copying', 'renaming', 'linking', 'failed') { if ($d0 -eq 'none') { return 'nothing' } else { return 'drop-copy' } }
        if ($rec.state -eq 'undone') { return 'nothing' }
        return 'occupied'
    }
    # 原位置是連結，或什麼都沒有
    if ([PccRelocate]::Kind($n.Old) -eq 'dir' -and $rec.state -in 'renaming', 'linking', 'removing') {
        $list = Get-PccRelocateManifest $rec
        if (-not [PccRelocate]::Compare($list, [PccRelocate]::List($n.Old, $false), $n.Old, 'light').Count -and
            ($s0 -eq 'none' -or -not [PccRelocate]::Compare($list, [PccRelocate]::List($D, $false), $D, 'light').Count)) { return 'swap-back' }
    }
    if ($d0 -eq 'dir' -or ($d0 -eq 'none' -and [PccRelocate]::Kind($n.DestOld) -eq 'dir')) { return 'copy-back' }
    return 'lost'
}
function Stop-Undo([string]$Why) { throw (Msg "無法還原，什麼都沒有改動：$Why。" "Cannot undo, nothing was changed: $Why.") }
function Write-UndoAction([string]$Result, [int64]$Freed, [string]$Note) {
    Write-PccAction -SessionDir $SessionDir -Category $category -Action (Msg "把 $D 搬回 $S" "Move $D back to $S") -Target $S -Command "relocate-undo.ps1 -Record `"$($rec.file)`" -Apply" `
        -BytesFreed $Freed -Result $Result -Reversible $(if ($Result -eq 'done') { 'yes' } else { 'undo-script' }) -UndoHint $(if ($Result -eq 'done') { Msg '可以再用 relocate-apply.ps1 搬一次' 'It can be moved again with relocate-apply.ps1' } else { Get-PccRelocateUndoHint $rec }) -Evidence (Split-Path $rec.file -Leaf) -Note $Note
}

Msg "搬移紀錄：$S → $D（狀態 $($rec.state)，更新於 $($rec.updatedAt)）" "Move record: $S -> $D (state $($rec.state), updated $($rec.updatedAt))"
$sit = Get-Situation
switch ($sit) {
    'nothing' { Msg '資料已經在原位置，沒有需要還原的。' 'The data is already at its original location; there is nothing to undo.'; return }
    'other-link' { Stop-Undo (Msg "原位置的連結指向別的地方：$([PccRelocate]::JunctionTarget($S))" "the link at the original location points somewhere else: $([PccRelocate]::JunctionTarget($S))") }
    'occupied' { Stop-Undo (Msg "原位置 $S 已經有別的資料夾或檔案；請先自行比對並移開。相關位置：$D、$($n.Old)、$($n.Restoring)" "something else is at the original location $S; compare it and move it away first. Related locations: $D, $($n.Old), $($n.Restoring)") }
    'lost' { Stop-Undo (Msg "找不到搬移後的資料（$D）。磁碟可能沒有連接" "the moved data was not found ($D). The drive may not be connected") }
    'drop-copy' { Msg "搬移沒有完成，原位置的資料完整。會移除新位置不完整或多餘的複本：$D（只刪原位置還有相同檔案的項目）" "The move did not finish and the original is intact. The incomplete or extra copy will be removed: $D (only items that still exist unchanged at the original location)" }
    'swap-back' { Msg "原本那份還完整保留在 $($n.Old)：會移除連結、改回原名，再移除新位置的複本。" "The original is still intact in $($n.Old): the link will be removed, the folder renamed back, and the copy at the new location removed." }
    'finish-undo' { Msg "資料已經搬回原位置，會移除新位置剩下的那份：$($n.DestOld)" "The data is already back at its original location; the rest of the copy at the new location will be removed: $($n.DestOld)" }
    'copy-back' { Msg "會把資料從 $D 複製回 $S，逐檔核對內容相同後，才移除連結與 $($D.Substring(0, 2)) 那份（不進資源回收筒）。" "The data will be copied from $D back to $S; the link and the copy on $($D.Substring(0, 2)) are removed only after every file matches (not to the Recycle Bin)." }
}

$from = if ([PccRelocate]::Kind($D) -eq 'dir') { $D } else { $n.DestOld }
if ($sit -eq 'copy-back') {
    $known = Get-PccRelocateKnown $S
    $users = @(Get-PccRelocateUsers -Paths @($S, $D) -Names $(if ($known) { $known.Procs } else { @() }))
    if ($users.Count) { Stop-Undo (Msg "這些程式看起來正在使用，請先關閉：$($users -join ', ')" "these programs seem to be using it; close them first: $($users -join ', ')") }
    $list = [PccRelocate]::List($from, $false)
    if ($list.Problems.Count) { Get-PccRelProblemText $list; Stop-Undo (Msg "裡面有 $($list.Problems.Count) 個不能搬的項目，見上面。資料仍在 $from，可以照常使用" "it contains $($list.Problems.Count) item(s) that cannot be moved, listed above. The data is still in $from and usable") }
    Msg "大小：$(Format-PccSize $list.Bytes)，$($list.Files) 個檔案" "Size: $(Format-PccSize $list.Bytes), $($list.Files) files"
    $di = New-Object System.IO.DriveInfo $S.Substring(0, 1)
    $why = Get-PccRelocateSpaceReason (Get-PccRelocateNeed $list) $di.AvailableFreeSpace $di.TotalSize
    if ($why) { Stop-Undo (Msg "原磁碟$why" "original drive: $why") }
}
if (-not $Apply) { Show-PccSessionConflict $SessionDir @($S, $D); Msg '試跑模式：沒有搬動任何檔案。確認後加上 -Apply 執行。' 'Dry run: nothing was moved. Add -Apply after confirming.'; return }
Assert-PccLogWritable $SessionDir @($S, $D)

# ---- 不用重新複製的情況 ----
if ($sit -in 'drop-copy', 'swap-back') {
    $stuck = Restore-PccRelocateOriginal $rec (Get-PccRelocateManifest $rec)
    if ($stuck) { Write-UndoAction 'partial' 0 $stuck; throw (Msg "沒有完全復原：$stuck。" "Not fully put back: $stuck.") }
    Save-PccRelocateRecord $rec 'undone'; Remove-PccRelocateSideRecord $rec
    Write-UndoAction 'done' 0 (Msg '搬移沒有完成，已復原成原本的樣子。' 'The move had not finished; everything was put back.')
    Msg "已復原，資料在原位置 $S。" "Put back; the data is at its original location $S."
    return
}

# ---- 完整搬回 ----
$sfree = Get-PccFreeBytes $S
if ($sit -eq 'copy-back') {
    $stage = Msg '複製與核對' 'copying and verifying'
    $hadLink = [PccRelocate]::Kind($S) -eq 'link'
    try {
        # 上一次還原在換位置時中斷：先把新位置改回原名，連結恢復可用，再重新開始
        if ($from -ne $D) { $e = [PccRelocate]::Rename($n.DestOld, $D); if ($e) { throw (Msg "無法把 $($n.DestOld) 改回 $D（Windows $e）" "could not rename $($n.DestOld) back to $D (Windows $e)") } }
        if (-not $hadLink) { [PccRelocate]::CreateJunction($S, $D, $rec.attributes); $hadLink = $true }
        # 上一次留下的不完整複本：只刪新位置還有相同檔案的項目
        if ([PccRelocate]::Kind($n.Restoring) -ne 'none') {
            $left = [PccRelocate]::Remove($n.Restoring, (Get-PccRelocateManifest $rec -Undo), $D)
            if ($left.Count) { throw (Msg "上一次還原留下的 $($n.Restoring) 還有 $($left.Count) 個項目清不掉，請先自行確認" "$($left.Count) item(s) left by the previous undo could not be removed from $($n.Restoring); check them first") }
        }
        [PccRelocate]::SaveList($list, $undoManifest)
        Save-PccRelocateRecord $rec 'undo-copying'
        Msg '複製並核對中…' 'Copying and verifying...'
        Copy-PccRelocateTree $list $D $n.Restoring $undoManifest

        $stage = Msg '換回原位置' 'putting it back'
        Save-PccRelocateRecord $rec 'undo-swapping'
        $e = [PccRelocate]::Rename($D, $n.DestOld)
        if ($e) { throw (Msg "資料夾正在使用中，或沒有權限改名（Windows $e）。請關閉使用它的程式後再試" "the folder is in use or may not be renamed (Windows $e). Close the programs using it and try again") }
        Invoke-PccRelocateTestStop 'undo-renamed'
        $diff = [PccRelocate]::Compare($list, [PccRelocate]::List($n.DestOld, $false), $n.DestOld, 'same')
        if ($diff.Count) { throw (Msg "複製期間內容有變動（$(@($diff | Select-Object -First 3) -join '; ')）" "the content changed while it was being copied ($(@($diff | Select-Object -First 3) -join '; '))") }
        [PccRelocate]::RemoveJunction($S, $D)
        Invoke-PccRelocateTestStop 'undo-unlinked'
        $e = [PccRelocate]::Rename($n.Restoring, $S)
        if ($e) { throw (Msg "無法換上搬回的那份（Windows $e）" "the restored copy could not be put in place (Windows $e)") }
        Invoke-PccRelocateTestStop 'undo-swapped'
    } catch {
        # 復原成搬移後的樣子：新位置改回原名、連結放回去、清掉搬回到一半的複本
        $why = Get-PccRelError $_; $stuck = ''
        try {
            if ([PccRelocate]::Kind($D) -eq 'none' -and [PccRelocate]::Kind($n.DestOld) -eq 'dir') { $e = [PccRelocate]::Rename($n.DestOld, $D); if ($e) { throw "Windows $e" } }
            if ([PccRelocate]::Kind($S) -eq 'none') { [PccRelocate]::CreateJunction($S, $D, $rec.attributes) }
            if ([PccRelocate]::Kind($n.Restoring) -eq 'dir') { [void][PccRelocate]::Remove($n.Restoring, $list, $D) }
        } catch { $stuck = Get-PccRelError $_ }
        $where = if ($stuck) { Msg "沒有完全復原（$stuck）；資料在 $D 或 $($n.DestOld)" "Not fully put back ($stuck); the data is in $D or $($n.DestOld)" } else { Msg "資料仍在 $D，連結照常可用" "The data is still in $D and the link works as before" }
        $rec.error = $why
        if (-not $stuck -and $rec.state -like 'undo-*') { try { Save-PccRelocateRecord $rec $(if ([PccRelocate]::Kind($n.Old) -eq 'none') { 'done' } else { 'removing' }) } catch { } }
        Write-UndoAction 'failed' 0 "$stage：$why。$where"
        throw (Msg "還原失敗（$stage）：$why。$where。" "The undo failed ($stage): $why. $where.")
    }
}
# 到這裡，搬回的那份已核對過、放在原位置
Save-PccRelocateRecord $rec 'undo-removing'
$left = @([PccRelocate]::Remove($n.DestOld, (Get-PccRelocateManifest $rec -Undo), ''))
if ([PccRelocate]::Kind($n.Old) -eq 'dir') { $left += @([PccRelocate]::Remove($n.Old, (Get-PccRelocateManifest $rec), '')) }
$used = [int64][math]::Max([int64]0, $sfree - (Get-PccFreeBytes $S))
$sd = $S.Substring(0, 2)
if (-not $left.Count) { Save-PccRelocateRecord $rec 'undone'; Remove-PccRelocateSideRecord $rec }
$note = Msg "$sd 實測多佔用 $(Format-PccSize $used)。" "$(Format-PccSize $used) measured as used again on $sd."
if ($left.Count) { $note += Msg "還有 $($left.Count) 個項目沒有清掉：$($n.DestOld)" " $($left.Count) item(s) could not be removed: $($n.DestOld)" }
# 釋放量記成負值，報告的合計才不會把搬走又搬回來的算成釋放
Write-UndoAction $(if ($left.Count) { 'partial' } else { 'done' }) (-$used) $note
Msg "已搬回原位置 $S。$note" "Moved back to $S. $note"
if ($left.Count) { exit 1 }
