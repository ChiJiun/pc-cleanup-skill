# 列出使用者資料夾底下可以搬到其他磁碟的大資料夾、已經搬走的（連結）、可用的目的磁碟，以及沒有完成的搬移。唯讀，不讀檔案內容。
# 只看使用者資料夾：常見工具的資料夾（見 common.ps1 的 Get-PccRelocateCatalog）、最上層的資料夾，以及「文件」「下載」等個人資料夾的下一層。
# 不掃 AppData（不搬，原因見 Get-PccRelocateSourceReason）。結果寫進 relocate-scan.json。
# 裡面有沒有連結、使用中的檔案等不能搬的項目，要到 relocate-apply.ps1 試跑時才會逐檔檢查。
param(
    [Parameter(Mandatory)][string]$SessionDir,
    [int]$MinSizeMB = 500,
    [int]$Top = 40,
    [ValidateSet('zh-TW', 'en')][string]$Lang
)
. "$PSScriptRoot\common.ps1"
$SessionDir = Get-PccSessionDir $SessionDir
Initialize-PccRelocate
$profileDir = Get-PccResolved $env:USERPROFILE

# ---- 先前的搬移紀錄（同一個工作階段根目錄底下的所有工作階段） ----
$records = @(foreach ($f in @(Get-ChildItem -Path (Join-Path ([WildcardPattern]::Escape((Split-Path $SessionDir -Parent))) '*\relocate-*.json') -File -ErrorAction SilentlyContinue)) {
    if ($f.Name -notmatch '^relocate-\d{8}-\d{6}-[0-9a-f]{8}\.json$') { continue }
    $r = try { Read-PccJson $f.FullName } catch { $null }
    if ($r -and $r.tool -eq 'pcc-relocate') { [pscustomobject]@{ Record = $f.FullName; State = "$($r.state)"; Source = "$($r.source)"; Dest = "$($r.dest)"; UpdatedAt = "$($r.updatedAt)" } }
})
$unfinished = @($records | Where-Object { $_.State -notin 'done', 'failed', 'undone' })

# ---- 候選資料夾 ----
$paths = New-Object System.Collections.Generic.List[string]
function Add-Candidate([string]$P) { if (-not @($paths | Where-Object { $_ -eq $P }).Count) { $paths.Add($P) } }
$docs = [Environment]::GetFolderPath('MyDocuments')
if ($docs -and -not (Test-PccUnder (Get-PccResolved $docs) $profileDir)) { $docs = '' }   # 已經改到別的位置（例如 D 槽）的不看
foreach ($c in Get-PccRelocateCatalog) {
    Add-Candidate (Join-Path $profileDir $c.Rel)
    if ($c.Rel -like 'Documents\*' -and $docs) { Add-Candidate (Join-Path (Get-PccResolved $docs) $c.Rel.Substring(10)) }
}
$personal = @(@('Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music' | ForEach-Object { Join-Path $profileDir $_ }) + @(Get-PccKnownUserFolders | ForEach-Object { Get-PccResolved $_ }) | Where-Object { Test-PccUnder $_ $profileDir } | Select-Object -Unique)
$expand = @($personal) + @(Join-Path $profileDir '.cache')
function Get-ChildFolders([string]$P) { @(Get-ChildItem -LiteralPath $P -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) }
foreach ($d in Get-ChildFolders $profileDir) { if ($expand -notcontains $d -and $d -ne (Join-Path $profileDir 'AppData')) { Add-Candidate $d } }
foreach ($e in $expand) { if ([PccRelocate]::Kind($e) -eq 'dir') { foreach ($d in Get-ChildFolders $e) { Add-Candidate $d } } }

$min = [int64]$MinSizeMB * 1MB
$sd = $profileDir.Substring(0, 2)
$items = @(foreach ($p in $paths) {
    $kind = [PccRelocate]::Kind($p)
    if ($kind -notin 'dir', 'link') { continue }
    $known = Get-PccRelocateKnown $p
    # .cache 之類的上層資料夾會對到底下的項目，只在相同或位在清單項目裡面時才算
    if ($known -and -not ((Test-PccUnder $p (Join-Path $profileDir $known.Rel)) -or ($known.Rel -like 'Documents\*' -and $p -like "*\$($known.Rel.Substring(10))"))) { $known = $null }
    $item = [ordered]@{ Name = $(if ($known) { $known.Name } else { Split-Path $p -Leaf }); Path = $p; Status = ''; Bytes = [int64]0; Files = [int64]0; Target = ''; TargetExists = $true; Record = ''; Reason = ''; Official = $(if ($known) { $known.Official } else { '' }); Procs = @(if ($known) { $known.Procs }); RunningApps = @() }
    if ($kind -eq 'link') {
        # 只看連結本身記錄的目標；指到同一顆磁碟的（例如 Windows 內建的「Application Data」）不列
        $t = Get-PccLinkTarget $p
        if (-not $t -or $t -notmatch '^[A-Za-z]:\\' -or $t.Substring(0, 2) -eq $sd) { continue }
        $item.Status = 'moved'; $item.Target = $t.TrimEnd('\')
        # 目標先確認在本機固定磁碟上才去看它在不在
        $item.TargetExists = -not (Get-PccUnsafePathReason $t) -and [System.IO.Directory]::Exists($t)
        $mine = @($records | Where-Object { $_.Source -eq $p -and $_.Dest -eq $item.Target -and $_.State -in 'done', 'removing' } | Sort-Object UpdatedAt | Select-Object -Last 1)
        if ($mine.Count) { $item.Record = $mine[0].Record }
        [pscustomobject]$item; continue
    }
    if ($p -match '\.pcc-(old|restoring)-[0-9a-f]{8}$') { continue }   # 沒有完成的搬移另外列在 unfinished
    $w = Invoke-PccWalk -Root $p
    if ($w.Bytes -lt $min) { continue }
    $item.Bytes = $w.Bytes; $item.Files = $w.Files
    $why = Get-PccRelocateSourceReason $p
    if (-not $why -and $w.CloudOnlyFiles) { $why = Msg '有內容只在雲端的檔案' 'it has files whose content is only in the cloud' }
    if (-not $why -and $w.SkippedLinks) { $why = Msg "裡面有 $($w.SkippedLinks) 個資料夾連結（junction／符號連結）" "it contains $($w.SkippedLinks) folder links (junctions or symbolic links)" }
    $item.Status = if ($why) { 'blocked' } else { 'candidate' }; $item.Reason = "$why"
    if ($known) { $item.RunningApps = @(Get-PccRunningProcesses $known.Procs) }
    [pscustomobject]$item
})
$moved = @($items | Where-Object Status -eq 'moved')
$items = @($moved) + @($items | Where-Object Status -ne 'moved' | Sort-Object Bytes -Descending | Select-Object -First $Top)

# ---- 目的磁碟 ----
$destinations = @(foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
    $l = $d.Name.Substring(0, 1)
    if ("${l}:" -eq $sd -or $d.DriveType -in 'Network', 'CDRom', 'NoRootDirectory', 'Ram') { continue }   # 網路磁碟機完全不碰
    $why = Get-PccRelocateDriveReason $l
    $o = [ordered]@{ Drive = "${l}:"; Usable = -not $why; Reason = "$why"; FileSystem = ''; FreeBytes = [int64]0; SizeBytes = [int64]0; ReserveBytes = [int64]0; Removable = $false }
    if ($d.DriveType -eq 'Fixed' -and $d.IsReady) {
        $o.FileSystem = $d.DriveFormat; $o.FreeBytes = $d.AvailableFreeSpace; $o.SizeBytes = $d.TotalSize; $o.ReserveBytes = Get-PccRelocateReserve $d.TotalSize
        $o.Removable = [PccRelocate]::BusType($l) -in -2, 4, 7, 12, 13
    } else { $o.Removable = $true }
    [pscustomobject]$o
})

$official = @(
    [pscustomobject]@{ Tool = 'npm'; How = 'npm config set cache <path>' }
    [pscustomobject]@{ Tool = 'pip'; How = 'PIP_CACHE_DIR' }
    [pscustomobject]@{ Tool = 'uv'; How = 'UV_CACHE_DIR' }
    [pscustomobject]@{ Tool = 'Rust'; How = 'CARGO_HOME, RUSTUP_HOME, CARGO_TARGET_DIR' }
    [pscustomobject]@{ Tool = 'Hugging Face'; How = 'HF_HOME' }
    [pscustomobject]@{ Tool = 'Steam'; How = (Msg 'Steam 的「設定 > 儲存空間」新增磁碟後移動遊戲' 'add the drive in Steam Settings > Storage, then move the games') }
    [pscustomobject]@{ Tool = 'OneDrive'; How = (Msg '取消連結這台電腦，重新設定時選新的位置' 'unlink this PC, then choose a new location when setting it up again') }
    [pscustomobject]@{ Tool = (Msg '文件、下載、圖片等個人資料夾' 'Documents, Downloads, Pictures and other personal folders'); How = (Msg '資料夾的「內容 > 位置」' 'the folder''s Properties > Location') }
)
Save-PccJson ([ordered]@{ collectedAt = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK'); sourceDrive = $sd; minSizeMB = $MinSizeMB; items = @($items); destinations = $destinations; unfinished = $unfinished; officialSettings = $official }) (Join-Path $SessionDir 'relocate-scan.json')

Msg "可以搬到其他磁碟的資料夾（$MinSizeMB MB 以上）：" "Folders that can be moved to another drive ($MinSizeMB MB or more):"
foreach ($i in @($items | Where-Object Status -eq 'candidate')) {
    '  {0,10}  {1}{2}' -f (Format-PccSize $i.Bytes), $i.Path, $(if ($i.RunningApps.Count) { Msg "（使用中：$($i.RunningApps -join ', ')）" " (in use: $($i.RunningApps -join ', '))" })
    if ($i.Official) { Msg "              優先用官方方式：$($i.Official)" "              Preferred official way: $($i.Official)" }
}
if ($moved.Count) {
    Msg '已經搬走（原位置是連結）：' 'Already moved (the original location is a link):'
    foreach ($i in $moved) { "  $($i.Path) -> $($i.Target)$(if (-not $i.TargetExists) { Msg '（找不到目標，磁碟可能沒有連接）' ' (target not found; the drive may be disconnected)' })$(if ($i.Record) { Msg '（可用 relocate-undo.ps1 搬回）' ' (can be moved back with relocate-undo.ps1)' })" }
}
$blocked = @($items | Where-Object Status -eq 'blocked')
if ($blocked.Count) {
    Msg '不能搬：' 'Cannot be moved:'
    foreach ($i in $blocked) { '  {0,10}  {1}  {2}' -f (Format-PccSize $i.Bytes), $i.Path, $i.Reason }
}
Msg '目的磁碟：' 'Destination drives:'
if (-not $destinations.Count) { Msg '  沒有其他磁碟' '  no other drive' }
foreach ($d in $destinations) {
    if ($d.Usable) { Msg "  $($d.Drive) $($d.FileSystem)，可用 $(Format-PccSize $d.FreeBytes)（搬完至少要留 $(Format-PccSize $d.ReserveBytes)）" "  $($d.Drive) $($d.FileSystem), $(Format-PccSize $d.FreeBytes) free (at least $(Format-PccSize $d.ReserveBytes) must remain)" }
    else { Msg "  $($d.Drive) 不能用：$($d.Reason)" "  $($d.Drive) not usable: $($d.Reason)" }
}
if ($unfinished.Count) {
    Msg '注意：有沒有完成的搬移。先處理它們：relocate-undo.ps1 可以復原；狀態是 removing 的也可以用 relocate-apply.ps1 -Record 接續：' 'Note: some moves did not finish. Handle them first: relocate-undo.ps1 puts things back; ones in state removing can also be finished with relocate-apply.ps1 -Record:'
    foreach ($u in $unfinished) { "  [$($u.State)] $($u.Source) -> $($u.Dest)`n      $($u.Record)" }
}
