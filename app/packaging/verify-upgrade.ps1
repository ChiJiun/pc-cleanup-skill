# 檢查從 0.2.0（產品名稱 Windows PC Cleanup）升級的實際行為。會真的安裝與移除程式，只在 CI 的拋棄式機器執行。
param([Parameter(Mandatory)][string]$Setup)
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { throw '這個腳本會安裝與移除程式，只在 CI 執行' }

$old = Join-Path $env:LOCALAPPDATA 'Windows PC Cleanup'
$new = Join-Path $env:LOCALAPPDATA 'PC Cleanup'
$data = Join-Path $env:LOCALAPPDATA 'WindowsPcCleanup'
$webview = Join-Path $env:LOCALAPPDATA 'io.github.chijiun.pccleanup'
$uninstall = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'

function Assert([bool]$Ok, [string]$What) {
    if (-not $Ok) { throw "失敗：$What" }
    "通過：$What"
}
function Get-Names { @(Get-ChildItem $uninstall | ForEach-Object { $_.GetValue('DisplayName') } | Where-Object { $_ -like '*PC Cleanup' } | Sort-Object) -join '、' }
function Install([string]$File) {
    $p = Start-Process $File '/S' -Wait -PassThru
    Assert ($p.ExitCode -eq 0) "安裝 $(Split-Path $File -Leaf)"
}

# 已發佈的 0.2.0；雜湊值取自該版本 Release 的 SHA256SUMS.txt
$file = Join-Path $env:RUNNER_TEMP 'old-setup.exe'
Invoke-WebRequest 'https://github.com/ChiJiun/pc-cleanup-skill/releases/download/app-v0.2.0/windows-pc-cleanup-0.2.0-setup-x64.exe' -OutFile $file
Assert ((Get-FileHash $file).Hash -eq '5AED8F04CC9C7D0BA15F316655FF3F659F4841162A4FB09CEDA62381656AF8E3') '0.2.0 安裝檔的雜湊值'
Install $file
Assert ((Get-Names) -eq 'Windows PC Cleanup') '裝了 0.2.0'

# 使用者的設定與 WebView 資料
foreach ($d in $data, $webview) {
    New-Item -ItemType Directory -Force $d | Out-Null
    Set-Content (Join-Path $d 'marker.txt') 'keep'
}

Install (Resolve-Path $Setup).Path
Assert ((Get-Names) -eq 'PC Cleanup、Windows PC Cleanup') '新舊版並存，清單裡有兩個'
Assert ((Test-Path "$old\pc-cleanup.exe") -and (Test-Path "$new\pc-cleanup.exe") -and (Test-Path "$new\pc-cleanup-cli.exe")) '裝在不同的資料夾'

Start-Process "$old\uninstall.exe" '/S' -Wait
# 解除安裝程式會把自己複製到暫存資料夾再執行，要等它做完
foreach ($i in 1..60) { if (-not (Test-Path $old)) { break }; Start-Sleep 1 }
Assert ((Get-Names) -eq 'PC Cleanup') '移除舊版後只剩新版'
Assert (-not (Test-Path "$old\pc-cleanup.exe")) '舊版的檔案已移除'
Assert ((Test-Path "$new\pc-cleanup.exe") -and (Test-Path "$new\pc-cleanup-cli.exe") -and (Test-Path "$new\uninstall.exe")) '新版的檔案都還在'
Assert ((Test-Path "$data\marker.txt") -and (Test-Path "$webview\marker.txt")) '設定與 WebView 資料都還在'
$links = @(Get-ChildItem ([Environment]::GetFolderPath('Programs')), ([Environment]::GetFolderPath('Desktop')) -Recurse -Filter '*PC Cleanup.lnk' | ForEach-Object Name | Sort-Object -Unique)
Assert (($links -join '、') -eq 'PC Cleanup.lnk') "捷徑只剩新版（$($links -join '、')）"
