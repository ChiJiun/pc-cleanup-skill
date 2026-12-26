# 共用函式。其他腳本以 . "$PSScriptRoot\common.ps1" 載入。
# 相容 Windows PowerShell 5.1 與 PowerShell 7。

$script:PccVersion = '0.3.0'

# ---- 語言 ----
# 所有腳本都可以加 -Lang zh-TW / en。沒指定時依序看：環境變數 PCC_LANG → 工作階段 baseline.json 的 lang → 系統介面語言。
# 送資源回收筒的項目在整理紀錄中用語言無關的標記，舊版的中文標記也要能讀。
$script:PccRecycleMarker = '(RecycleBin)'
$script:PccRecycleMarkers = @('(RecycleBin)', '(資源回收筒)')
function Get-PccLang {
    param([string]$Lang, [string]$SessionDir)
    if ($Lang -in 'zh-TW', 'en') { return $Lang }
    if ($env:PCC_LANG -in 'zh-TW', 'en') { return $env:PCC_LANG }
    if ($SessionDir) {
        $bl = Join-Path $SessionDir 'baseline.json'
        if (Test-Path -LiteralPath $bl) {
            try { $l = ([System.IO.File]::ReadAllText($bl, [System.Text.Encoding]::UTF8) | ConvertFrom-Json).lang } catch { $l = $null }
            if ($l -in 'zh-TW', 'en') { return $l }
        }
    }
    if ((Get-UICulture).Name -like 'zh*') { 'zh-TW' } else { 'en' }
}
function Msg {
    # 依目前語言回傳中文或英文訊息：Msg '中文' 'English'
    param([string]$Zh, [string]$En)
    if ($script:PccLang -eq 'en') { $En } else { $Zh }
}
function Get-PccDefaultRulesFile {
    # 沒有指定 -RulesFile 時，依語言選擇預設的整理規則（資料夾名稱不同）
    $name = if ($script:PccLang -eq 'en') { 'organize-rules.en.json' } else { 'organize-rules.default.json' }
    Join-Path $PSScriptRoot "..\..\assets\$name"
}
# 載入時決定語言（呼叫端腳本的 -Lang 與 -SessionDir 參數此時已存在）
$script:PccLang = Get-PccLang -Lang $(if (Test-Path variable:Lang) { $Lang }) -SessionDir $(if (Test-Path variable:SessionDir) { $SessionDir })

function Get-PccSessionDir {
    param([string]$SessionDir)
    if ([string]::IsNullOrWhiteSpace($SessionDir)) { throw (Msg '需要 -SessionDir。請先執行 new-session.ps1 取得工作階段資料夾。' '-SessionDir is required. Run new-session.ps1 first to create a session folder.') }
    if (-not (Test-Path -LiteralPath $SessionDir)) { New-Item -ItemType Directory -Path $SessionDir -Force | Out-Null }
    (Resolve-Path -LiteralPath $SessionDir).ProviderPath
}

function Format-PccSize {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Test-PccReparsePoint {
    param([System.IO.FileSystemInfo]$Item)
    return [bool]($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
}

function Resolve-PccRealPath {
    # 若路徑本身是 junction / symlink，回傳實際指向的位置；否則回傳原路徑。
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $item = Get-Item -LiteralPath $Path -Force
    if ((Test-PccReparsePoint $item) -and $item.PSObject.Properties['Target'] -and $item.Target) {
        $t = @($item.Target)[0]
        if ($t -and -not [System.IO.Path]::IsPathRooted($t)) { $t = Join-Path (Split-Path $Path -Parent) $t }
        return $t
    }
    return $item.FullName
}

# ---- 不進入 Windows 容器的資料（...\Microsoft\Windows\Containers） ----
# 啟用 Windows 沙箱或容器功能後，%ProgramData%\Microsoft\Windows\Containers\Layers 底下會有很多 layer。列舉或開啟 layer 裡的資料夾時，
# wcifs.sys 每次都洩漏一份核心記憶體，只有重新啟動才會釋放（https://github.com/microsoft/Windows-Containers/issues/646）；掃整顆系統磁碟一次約 0.6～1 GB。
# 所以所有會往下走訪的程式都不進入這個資料夾（整個 Containers，不只 Layers），並記下來讓使用者知道這裡沒有掃、大小沒有計入。
# 只比對路徑裡完整的 \Microsoft\Windows\Containers 三段，不要求前面是 ProgramData：
# 使用者資料夾旁的 All Users、搬到別處的 ProgramData、Windows.old 與另一套 Windows 裡的同一個位置都算。
$script:PccNoWalkReason = Msg '刻意不掃：這裡是 Windows 沙箱／容器的資料，列舉它會讓 Windows 的 wcifs.sys 洩漏核心記憶體，重新啟動才會釋放；大小沒有計入' 'not scanned on purpose: this is Windows Sandbox / container data, and listing it makes the Windows driver wcifs.sys leak kernel memory until the next restart; its size is not counted'
function Test-PccNoWalkPath([string]$Path) {
    # 只比對字串，不碰檔案系統
    if (-not $Path) { return $false }
    ($Path.Replace('/', '\').TrimEnd('\') + '\').IndexOf('\Microsoft\Windows\Containers\', [StringComparison]::OrdinalIgnoreCase) -ge 0
}
function Test-PccNoWalkDir([string]$Path) {
    # 走訪時用：字面不符合時再看實際位置（起點可能經由 junction 或短檔名落在裡面）。只開啟這個資料夾本身取得路徑，不列舉
    if (Test-PccNoWalkPath $Path) { return $true }
    $final = Get-PccFinalPath $Path
    if (-not $final) {
        # 超過 260 字的路徑要加 \\?\ 才打得開。只在這裡重試，不改 Get-PccFinalPath：其他呼叫者把 $null 當成「無法確認」而拒絕，不能因此放寬
        $p = $Path.Replace('/', '\')
        $lit = if ($p -match '^\\\\[?.]\\') { '\\?\' + $p.Substring(4) } elseif ($p.StartsWith('\\')) { '\\?\UNC\' + $p.Substring(2) } else { '\\?\' + $p }
        $final = Get-PccFinalPath $lit
        # 還是確認不了時，名稱是 Containers 就當成容器資料，不進入
        if (-not $final) { return ($p.TrimEnd('\') -match '\\Containers$') }
    }
    Test-PccNoWalkPath $final
}
function Test-PccNoWalkArg([string]$Path) {
    # 使用者或呼叫端指定的路徑：逐段檢查（見 Get-PccUnsafePathReason），不會開啟 Containers 裡面的任何項目
    # 先比對字串：UNC（例如本機系統管理共用）在 Get-PccUnsafePathReason 只會得到「不在本機」，這裡也要擋
    (Test-PccNoWalkPath $Path) -or (Get-PccUnsafePathReason (ConvertTo-PccArgPath $Path)) -eq $script:PccNoWalkReason
}
# Invoke-PccWalk、Find-PccNamedItems 這次執行中沒有進入的位置（依路徑去重）。掃描腳本把它寫進 JSON 的 skippedRoots、印出文字，
# 否則包含這些位置的大小會默默少算。沒有遇到時是空的，不會多出訊息
$script:PccNotEntered = [ordered]@{}
function Add-PccNotEntered([string[]]$Paths) { foreach ($p in $Paths) { $script:PccNotEntered[$p.ToLowerInvariant()] = $p } }
function Get-PccNotEntered { foreach ($p in $script:PccNotEntered.Values) { [pscustomobject]@{ Path = $p; Reason = $script:PccNoWalkReason; Code = 'container-layers' } } }
function Show-PccNotEntered { foreach ($p in $script:PccNotEntered.Values) { Msg "略過：$p（$script:PccNoWalkReason）" "Skipped: $p ($script:PccNoWalkReason)" } }
# C# 走訪器共用的同一個判斷：插入各走訪器的類別裡（各自編譯成獨立的組件，不能互相參照），新的走訪器也要用它。
# Hit：起點與每個名稱是 Containers 的子資料夾都要檢查，符合就不進入、記進結果的 NotEntered。字面不符合時才開啟資料夾本身取得實際位置，不列舉。
$script:PccNoWalkCs = @'
    static class NoWalk {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern uint GetFinalPathNameByHandleW(IntPtr handle, System.Text.StringBuilder buffer, uint length, uint flags);
        [DllImport("kernel32.dll")]
        static extern bool CloseHandle(IntPtr handle);
        static bool Match(string p) { return (p.Replace('/', '\\').TrimEnd('\\') + @"\").IndexOf(@"\Microsoft\Windows\Containers\", StringComparison.OrdinalIgnoreCase) >= 0; }
        static string Final(string p) {
            IntPtr h = CreateFileW(Long(p.TrimEnd('\\') + @"\"), 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero);
            if (h == new IntPtr(-1)) return "";
            try {
                System.Text.StringBuilder sb = new System.Text.StringBuilder(32768);
                uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
                return n == 0 || n >= sb.Capacity ? "" : sb.ToString();
            } finally { CloseHandle(h); }
        }
        // 解析不出實際位置時，名稱是 Containers 就當成容器資料，不進入（和 Test-PccNoWalkDir 相同）
        public static bool Hit(string p) {
            if (Match(p)) return true;
            string f = Final(p);
            return f.Length > 0 ? Match(f) : p.Replace('/', '\\').TrimEnd('\\').EndsWith(@"\Containers", StringComparison.OrdinalIgnoreCase);
        }
        public static bool HitChild(string name, string full) { return name.Equals("Containers", StringComparison.OrdinalIgnoreCase) && Hit(full); }
    }
'@

function Get-PccDirStats {
    # 計算資料夾大小。不跟隨子層的 junction / symlink，避免重複計算或計到別的磁碟。
    # 根目錄本身若是 junction，會改掃描實際位置（呼叫端可用 Resolve-PccRealPath 得知真實位置）。
    # NotEntered：刻意不進入的 Windows 容器資料（見 PccNoWalkReason），大小沒有計入。
    param(
        [string]$Path,
        [datetime]$OlderThan = [datetime]::MaxValue
    )
    $result = [pscustomobject]@{ Bytes = [int64]0; Files = 0; OldBytes = [int64]0; OldFiles = 0; SkippedLinks = 0; Errors = 0; NotEntered = @() }
    if (Test-PccNoWalkPath $Path) { $result.NotEntered = @($Path); return $result }
    $real = Resolve-PccRealPath $Path
    if ($real -and (Test-PccNoWalkDir $real)) { $result.NotEntered = @($real); return $result }
    if (-not $real -or -not (Test-Path -LiteralPath $real -PathType Container)) { return $result }
    $stack = New-Object System.Collections.Generic.Stack[System.IO.DirectoryInfo]
    $stack.Push((New-Object System.IO.DirectoryInfo $real))
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        try { $entries = $dir.GetFileSystemInfos() } catch { $result.Errors++; continue }
        foreach ($e in $entries) {
            if (Test-PccReparsePoint $e) {
                if ($e -is [System.IO.DirectoryInfo]) { $result.SkippedLinks++; continue }
            }
            if ($e -is [System.IO.DirectoryInfo]) {
                if ($e.Name -eq 'Containers' -and (Test-PccNoWalkDir $e.FullName)) { $result.NotEntered += $e.FullName; continue }
                $stack.Push($e); continue
            }
            $len = ([System.IO.FileInfo]$e).Length
            $result.Bytes += $len; $result.Files++
            if ($e.LastWriteTime -lt $OlderThan) { $result.OldBytes += $len; $result.OldFiles++ }
        }
    }
    return $result
}

function Initialize-PccWalker {
    # 編譯一次快速走訪器（C#，直接呼叫 FindFirstFileExW）。PowerShell 逐項處理每個檔案太慢，掃整顆磁碟要十分鐘以上。
    # 規則與 Get-PccDirStats 一致：不跟隨 junction／符號連結（名稱代理類型的 reparse point）；
    # 雲端資料夾（OneDrive 等非名稱代理的 reparse point）照常走訪；只在雲端、本機沒有內容的檔案另外統計，不計入大小。
    # Windows 容器的資料不進入（NoWalk，見 PccNoWalkReason），路徑記在 NotEntered。
    if ('PccWalker' -as [type]) { return }
    Add-Type -TypeDefinition (@'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using FT = System.Runtime.InteropServices.ComTypes.FILETIME;
public class PccBigFile { public string Path; public long Bytes; public DateTime LastWrite; }
public class PccBucket { public string Parent; public string Path; public bool LooseFiles; public long Bytes; public long Files; }
public class PccWalkResult {
    public string Root; public long Bytes; public long Files; public long Dirs; public int Errors; public int SkippedLinks;
    public long CloudOnlyBytes; public long CloudOnlyFiles; public long OldBytes; public long OldFiles; public double Seconds;
    // NewestFileTime：走訪到的檔案（不含只在雲端的檔案）中最新的修改時間（FILETIME；0 表示沒有檔案）
    public long NewestFileTime;
    public List<string> DeniedSamples = new List<string>();
    // NotEntered：刻意不進入的 Windows 容器資料；大小沒有計入
    public List<string> NotEntered = new List<string>();
    public List<PccBigFile> BigFiles = new List<PccBigFile>();
    public List<PccBucket> Buckets = new List<PccBucket>();
}
public static class PccWalker {
/*PCC_NOWALK*/
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct FindData {
        public uint Attr; public FT Created; public FT Accessed; public FT Written;
        public uint SizeHigh; public uint SizeLow; public uint Reserved0; public uint Reserved1;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string AltName;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr FindFirstFileExW(string name, int infoLevel, out FindData data, int searchOp, IntPtr filter, int flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool FindNextFileW(IntPtr h, out FindData data);
    [DllImport("kernel32.dll")]
    static extern bool FindClose(IntPtr h);
    const uint DIR = 0x10, REPARSE = 0x400, OFFLINE = 0x1000, RECALL_ON_DATA = 0x400000, NAME_SURROGATE = 0x20000000;

    static string Long(string p) {
        if (p.StartsWith(@"\\?\")) return p;
        if (p.StartsWith(@"\\")) return @"\\?\UNC\" + p.Substring(2);
        return @"\\?\" + p;
    }
    static string Show(string p) { return p.EndsWith(":") ? p + @"\" : p; }
    static int[] Add(int[] a, int v) { int[] b = new int[a.Length + 1]; a.CopyTo(b, 0); b[a.Length] = v; return b; }
    static string Trim(string p) { string t = p.TrimEnd('\\'); return t.Length == 0 ? p : t; }
    // NTFS 允許超出 .NET DateTime 範圍的檔案時間（例如 0x7FFF000000000000）；轉換失敗時回傳 MinValue，不讓背景執行緒丟例外
    static readonly long MaxFileTime = DateTime.MaxValue.ToFileTimeUtc();
    static DateTime SafeFileTime(long wt) {
        if (wt < 0 || wt > MaxFileTime) return DateTime.MinValue;
        try { return DateTime.FromFileTime(wt); } catch (ArgumentOutOfRangeException) { return DateTime.MinValue; }
    }

    // root：要走訪的資料夾。minBig：大於等於這個大小的檔案列入 BigFiles（0 表示不收集）。
    // breakdown：要拆出「子資料夾各多大」的上層資料夾（完整路徑）。skip：完全不進入的資料夾（完整路徑）。
    // threads：同時列舉的資料夾數。SSD 上多執行緒能明顯縮短時間；傳統硬碟可傳 1。
    public static PccWalkResult Walk(string root, long minBig, string[] breakdown, string[] skip) {
        return Walk(root, minBig, breakdown, skip, Math.Min(8, Environment.ProcessorCount));
    }
    public static PccWalkResult Walk(string root, long minBig, string[] breakdown, string[] skip, int threads) {
        return Walk(root, minBig, breakdown, skip, threads, DateTime.MinValue);
    }
    // olderThan：最後修改時間早於這個時間的檔案另外計入 OldBytes／OldFiles（DateTime.MinValue 表示不統計）
    public static PccWalkResult Walk(string root, long minBig, string[] breakdown, string[] skip, int threads, DateTime olderThan) {
        DateTime t0 = DateTime.UtcNow;
        PccWalkResult res = new PccWalkResult(); res.Root = root;
        if (NoWalk.Hit(root)) { res.NotEntered.Add(root); return res; }
        HashSet<string> bp = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (breakdown != null) foreach (string b in breakdown) if (!String.IsNullOrEmpty(b)) bp.Add(Trim(b));
        HashSet<string> sk = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (skip != null) foreach (string s in skip) if (!String.IsNullOrEmpty(s)) sk.Add(Trim(s));
        Walker w = new Walker(res, minBig, bp, sk, olderThan == DateTime.MinValue ? long.MinValue : olderThan.ToFileTime());
        w.Work.Push(new KeyValuePair<string, int[]>(Trim(root), new int[0]));
        w.Pending = 1;
        int n = Math.Max(1, Math.Min(threads, 32));
        if (n == 1) { w.Run(); }
        else {
            System.Threading.Thread[] ts = new System.Threading.Thread[n];
            for (int i = 0; i < n; i++) { ts[i] = new System.Threading.Thread(w.Run, 256 * 1024); ts[i].IsBackground = true; ts[i].Start(); }
            for (int i = 0; i < n; i++) ts[i].Join();
        }
        res.Seconds = (DateTime.UtcNow - t0).TotalSeconds;
        return res;
    }

    class Walker {
        public readonly Stack<KeyValuePair<string, int[]>> Work = new Stack<KeyValuePair<string, int[]>>();
        public int Pending;
        readonly object gate = new object();
        readonly PccWalkResult res; readonly long minBig; readonly HashSet<string> bp; readonly HashSet<string> sk; readonly long oldCut;
        public Walker(PccWalkResult r, long m, HashSet<string> b, HashSet<string> s, long cut) { res = r; minBig = m; bp = b; sk = s; oldCut = cut; }

        int NewBucket(string parent, string path, bool loose) {
            PccBucket nb = new PccBucket(); nb.Parent = Show(parent); nb.Path = path; nb.LooseFiles = loose;
            lock (res.Buckets) { res.Buckets.Add(nb); return res.Buckets.Count - 1; }
        }
        PccBucket Bucket(int i) { lock (res.Buckets) { return res.Buckets[i]; } }

        public void Run() {
            long bytes = 0, files = 0, dirs = 0, cloudB = 0, cloudF = 0, oldB = 0, oldF = 0, newest = 0; int errors = 0, links = 0;
            List<KeyValuePair<string, int[]>> kids = new List<KeyValuePair<string, int[]>>();
            while (true) {
                KeyValuePair<string, int[]> cur;
                lock (gate) {
                    while (Work.Count == 0 && Pending > 0) System.Threading.Monitor.Wait(gate);
                    if (Work.Count == 0) break;
                    cur = Work.Pop();
                }
                kids.Clear();
                // 處理單一資料夾時的任何例外都只計入錯誤，不能讓執行緒結束：否則 Pending 不會遞減，其他執行緒會永遠等待
                try {
                string dir = cur.Key; int[] bk = cur.Value;
                bool isParent = bp.Contains(dir);
                long dirBytes = 0, dirFiles = 0;
                FindData d;
                IntPtr h = FindFirstFileExW(Long(dir + @"\*"), 1, out d, 0, IntPtr.Zero, 2);
                if (h == new IntPtr(-1)) {
                    int err = Marshal.GetLastWin32Error();
                    if (err != 2 && err != 18) { errors++; lock (res.DeniedSamples) { if (res.DeniedSamples.Count < 20) res.DeniedSamples.Add(Show(dir)); } }
                } else {
                    dirs++;
                    try {
                        do {
                            string name = d.Name;
                            if (name == "." || name == "..") continue;
                            uint a = d.Attr;
                            string full = dir + @"\" + name;
                            if ((a & DIR) != 0) {
                                if ((a & REPARSE) != 0 && (d.Reserved0 & NAME_SURROGATE) != 0) { links++; continue; }
                                if (sk.Contains(full)) continue;
                                if (NoWalk.HitChild(name, full)) { lock (res.NotEntered) res.NotEntered.Add(full); continue; }
                                kids.Add(new KeyValuePair<string, int[]>(full, isParent ? Add(bk, NewBucket(dir, full, false)) : bk));
                                continue;
                            }
                            long len = ((long)d.SizeHigh << 32) | d.SizeLow;
                            if ((a & (OFFLINE | RECALL_ON_DATA)) != 0) { cloudB += len; cloudF++; continue; }
                            dirBytes += len; dirFiles++;
                            long wt = ((long)(uint)d.Written.dwHighDateTime << 32) | (uint)d.Written.dwLowDateTime;
                            if (wt < oldCut) { oldB += len; oldF++; }
                            if (wt > newest && wt <= MaxFileTime) newest = wt;
                            if (minBig > 0 && len >= minBig) {
                                PccBigFile f = new PccBigFile(); f.Path = full; f.Bytes = len;
                                f.LastWrite = SafeFileTime(wt);
                                lock (res.BigFiles) res.BigFiles.Add(f);
                            }
                        } while (FindNextFileW(h, out d));
                    } finally { FindClose(h); }
                    bytes += dirBytes; files += dirFiles;
                    if (isParent && dirFiles > 0) { bk = Add(bk, NewBucket(dir, Show(dir), true)); }
                    if (dirFiles > 0) for (int i = 0; i < bk.Length; i++) {
                        PccBucket x = Bucket(bk[i]);
                        System.Threading.Interlocked.Add(ref x.Bytes, dirBytes); System.Threading.Interlocked.Add(ref x.Files, dirFiles);
                    }
                }
                } catch (Exception) { errors++; }
                lock (gate) {
                    foreach (KeyValuePair<string, int[]> k in kids) Work.Push(k);
                    Pending += kids.Count - 1;
                    if (kids.Count > 0 || Pending == 0) System.Threading.Monitor.PulseAll(gate);
                }
            }
            lock (res) {
                res.Bytes += bytes; res.Files += files; res.Dirs += dirs; res.Errors += errors; res.SkippedLinks += links;
                res.CloudOnlyBytes += cloudB; res.CloudOnlyFiles += cloudF; res.OldBytes += oldB; res.OldFiles += oldF;
                if (newest > res.NewestFileTime) res.NewestFileTime = newest;
            }
        }
    }
}
'@.Replace('/*PCC_NOWALK*/', $script:PccNoWalkCs))
}

function Invoke-PccWalk {
    # 單次走訪：同時算出總大小、大型檔案與指定上層資料夾底下各子資料夾的大小。
    # OlderThan：另外統計最後修改時間早於這個時間的檔案（OldBytes／OldFiles）
    param([string]$Root, [int64]$MinBigBytes = 0, [string[]]$Breakdown = @(), [string[]]$Skip = @(), [int]$Threads = [math]::Min(8, [Environment]::ProcessorCount), [datetime]$OlderThan = [datetime]::MinValue)
    Initialize-PccWalker
    $r = [PccWalker]::Walk($Root, $MinBigBytes, [string[]]@($Breakdown), [string[]]@($Skip), $Threads, $OlderThan)
    Add-PccNotEntered $r.NotEntered
    $r
}

function Get-PccDriveSnapshot {
    Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
        [pscustomobject]@{ Drive = $_.DeviceID; Label = $_.VolumeName; SizeBytes = [int64]$_.Size; FreeBytes = [int64]$_.FreeSpace }
    }
}

function Get-PccRunningProcesses {
    param([string[]]$Names)
    if (-not $Names) { return @() }
    @(Get-Process -Name $Names -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
}

function Get-PccFileSha256 {
    # 檔案的 SHA256（大寫十六進位，和 Get-FileHash 的 Hash 欄位格式相同），用來取代 Get-FileHash：
    # Windows PowerShell 5.1 繼承到 PowerShell 7 的 PSModulePath 時會載入 PS 7 的 Microsoft.PowerShell.Utility，Get-FileHash 就變成找不到。
    # 讀不到檔案時和 Get-FileHash 一樣寫出一筆不中斷的錯誤、不回傳值；加 -ErrorAction Stop 則丟出例外。
    # -Share：開檔時允許其他程式做什麼。預設 Read 和 Get-FileHash 相同：其他程式以寫入模式開著的檔案算讀不到，
    #   整理檔案（organize-*.ps1）靠這一點避免移走還在寫入的檔案。只是列出雜湊的報告才用 ReadWrite（例如正在寫入的紀錄檔）。
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$LiteralPath, [System.IO.FileShare]$Share = [System.IO.FileShare]::Read)
    $stream = $null; $sha = $null
    try {
        $full = $PSCmdlet.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LiteralPath)
        $stream = New-Object System.IO.FileStream($full, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $Share)
        # 5.1 的 SHA256Managed 在開啟 FIPS 原則的電腦上不能用，優先用系統提供的實作（和 Get-FileHash 相同）
        $csp = 'System.Security.Cryptography.SHA256CryptoServiceProvider' -as [type]
        $sha = if ($csp) { $csp::new() } else { [System.Security.Cryptography.SHA256]::Create() }
        $hash = [System.BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '')
    } catch {
        $ex = $_.Exception; while ($ex.InnerException) { $ex = $ex.InnerException }
        $msg = Msg "讀不到檔案 $LiteralPath：$($ex.Message)" "Cannot read file ${LiteralPath}: $($ex.Message)"
        $PSCmdlet.WriteError((New-Object System.Management.Automation.ErrorRecord((New-Object System.IO.IOException($msg, $ex)), 'PccFileReadError', [System.Management.Automation.ErrorCategory]::ReadError, $LiteralPath)))
        return
    } finally { if ($sha) { $sha.Dispose() }; if ($stream) { $stream.Dispose() } }
    $hash
}

function Save-PccJson {
    param($Object, [string]$Path)
    $json = $Object | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding $false))
}

function Read-PccJson {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
}

function Write-PccAction {
    # 把一筆動作寫進 actions.jsonl，作為 HTML 報告與溯源的依據。
    param(
        [Parameter(Mandatory)][string]$SessionDir,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Action,
        [string]$Target = '',
        [string]$Command = '',
        [int64]$BytesFreed = 0,
        [ValidateSet('done', 'partial', 'skipped', 'failed', 'pending')][string]$Result = 'done',
        [ValidateSet('yes', 'recycle-bin', 'undo-script', 'reinstall', 'no')][string]$Reversible = 'no',
        [string]$UndoHint = '',
        [string]$Evidence = '',
        [string]$Note = ''
    )
    $entry = [ordered]@{
        time       = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
        category   = $Category
        action     = $Action
        target     = $Target
        command    = $Command
        bytesFreed = $BytesFreed
        result     = $Result
        reversible = $Reversible
        undoHint   = $UndoHint
        evidence   = $Evidence
        note       = $Note
        user       = $env:USERNAME
        host       = $env:COMPUTERNAME
    }
    $line = ($entry | ConvertTo-Json -Compress -Depth 4)
    $file = Join-Path $SessionDir 'actions.jsonl'
    [System.IO.File]::AppendAllText($file, $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding $false))
}

function Get-PccSessionConflict {
    # 工作階段資料夾和要處理的位置重疊（相同、在它裡面，或位置在工作階段資料夾裡）時回傳原因，否則回傳 $null。
    # 重疊時先前的 actions.jsonl 與還原用的整理紀錄會一起被刪除或搬走。規則和 Unix 版 guard.py 的 rule_reason 相同。
    param([string]$SessionDir, [string[]]$Targets)
    $final = Get-PccFinalPath $SessionDir
    if (-not $final) { return (Msg "無法解析工作階段資料夾的實際位置：$SessionDir" "the real location of the session folder cannot be resolved: $SessionDir") }
    foreach ($t in $Targets) {
        # 字面路徑與最終實際位置都要比：junction 只有後者看得出來。位置已不存在時解析不到，只比字面
        foreach ($p in @($t, (Get-PccFinalPath $t))) {
            foreach ($s in $SessionDir, $final) {
                if ((Test-PccUnder $s $p) -or (Test-PccUnder $p $s)) {
                    return (Msg "要處理的位置（$t）和這次的工作階段資料夾（$SessionDir）重疊，先前的紀錄與還原資料會一起被刪除或搬走。請先用 new-session.ps1 在別的位置建立新的工作階段資料夾" "the location ($t) overlaps this session folder ($SessionDir), so earlier logs and undo data would be deleted or moved too. Create a new session folder somewhere else with new-session.ps1 first")
                }
            }
        }
    }
    return $null
}

function Show-PccSessionConflict {
    # 試跑時先提醒：加上 -Apply 會被拒絕。只印訊息，不寫入任何東西
    param([string]$SessionDir, [string[]]$Targets)
    $why = Get-PccSessionConflict $SessionDir $Targets
    if ($why) { Msg "注意：加上 -Apply 會被拒絕。$why。" "Note: this will be refused with -Apply: $why." }
}

function Assert-PccLogWritable {
    # 加了 -Apply、真的要刪除或搬移之前呼叫：確認紀錄寫得進去，也不會被這次的動作刪掉或搬走，否則丟出例外。沒有紀錄就不動手。
    # Targets：這次要刪除或搬移的位置。
    param([string]$SessionDir, [string[]]$Targets)
    $why = $null
    if ([string]::IsNullOrWhiteSpace($SessionDir) -or -not [System.IO.Directory]::Exists($SessionDir)) {
        $why = Msg '工作階段資料夾不存在，或不是資料夾' 'the session folder does not exist or is not a folder'
    } else {
        $conflict = Get-PccSessionConflict $SessionDir $Targets
        if ($conflict) { throw (Msg "拒絕執行，什麼都沒有改動：$conflict。" "Refused, nothing was changed: $conflict.") }
        $file = Join-Path $SessionDir 'actions.jsonl'
        try {
            # 明細檔與整理紀錄也寫在這裡，所以先確認能新增檔案；關閉時自動刪除，不留下東西。
            # 檔名長度 15 + 20 = 35 字元，和最長的明細檔名 clean-old-files-yyyyMMdd-HHmmss.log 相同：
            # 路徑太長、明細檔會寫不進去時（Windows PowerShell 5.1 的 260 字上限），這裡就會先失敗
            $probe = Join-Path $SessionDir ('pcc-write-test-' + [guid]::NewGuid().ToString('N').Substring(0, 20))
            (New-Object System.IO.FileStream($probe, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None, 1, [System.IO.FileOptions]::DeleteOnClose)).Dispose()
            # GetAttributes 看的是連結本身，指向的位置不存在時也讀得到
            $attr = try { [System.IO.File]::GetAttributes($file) } catch [System.IO.FileNotFoundException] { $null }
            if ($null -ne $attr) {
                if ($attr -band [System.IO.FileAttributes]::Directory) { $why = Msg 'actions.jsonl 是資料夾，不是檔案' 'actions.jsonl is a folder, not a file' }
                elseif (($attr -band [System.IO.FileAttributes]::ReparsePoint) -and (Get-PccLinkTarget $file)) { $why = Msg 'actions.jsonl 是連結' 'actions.jsonl is a link' }
                # 和 Write-PccAction 的 AppendAllText 用相同的方式開啟
                else { (New-Object System.IO.FileStream($file, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)).Dispose() }
            }
        } catch { $why = $_.Exception.GetBaseException().Message }
    }
    if ($why) { throw (Msg "紀錄寫不進去，所以沒有執行，什麼都沒有改動：$SessionDir（$why）" "The log cannot be written, so nothing was changed: $SessionDir ($why)") }
}

function Read-PccActions {
    param([string]$SessionDir)
    $file = Join-Path $SessionDir 'actions.jsonl'
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    @([System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8) | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })
}

function Get-PccFinalPath {
    # 用 Windows API 取得路徑的最終實際位置：路徑中任何一層的 junction、symlink、8.3 短檔名都會被解析。
    # -VolumeGuid 時回傳 \\?\Volume{GUID}\... 形式（可分辨掛載到資料夾的磁碟區）。
    # 解析失敗（不存在、無法存取、網路位置不支援 GUID 形式）回傳 $null，呼叫端應視為「無法確認」而拒絕。
    param([string]$Path, [switch]$VolumeGuid)
    if (-not ('PccNative' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class PccNative {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFinalPathNameByHandleW(IntPtr handle, StringBuilder buffer, uint length, uint flags);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);
    public static string GetFinalPath(string path, uint flags) {
        // 存取權 0 + FILE_FLAG_BACKUP_SEMANTICS：可以開啟資料夾，也不需要讀取權限
        IntPtr h = CreateFileW(path, 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero);
        if (h == new IntPtr(-1)) return null;
        try {
            StringBuilder sb = new StringBuilder(32768);
            uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, flags);
            if (n == 0 || n >= sb.Capacity) return null;
            return sb.ToString();
        } finally { CloseHandle(h); }
    }
}
'@
    }
    $r = [PccNative]::GetFinalPath($Path, $(if ($VolumeGuid) { 1 } else { 0 }))
    if (-not $r) { return $null }
    if ($VolumeGuid) { return $r }
    if ($r -like '\\?\UNC\*') { $r = '\\' + $r.Substring(8) } elseif ($r -like '\\?\*') { $r = $r.Substring(4) }
    # 本機的系統管理共用（\\localhost\C$、\\電腦名稱\C$）視為本機路徑
    if ($r -match '^\\\\([^\\]+)\\([A-Za-z])\$(\\.*)?$' -and @('localhost', '127.0.0.1', '::1', '[::1]', $env:COMPUTERNAME) -contains $Matches[1]) { $r = $Matches[2] + ':' + $(if ($Matches[3]) { $Matches[3] } else { '\' }) }
    $r.TrimEnd('\')
}

# ---- 危險位置判斷（整理與刪除腳本共用） ----
# 判斷時用 Get-PccFinalPath 取得最終實際位置（解析路徑中任何一層的 junction、symlink、8.3 短檔名），
# 例如 C:\Documents and Settings\<user>\AppData、C:\Users\All Users、C:\PROGRA~1 都會被還原成真正的位置。
# 解析不出實際位置時一律拒絕（fail-closed）。
function Test-PccUnder([string]$Child, [string]$Parent) {
    # Child 等於 Parent 或在它底下（比對完整的路徑段，C:\ab 不算在 C:\a 底下）
    if (-not $Child -or -not $Parent) { return $false }
    ($Child.TrimEnd('\') + '\').StartsWith($Parent.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}
function Get-PccResolved([string]$Path) { $f = Get-PccFinalPath $Path; if ($f) { $f } else { $Path.TrimEnd('\') } }

function Get-PccKnownUserFolders {
    # 使用者的個人資料夾：桌面、文件、圖片、影片、音樂、我的最愛、下載、OneDrive（含被重新導向到其他位置的情況）
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($n in 'Desktop', 'MyDocuments', 'MyPictures', 'MyVideos', 'MyMusic', 'Favorites') {
        $f = [Environment]::GetFolderPath($n); if ($f) { $list.Add($f) }
    }
    $dlKey = '{374DE290-123F-4565-9164-39C4925E467B}'
    $dl = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders' -Name $dlKey -ErrorAction SilentlyContinue).$dlKey
    if ($dl) { $list.Add($dl) }
    if ($env:USERPROFILE) { $list.Add((Join-Path $env:USERPROFILE 'Downloads')) }
    foreach ($v in $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial) { if ($v) { $list.Add($v) } }
    @($list | Select-Object -Unique)
}

function Get-PccUnsafeReason {
    # 回傳「這個位置不適合做這件事」的原因；可以做時回傳 $null。P 是已展開的完整路徑。
    # Purpose：Organize（整理，會整批搬走子資料夾）、Delete（永久刪除）、Recycle（送資源回收筒）。
    # 三者共同擋下：磁碟或網路分享根目錄、使用者資料夾本身或它的上層、Windows、Program Files、ProgramData、
    # 預設使用者設定檔、.ssh／.gnupg、工作階段紀錄資料夾 PCCleanup。
    # Organize：AppData 一律拒絕，只允許 Temp「底下」的子資料夾。
    # Delete／Recycle：Windows 底下只允許 Temp 與 SoftwareDistribution\Download；AppData 與 Local、Roaming、LocalLow 不能整層清，
    # 只能清底下某個程式的資料夾。Delete 另外擋下使用者的個人資料夾（文件、桌面、下載等），因為裡面是無法重建的資料。
    param([string]$P, [ValidateSet('Organize', 'Delete', 'Recycle')][string]$Purpose = 'Organize')
    # 注意：PowerShell 的 -and / -or 優先順序相同，要加括號
    if (($P -match '^[A-Za-z]:\\?$') -or ($P.StartsWith('\\') -and $P.TrimStart('\').Split('\').Count -le 2)) { return (Msg '磁碟或網路分享的根目錄' 'the root of a drive or network share') }
    $profileDir = Get-PccResolved $env:USERPROFILE
    if (Test-PccUnder $profileDir $P) { return (Msg '使用者資料夾本身或它的上層' 'the user profile itself or one of its parents') }
    $usersDir = Split-Path $profileDir -Parent
    $sysRoot = Get-PccResolved $env:SystemRoot
    if ($sysRoot -and (Test-PccUnder $P $sysRoot)) {
        $allowed = $false
        if ($Purpose -ne 'Organize') { foreach ($sub in 'Temp', 'SoftwareDistribution\Download') { if (Test-PccUnder $P (Join-Path $sysRoot $sub)) { $allowed = $true } } }
        if (-not $allowed) { return (Msg "系統、程式或帳號設定資料夾（$env:SystemRoot）" "a system, program or account settings folder ($env:SystemRoot)") }
    }
    $protected = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData,
        (Join-Path $usersDir 'Default'), (Join-Path $profileDir '.ssh'), (Join-Path $profileDir '.gnupg'))
    foreach ($s in $protected) {
        if ($s -and (Test-PccUnder $P (Get-PccResolved $s))) { return (Msg "系統、程式或帳號設定資料夾（$s）" "a system, program or account settings folder ($s)") }
    }
    $sessions = Join-Path $profileDir 'PCCleanup'
    if (Test-PccUnder $P $sessions) { return (Msg "清理工作階段的紀錄資料夾（$sessions），裡面有還原需要的紀錄" "the cleanup session folder ($sessions), which holds the logs needed to undo changes") }
    $appData = Join-Path $profileDir 'AppData'
    if ($Purpose -eq 'Organize') {
        # AppData（含 Local、Roaming、LocalLow 與 AppData 本身）一律拒絕，只允許 Temp「底下」的子資料夾，不含 Temp 本身
        if (Test-PccUnder $P $appData) {
            foreach ($t in @((Get-PccResolved $env:TEMP), (Join-Path $appData 'Local\Temp'))) {
                if ($t -and (Test-PccUnder $P $t) -and $P.TrimEnd('\').Length -gt $t.TrimEnd('\').Length) { return $null }
            }
            return (Msg "應用程式資料夾（$appData）" "an application data folder ($appData)")
        }
        return $null
    }
    foreach ($a in @($appData, (Join-Path $appData 'Local'), (Join-Path $appData 'Roaming'), (Join-Path $appData 'LocalLow'))) {
        if ((Test-PccUnder $P $a) -and (Test-PccUnder $a $P)) { return (Msg "整個應用程式資料夾（$a），只能清理底下某個程式的資料夾" "a whole application data folder ($a); only a single program's folder inside it can be cleaned") }
    }
    if ($Purpose -eq 'Delete') {
        foreach ($k in Get-PccKnownUserFolders) {
            $kr = Get-PccResolved $k
            # 資料夾被設成使用者資料夾本身或它的上層時（設定錯誤），不拿來判斷，否則所有快取都會被擋
            if (-not $kr -or (Test-PccUnder $profileDir $kr)) { continue }
            if (Test-PccUnder $P $kr) { return (Msg "使用者的個人資料夾（$k），裡面的檔案刪了無法重建；需要清理時改用 -Recycle 送資源回收筒" "a personal folder ($k) whose files cannot be rebuilt; use -Recycle to send them to the Recycle Bin instead") }
        }
    }
    return $null
}

function Get-PccTargetUnsafeReason {
    # 同時檢查路徑字面與最終實際位置（例如指向文件資料夾的 junction 也會被擋下）；解析不出實際位置時拒絕。
    param([string]$Path, [ValidateSet('Organize', 'Delete', 'Recycle')][string]$Purpose = 'Organize')
    $final = Get-PccFinalPath $Path
    if (-not $final) { return (Msg '無法解析實際位置' 'its real location cannot be resolved') }
    foreach ($cp in @($Path.TrimEnd('\'), $final) | Where-Object { $_ } | Select-Object -Unique) {
        $r = Get-PccUnsafeReason $cp $Purpose
        if ($r) { return $r }
    }
    return $null
}

$script:PccBinInfo = @{}
function Get-PccRecycleBinBlocker {
    # 回傳「這個項目無法進資源回收筒」的原因；可以進資源回收筒時回傳 $null。
    # Windows 遇到下列情況會不經詢問直接永久刪除，所以要事先擋下來：
    # 網路或卸除式磁碟、群組原則停用資源回收筒、該磁碟設定為「不要移到資源回收筒」、項目大於資源回收筒上限。
    # 判斷依據是項目「實際所在」的磁碟區（經過 junction、掛載點後的位置），不是路徑字面上的磁碟代號。
    # 無法確認時一律拒絕。資源回收筒只是已滿（但放得下）時，Windows 會清掉最舊的項目，不會永久刪除這個項目。
    param([string]$Path, [int64]$Bytes)
    if ($Path -like '\\?\UNC\*' -or ($Path.StartsWith('\\') -and -not $Path.StartsWith('\\?\'))) { return (Msg '網路路徑沒有資源回收筒' 'network paths have no Recycle Bin') }
    # 路徑字面上的磁碟代號必須是真正的磁碟區（subst 虛擬磁碟沒有自己的資源回收筒）
    if ($null -eq $script:PccVols) { $script:PccVols = @(Get-CimInstance Win32_Volume -ErrorAction SilentlyContinue) }  # 同一次執行只查一次
    $vols = $script:PccVols
    $plain = if ($Path -like '\\?\*') { $Path.Substring(4) } else { $Path }
    if ($plain -match '^([A-Za-z]:)' -and -not ($vols | Where-Object { $_.DriveLetter -eq $Matches[1].ToUpper() })) { return (Msg "$($Matches[1]) 不是真正的磁碟區（可能是 subst 虛擬磁碟），不送資源回收筒" "$($Matches[1]) is not a real volume (possibly a subst drive); not sending to the Recycle Bin") }
    $gp = Get-PccFinalPath -Path $Path -VolumeGuid
    if (-not $gp -or $gp -notmatch '\{[0-9a-fA-F-]+\}') { return (Msg '無法確認項目實際所在的磁碟區（可能是網路位置或無法存取），不送資源回收筒' 'cannot determine which volume the item is actually on (network location or inaccessible); not sending to the Recycle Bin') }
    $guid = $Matches[0].ToLower()
    if (-not $script:PccBinInfo.ContainsKey($guid)) {
        $info = @{ Blocker = $null; Cap = [int64]0; Name = $guid }
        $vol = $vols | Where-Object { $_.DeviceID -and $_.DeviceID.ToLower().Contains($guid) } | Select-Object -First 1
        if (-not $vol) { $info.Blocker = (Msg "找不到磁碟區 $guid 的資訊，無法確認資源回收筒設定" "no information for volume $guid; cannot verify Recycle Bin settings") }
        else {
            $info.Name = if ($vol.DriveLetter) { $vol.DriveLetter } else { $vol.Name }
            if ($vol.DriveType -ne 3) { $info.Blocker = (Msg "$($info.Name) 不是本機固定磁碟，可能沒有資源回收筒" "$($info.Name) is not a local fixed disk and may have no Recycle Bin") }
            foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer') {
                if ((Get-ItemProperty -LiteralPath $k -Name NoRecycleFiles -ErrorAction SilentlyContinue).NoRecycleFiles -eq 1) { $info.Blocker = (Msg '群組原則停用了資源回收筒' 'the Recycle Bin is disabled by Group Policy') }
            }
            if (-not $info.Blocker) {
                $p = Get-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\$guid" -ErrorAction SilentlyContinue
                if ($p -and $p.NukeOnDelete -eq 1) { $info.Blocker = (Msg "$($info.Name) 的資源回收筒設定為「不要將檔案移到資源回收筒」" "$($info.Name) is set to remove files immediately instead of using the Recycle Bin") }
                elseif ($p -and $p.MaxCapacity) { $info.Cap = [int64]$p.MaxCapacity * 1MB }
                # 沒有登錄設定（從未調整過資源回收筒）時，用保守的估計：磁碟區容量的 5%
                if (-not $info.Blocker -and -not $info.Cap) { $info.Cap = [int64]([double]$vol.Capacity * 0.05) }
            }
        }
        $script:PccBinInfo[$guid] = $info
    }
    $i = $script:PccBinInfo[$guid]
    if ($i.Blocker) { return $i.Blocker }
    if ($Bytes -gt $i.Cap) { return (Msg "大小 $(Format-PccSize $Bytes) 超過 $($i.Name) 資源回收筒上限 $(Format-PccSize $i.Cap)" "size $(Format-PccSize $Bytes) exceeds the $($i.Name) Recycle Bin limit of $(Format-PccSize $i.Cap)") }
    return $null
}

function Remove-PccToRecycleBin {
    # 送資源回收筒。無法確定能進資源回收筒時丟出例外、不刪除，避免被 Windows 直接永久刪除。
    param([string]$Path, [int64]$Bytes = -1)
    # 資料夾一律先走訪一次：裡面有 Windows 容器的資料時大小會低估（可能超過上限而被永久刪除），殼層刪除時也會走進去
    if (Test-PccNoWalkPath $Path) { throw "${Path}: $script:PccNoWalkReason" }
    if (Test-Path -LiteralPath $Path -PathType Container) {
        $st = Get-PccDirStats (Get-Item -LiteralPath $Path -Force).FullName
        if ($st.NotEntered.Count) { throw "$($st.NotEntered[0]): $script:PccNoWalkReason" }
        if ($Bytes -lt 0) { $Bytes = $st.Bytes }
    } elseif ($Bytes -lt 0) { $Bytes = (Get-Item -LiteralPath $Path -Force).Length }
    $blocker = Get-PccRecycleBinBlocker -Path $Path -Bytes $Bytes
    if ($blocker) { throw (Msg "無法送資源回收筒（為避免被直接永久刪除，已保留原檔）：$blocker" "Cannot send to the Recycle Bin (original kept to avoid permanent deletion): $blocker") }
    Add-Type -AssemblyName Microsoft.VisualBasic
    $ui = [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs
    $rc = [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
    if (Test-Path -LiteralPath $Path -PathType Container) {
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Path, $ui, $rc)
    } else {
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, $ui, $rc)
    }
}

function Get-PccFreePath {
    # 目的地已有同名項目時自動加上 (2)、(3)… 避免覆蓋。
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $Path }
    $dir = Split-Path $Path -Parent
    $name = [System.IO.Path]::GetFileNameWithoutExtension($Path)
    $ext = [System.IO.Path]::GetExtension($Path)
    $i = 2
    while (Test-Path -LiteralPath (Join-Path $dir "$name ($i)$ext")) { $i++ }
    Join-Path $dir "$name ($i)$ext"
}

function Test-PccIsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Remove-PccTree {
    # 刪除一個檔案或資料夾（資料夾連同內容），但不跟進 junction／符號連結：遇到連結只刪除連結本身，不碰它指向的內容。
    # Windows PowerShell 5.1 的 Remove-Item -Recurse 遇到資料夾連結時會跟進去，把目標（可能在別顆磁碟）的內容一起刪掉，所以不用它。
    # 唯讀屬性會先清掉再刪（快取裡常見，例如 git 物件）。有項目刪不掉時，先刪完其他能刪的，最後再丟出例外。
    # 不進入 Windows 容器的資料（見 PccNoWalkReason）：留在原地，算成刪不掉的項目。
    param([Parameter(Mandatory)][string]$Path)
    if (Test-PccNoWalkPath $Path) { throw "${Path}: $script:PccNoWalkReason" }
    $ro = [System.IO.FileAttributes]::ReadOnly
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if (Test-PccReparsePoint $item) {
        if ($item.PSIsContainer) { [System.IO.Directory]::Delete($item.FullName, $false) } else { [System.IO.File]::Delete($item.FullName) }
        return
    }
    if (-not $item.PSIsContainer) {
        if ($item.Attributes -band $ro) { $item.Attributes = $item.Attributes -band (-bnot $ro) }
        [System.IO.File]::Delete($item.FullName); return
    }
    if (Test-PccNoWalkDir $item.FullName) { throw "${Path}: $script:PccNoWalkReason" }
    $errors = 0; $firstError = $null
    $dirs = New-Object System.Collections.Generic.List[System.IO.DirectoryInfo]
    $stack = New-Object System.Collections.Generic.Stack[System.IO.DirectoryInfo]
    $stack.Push([System.IO.DirectoryInfo]$item)
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop(); $dirs.Add($dir)
        try { $entries = $dir.GetFileSystemInfos() } catch { $errors++; if (-not $firstError) { $firstError = $_.Exception.Message }; continue }
        foreach ($e in $entries) {
            try {
                if (Test-PccReparsePoint $e) {
                    # 連結：只刪除連結本身（RemoveDirectory／DeleteFile 都不會碰到目標）
                    if ($e -is [System.IO.DirectoryInfo]) { [System.IO.Directory]::Delete($e.FullName, $false) } else { [System.IO.File]::Delete($e.FullName) }
                } elseif ($e -is [System.IO.DirectoryInfo]) {
                    if ($e.Name -eq 'Containers' -and (Test-PccNoWalkDir $e.FullName)) { throw "$($e.FullName): $script:PccNoWalkReason" }
                    $stack.Push($e)
                } else {
                    if ($e.Attributes -band $ro) { $e.Attributes = $e.Attributes -band (-bnot $ro) }
                    [System.IO.File]::Delete($e.FullName)
                }
            } catch { $errors++; if (-not $firstError) { $firstError = $_.Exception.Message } }
        }
    }
    # 子資料夾一定排在它的上層之後，反過來刪就會先刪最深的
    for ($i = $dirs.Count - 1; $i -ge 0; $i--) {
        $d = $dirs[$i]
        try {
            if ($d.Attributes -band $ro) { $d.Attributes = $d.Attributes -band (-bnot $ro) }
            [System.IO.Directory]::Delete($d.FullName, $false)
        } catch { $errors++; if (-not $firstError) { $firstError = $_.Exception.Message } }
    }
    if ($errors) { throw (Msg "有 $errors 個項目無法刪除（被占用或沒有權限）：$firstError" "$errors items could not be deleted (in use or access denied): $firstError") }
}

# ---- 依名稱找資料夾（git 專案、快取資料夾的通則掃描共用） ----
function Initialize-PccFinder {
    # 廣度優先走訪，找出名稱符合的項目。規則與 PccWalker 一致：不跟隨 junction／符號連結（名稱代理類型的 reparse point）。
    # 找到的資料夾本身不再往下走（例如找到 Cache 就不進 Cache 裡面），但它的上層會繼續往下，
    # 所以 repo 裡的 .claude\worktrees\<名稱> 這類放在專案底下的 worktree 也找得到。
    # Windows 容器的資料不進入（NoWalk，見 PccNoWalkReason），路徑記在 NotEntered。
    if ('PccFinder' -as [type]) { return }
    Add-Type -TypeDefinition (@'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using FT = System.Runtime.InteropServices.ComTypes.FILETIME;
public class PccFindHit { public string Path; public string Parent; public string Name; public bool IsDir; public bool IsLink; public int Depth; }
public class PccFindResult { public List<PccFindHit> Hits = new List<PccFindHit>(); public bool Truncated; public long Dirs; public int Errors; public int SkippedLinks; public List<string> NotEntered = new List<string>(); }
public static class PccFinder {
/*PCC_NOWALK*/
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct FindData {
        public uint Attr; public FT Created; public FT Accessed; public FT Written;
        public uint SizeHigh; public uint SizeLow; public uint Reserved0; public uint Reserved1;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string AltName;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr FindFirstFileExW(string name, int infoLevel, out FindData data, int searchOp, IntPtr filter, int flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool FindNextFileW(IntPtr h, out FindData data);
    [DllImport("kernel32.dll")]
    static extern bool FindClose(IntPtr h);
    const uint DIR = 0x10, REPARSE = 0x400, NAME_SURROGATE = 0x20000000;
    static string Long(string p) {
        if (p.StartsWith(@"\\?\")) return p;
        if (p.StartsWith(@"\\")) return @"\\?\UNC\" + p.Substring(2);
        return @"\\?\" + p;
    }
    static string Trim(string p) { string t = p.TrimEnd('\\'); return t.Length == 0 ? p : t; }

    // root：起點。maxDepth：最多往下幾層（root 的子項目是第 1 層）。match：要找的名稱（不分大小寫）。
    // matchFiles：檔案也算（git worktree 的 .git 是檔案）。skipNames：不進入的資料夾名稱（以 * 結尾的是名稱前綴）。skipPaths：不進入的完整路徑。
    // maxDirs：最多列舉幾個資料夾，超過就停止並標記 Truncated。
    // reportLinks：名稱符合的 junction／符號連結（資料夾或檔案）也列入 Hits（IsLink = true），但不跟進、不讀內容；預設略過。
    public static PccFindResult Find(string root, int maxDepth, string[] match, bool matchFiles, string[] skipNames, string[] skipPaths, long maxDirs) {
        return Find(root, maxDepth, match, matchFiles, skipNames, skipPaths, maxDirs, false);
    }
    public static PccFindResult Find(string root, int maxDepth, string[] match, bool matchFiles, string[] skipNames, string[] skipPaths, long maxDirs, bool reportLinks) {
        PccFindResult res = new PccFindResult();
        if (NoWalk.Hit(root)) { res.NotEntered.Add(root); return res; }
        HashSet<string> m = new HashSet<string>(match ?? new string[0], StringComparer.OrdinalIgnoreCase);
        HashSet<string> sn = new HashSet<string>(skipNames ?? new string[0], StringComparer.OrdinalIgnoreCase);
        List<string> snPrefix = new List<string>();
        foreach (string s in sn) if (s.Length > 1 && s.EndsWith("*")) snPrefix.Add(s.Substring(0, s.Length - 1));
        HashSet<string> sp = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (skipPaths != null) foreach (string s in skipPaths) if (!String.IsNullOrEmpty(s)) sp.Add(Trim(s));
        Queue<KeyValuePair<string, int>> q = new Queue<KeyValuePair<string, int>>();
        string r0 = Trim(root);
        if (r0.EndsWith(":")) r0 += @"\";
        q.Enqueue(new KeyValuePair<string, int>(r0, 0));
        while (q.Count > 0) {
            if (maxDirs > 0 && res.Dirs >= maxDirs) { res.Truncated = true; break; }
            KeyValuePair<string, int> cur = q.Dequeue();
            string dir = cur.Key; int depth = cur.Value;
            FindData d;
            IntPtr h = FindFirstFileExW(Long(dir.TrimEnd('\\') + @"\*"), 1, out d, 0, IntPtr.Zero, 2);
            if (h == new IntPtr(-1)) {
                int err = Marshal.GetLastWin32Error();
                if (err != 2 && err != 18) res.Errors++;
                continue;
            }
            res.Dirs++;
            try {
                do {
                    string name = d.Name;
                    if (name == "." || name == "..") continue;
                    bool isDir = (d.Attr & DIR) != 0;
                    string full = dir.TrimEnd('\\') + @"\" + name;
                    bool isLink = (d.Attr & REPARSE) != 0 && (d.Reserved0 & NAME_SURROGATE) != 0;
                    if (reportLinks && isLink && m.Contains(name)) {
                        PccFindHit lh = new PccFindHit(); lh.Path = full; lh.Parent = dir; lh.Name = name; lh.IsDir = isDir; lh.IsLink = true; lh.Depth = depth + 1;
                        res.Hits.Add(lh);
                        continue;
                    }
                    if (isDir && isLink) { res.SkippedLinks++; continue; }
                    if (m.Contains(name) && (isDir || matchFiles)) {
                        PccFindHit hit = new PccFindHit(); hit.Path = full; hit.Parent = dir; hit.Name = name; hit.IsDir = isDir; hit.IsLink = isLink; hit.Depth = depth + 1;
                        res.Hits.Add(hit);
                        continue;
                    }
                    if (!isDir) continue;
                    if (sn.Contains(name) || sp.Contains(full)) continue;
                    bool pre = false;
                    foreach (string x in snPrefix) if (name.StartsWith(x, StringComparison.OrdinalIgnoreCase)) { pre = true; break; }
                    if (pre) continue;
                    if (depth + 1 >= maxDepth) continue;
                    if (NoWalk.HitChild(name, full)) { res.NotEntered.Add(full); continue; }
                    q.Enqueue(new KeyValuePair<string, int>(full, depth + 1));
                } while (FindNextFileW(h, out d));
            } catch (Exception) { res.Errors++; }
            finally { FindClose(h); }
        }
        return res;
    }
}
'@.Replace('/*PCC_NOWALK*/', $script:PccNoWalkCs))
}

function Find-PccNamedItems {
    param([string]$Root, [int]$MaxDepth = 8, [string[]]$Match, [switch]$MatchFiles, [string[]]$SkipNames = @(), [string[]]$SkipPaths = @(), [int64]$MaxDirs = 200000, [switch]$ReportLinks)
    Initialize-PccFinder
    $r = [PccFinder]::Find($Root, $MaxDepth, [string[]]@($Match), [bool]$MatchFiles, [string[]]@($SkipNames), [string[]]@($SkipPaths), $MaxDirs, [bool]$ReportLinks)
    Add-PccNotEntered $r.NotEntered
    $r
}

# ---- 找 git 專案的預設範圍 ----
# 預設只找常見的開發資料夾，不掃整個使用者資料夾或磁碟根目錄：下載、桌面、OneDrive、暫存、AppData 這類放別人給的檔案或同步資料的地方不找，
# 這些地方的專案常常來自別人，列出來也沒有幫助。使用者可用 -Roots 自己指定其他位置。
$script:PccGitScanSkipNames = @('Downloads', 'Desktop', '桌面', '下載', 'Temp', 'OneDrive', 'OneDrive - *', 'AppData')
$script:PccGitDevFolderNames = @('source', 'repos', 'Code', 'Projects', 'dev', 'GitHub')
$script:PccGitDriveFolderNames = @('Code', 'src', 'repos', 'Projects', 'dev', 'GitHub')
function Get-PccGitScanExcludedPaths {
    # 不找 git 專案的位置（完整路徑）：下載、桌面、OneDrive、暫存資料夾、AppData
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($f in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('LocalApplicationData'), [Environment]::GetFolderPath('ApplicationData'),
            $env:TEMP, $env:TMP, $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) { if ($f) { $list.Add($f.TrimEnd('\')) } }
    $dlKey = '{374DE290-123F-4565-9164-39C4925E467B}'
    $dl = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders' -Name $dlKey -ErrorAction SilentlyContinue).$dlKey
    if ($dl) { $list.Add($dl.TrimEnd('\')) }
    if ($env:USERPROFILE) {
        foreach ($n in 'Downloads', 'Desktop', 'AppData', 'OneDrive') { $list.Add([System.IO.Path]::Combine($env:USERPROFILE, $n)) }
        # 商用帳號的「OneDrive - 公司名」
        foreach ($d in @(Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Force -Filter 'OneDrive*' -ErrorAction SilentlyContinue)) { $list.Add($d.FullName) }
    }
    @($list | Select-Object -Unique)
}
function Get-PccGitDefaultRoots {
    # 預設要找 git 專案的資料夾：使用者資料夾底下的 source、repos、Code、Projects、dev、GitHub 與「文件\GitHub」，
    # 以及每顆磁碟根目錄的 Code、src、repos、Projects、dev、GitHub。只列出存在的資料夾；在 Excluded 底下、不在本機固定磁碟上的不列出（放在 Skipped）。
    param([string]$UserProfile = $env:USERPROFILE, [string]$Documents = [Environment]::GetFolderPath('MyDocuments'),
        [string[]]$DriveRoots = @(Get-PccDriveSnapshot | ForEach-Object { "$($_.Drive)\" }), [string[]]$Excluded = (Get-PccGitScanExcludedPaths))
    $cand = New-Object System.Collections.Generic.List[string]
    if ($UserProfile) {
        foreach ($n in $script:PccGitDevFolderNames) { $cand.Add([System.IO.Path]::Combine($UserProfile, $n)) }
        $cand.Add([System.IO.Path]::Combine($UserProfile, 'Documents', 'GitHub'))
    }
    if ($Documents) { $cand.Add([System.IO.Path]::Combine($Documents, 'GitHub')) }
    foreach ($d in $DriveRoots) { if ($d) { foreach ($n in $script:PccGitDriveFolderNames) { $cand.Add([System.IO.Path]::Combine($d, $n)) } } }
    $roots = New-Object System.Collections.Generic.List[string]
    $skipped = New-Object System.Collections.Generic.List[object]
    foreach ($c in $cand) {
        # 先確認是本機固定磁碟上的路徑（白名單），才去開啟它
        $why = Get-PccUnsafePathReason $c
        if ($why) { $skipped.Add([pscustomobject]@{ Path = $c; Reason = (Get-PccSkipCode $why); Detail = $why }); continue }
        if (-not (Test-Path -LiteralPath $c -PathType Container)) { continue }
        $real = Resolve-PccRealPath $c
        if (-not $real) { continue }
        $real = Get-PccResolved $real
        if (@($Excluded | Where-Object { $_ -and ((Test-PccUnder $real $_) -or (Test-PccUnder $c $_)) }).Count) { $skipped.Add([pscustomobject]@{ Path = $c; Reason = 'excluded' }); continue }
        if (@($roots | Where-Object { Test-PccUnder $real $_ }).Count) { continue }
        foreach ($r in @($roots | Where-Object { Test-PccUnder $_ $real })) { [void]$roots.Remove($r) }
        $roots.Add($real)
    }
    [pscustomobject]@{ Roots = $roots.ToArray(); Skipped = $skipped.ToArray() }
}

# ---- 本機路徑檢查（掃描起點用） ----
# 要掃描的位置必須在本機固定磁碟上：不是 UNC、網路磁碟機、抽取式磁碟、subst 到網路的磁碟，路徑上的 junction／符號連結也不能指到這些位置。
# 只讀屬性與連結本身記錄的目標，不跟進連結去開啟目標。
function Get-PccLinkTarget([string]$Path) {
    # 只讀連結本身記錄的目標，不跟進；不是 junction／符號連結（例如 OneDrive 的雲端檔）時回傳 $null
    try {
        $i = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        $t = if ($i.PSObject.Properties['LinkTarget'] -and $i.LinkTarget) { $i.LinkTarget } elseif ($i.PSObject.Properties['Target']) { @($i.Target)[0] } else { $null }
        if (-not $t) { return $null }
        $t = "$t"
        # \\?\、\??\ 前綴：UNC 改寫成 \\主機\…（會被判為網路），磁碟路徑去掉前綴
        if ($t -match '^(?:\\\\\?\\|\\\?\?\\)UNC\\(.*)$') { return ('\\' + $Matches[1]) }
        if ($t -match '^(?:\\\\\?\\|\\\?\?\\)([A-Za-z]:\\.*)$') { return $Matches[1] }
        if ($t -match '^([A-Za-z]:|\\|/)') { return $t }
        # 前綴已經被去掉、只剩「UNC\主機\分享\…」的形式（Windows PowerShell 5.1 的 Target 可能這樣回傳）：一樣是網路位置，
        # 不能當成相對路徑接到連結所在的資料夾後面
        if ($t -match '^UNC\\(.*)$') { return ('\\' + $Matches[1]) }
        [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($Path), $t)
    } catch { $null }
}
function Initialize-PccDosDevice {
    if ('PccDosDevice' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PccDosDevice {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint QueryDosDeviceW(string name, [Out] char[] buffer, int max);
    // 磁碟代號（例如 "C:"）對應的裝置；subst 會是 \??\D:\資料夾 或 \??\UNC\主機\分享
    public static string[] Query(string name) {
        char[] buf = new char[32768];
        uint n = QueryDosDeviceW(name, buf, buf.Length);
        if (n == 0) return null;
        return new string(buf, 0, (int)n).Split(new char[] { '\0' }, StringSplitOptions.RemoveEmptyEntries);
    }
}
'@
}
function Get-PccDeviceTargetProblem([string]$Letter, [string[]]$Targets, [int]$Depth = 0) {
    # 只看 QueryDosDevice 回傳的字串：必須是本機的磁碟區（\Device\HarddiskVolumeN），或 subst 到另一個也通過檢查的本機路徑（\??\D:\資料夾）。
    # 其他對應（\??\UNC\主機\分享、\Device\LanmanRedirector\…、\Device\Mup\… 等）一律不接受。沒問題回傳 $null。
    foreach ($t in $Targets) {
        if ($t -match '^\\Device\\HarddiskVolume\d+$') { continue }
        if ($t -match '^\\\?\?\\([A-Za-z]:\\.*)$' -and $Depth -lt 4) {
            $r = Get-PccUnsafePathReason $Matches[1] ($Depth + 1)
            if ($r -eq $script:PccNoWalkReason) { return $r }
            if ($r) { return "drive ${Letter}: is substituted for $t ($r)" }
            continue
        }
        return "drive ${Letter}: maps to $t"
    }
    $null
}
function Get-PccDriveProblem([string]$Letter, [int]$Depth = 0) {
    # 磁碟必須是本機固定磁碟（DriveType Fixed），且對應到本機的磁碟區（\Device\HarddiskVolumeN），
    # 或 subst 到另一個也符合條件的本機路徑。沒問題回傳 $null。結果在同一個程序裡快取。
    $L = $Letter.ToUpperInvariant()
    if (-not $script:PccDriveCheck) { $script:PccDriveCheck = @{} }
    if ($script:PccDriveCheck.ContainsKey($L)) { return $script:PccDriveCheck[$L] }
    $why = $null
    try {
        $dt = (New-Object System.IO.DriveInfo $L).DriveType
        if ($dt -ne [System.IO.DriveType]::Fixed) { $why = "drive ${L}: is $dt, not a fixed local drive" }
    } catch { $why = "drive ${L}: could not be checked" }
    if (-not $why) {
        Initialize-PccDosDevice
        $targets = [PccDosDevice]::Query("${L}:")
        if (-not $targets) { $why = "drive ${L}: could not be queried" }
        else { $why = Get-PccDeviceTargetProblem $L $targets $Depth }
    }
    $script:PccDriveCheck[$L] = $why
    $why
}
# 只做字串正規化（處理 .、..、多餘的分隔符號），不碰檔案系統。
# GetFullPath 遇到含 ~ 的路徑會當成 8.3 短檔名、呼叫 GetLongPathName 查檔案系統（可能經 junction 或網路磁碟機連到外部主機），
# 所以先把 ~ 換成佔位字元（Get-PccUnsafePathReason 已拒絕含佔位字元的輸入），正規化後再換回來；短檔名保持原樣，由呼叫端逐段檢查。
function ConvertTo-PccLexicalFullPath([string]$Path) {
    $ph = [string][char]0xE000
    [System.IO.Path]::GetFullPath($Path.Replace('~', $ph)).Replace($ph, '~')
}
# 呼叫端傳入的路徑：相對路徑用目前資料夾補成完整路徑（Path.Combine 只做字串處理）；
# 其他形式（UNC、\\?\、//主機、\ 開頭、C:相對路徑）原樣回傳，交給 Get-PccUnsafePathReason 拒絕。不碰檔案系統。
function ConvertTo-PccArgPath([string]$Path) {
    if (-not $Path -or $Path -match '^([A-Za-z]:|[\\/])') { return $Path }
    $base = (Get-Location).ProviderPath
    if (-not $base) { return $Path }
    [System.IO.Path]::Combine($base, $Path)
}
function Get-PccSkipCode([string]$Reason) {
    # Get-PccUnsafePathReason 的原因 → 掃描結果裡的代碼
    if ($Reason -eq $script:PccNoWalkReason) { 'container-layers' } else { 'not-local' }
}
function Get-PccSkipText([string]$Reason) {
    # 代碼是 not-local 時給使用者看的說明：讀不到資料夾、連結或磁碟資訊時只是「確認不了」，不能說成不在本機
    if ($Reason -match '(^|: |\()could not (read |be (checked|queried))|link target could not be read') { Msg '無法確認實際位置，所以不掃' 'not scanned because its real location could not be confirmed' }
    else { Msg '不在本機固定磁碟上，或路徑上的連結指到別處' 'not on a local fixed drive, or a link on the path leads elsewhere' }
}
function Test-PccSkipListed($List, [string]$Path) {
    # 沒有掃的位置清單裡是不是已經有這個路徑（-Roots 同時給了上層與它本身時，走訪途中會再遇到一次）。只比對字串
    $k = { param($p) ("$p".Replace('/', '\') -replace '^\\\\\?\\', '').TrimEnd('\') }
    $me = & $k $Path
    @($List | Where-Object { $_ -and (& $k $_.Path) -eq $me }).Count -gt 0
}
function Get-PccUnsafePathReason([string]$Path, [int]$Depth = 0) {
    # 白名單：完整路徑必須是「X:\」開頭、所在磁碟通過 Get-PccDriveProblem，且沿途的 junction／符號連結目標也符合同樣條件。
    # 路徑尾端不存在的部分不檢查（git 開檔會在本機失敗）；其他讀不到的情況、其他種類的 reparse point 都不接受。沒問題回傳 $null。
    # 順序：先只看字串（形式與字元），再只看磁碟代號（DriveType、QueryDosDevice），都通過後才正規化路徑、逐段讀屬性，
    # 避免 UNC、網路磁碟機上的路徑在檢查前就被開啟（例如 GetFullPath 展開 8.3 短檔名時會經 SMB 連到外部主機）。
    # 指到 Windows 容器資料（見 PccNoWalkReason）的路徑也不接受，原因固定是 $script:PccNoWalkReason。每一段先比對再讀屬性，不會開啟 Containers 裡面的項目。
    if ($Depth -gt 8) { return 'too many nested links' }
    if (-not $Path) { return 'empty path' }
    # \\?\X:\ 形式一律不接受，但指到容器資料、磁碟也在本機時要說出真正的原因；UNC 維持「不在本機」
    if ($Path -match '^\\\\\?\\[A-Za-z]:\\' -and (Test-PccNoWalkPath $Path) -and -not (Get-PccDriveProblem $Path.Substring(4, 1) $Depth)) { return $script:PccNoWalkReason }
    if ($Path -notmatch '^[A-Za-z]:[\\/]') { return 'not an absolute path on a drive letter' }
    if ($Path -match '[\x00-\x1f\x7f?*"<>|\uE000]' -or $Path.IndexOf(':', 2) -ge 0) { return 'contains characters that are not allowed in a local path' }
    $dp = Get-PccDriveProblem $Path.Substring(0, 1) $Depth
    if ($dp) { return $dp }
    $full = try { ConvertTo-PccLexicalFullPath $Path } catch { return 'invalid path' }
    if ($full -notmatch '^[A-Za-z]:\\') { return 'not an absolute path on a drive letter' }
    $dp = Get-PccDriveProblem $full.Substring(0, 1) $Depth
    if ($dp) { return $dp }
    $cur = $full.Substring(0, 3)
    foreach ($part in ($full.Substring(3) -split '\\' | Where-Object { $_ })) {
        $cur = [System.IO.Path]::Combine($cur, $part)
        if (Test-PccNoWalkPath $cur) { return $script:PccNoWalkReason }
        $attr = $null
        try { $attr = [System.IO.File]::GetAttributes($cur) }
        catch [System.IO.FileNotFoundException] { return $null }
        catch [System.IO.DirectoryNotFoundException] { return $null }
        catch { return "could not read $cur" }
        if ($attr -band [System.IO.FileAttributes]::ReparsePoint) {
            $it = Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
            $lt = if ($it -and $it.PSObject.Properties['LinkType']) { "$($it.LinkType)" } else { '' }
            if ($lt -ne 'Junction' -and $lt -ne 'SymbolicLink') { return "reparse point that is not a junction or symbolic link: $cur" }
            $t = Get-PccLinkTarget $cur
            if (-not $t) { return "link target could not be read: $cur" }
            $r = Get-PccUnsafePathReason $t ($Depth + 1)
            if ($r -eq $script:PccNoWalkReason) { return $r }
            if ($r) { return "link $cur -> ${t}: $r" }
            # 目標沒問題時，後面各段照字面路徑繼續逐段檢查：不能只檢查「目標＋剩餘路徑」就結束，目標字串正規化後可能變成另一個（不存在的）路徑
            continue
        }
        # 經由連結、8.3 短檔名或 subst 磁碟走到 Containers 時字面比對不出來：名稱是 Containers 或含 ~ 的這一段，再用實際位置比對一次。
        # 上面各段都通過了，所以最多只開到 Containers 本身，不會開啟裡面的項目。確認不了實際位置時不接受。
        # 只拿來比對，$cur 維持字面路徑
        if ($part.Contains('~') -or $part -eq 'Containers') {
            $long = Get-PccFinalPath $cur
            if (-not $long) { return "could not read $cur" }
            if (Test-PccNoWalkPath $long) { return $script:PccNoWalkReason }
        }
    }
    $null
}

# 專案產物：資料夾名稱 + 同層必須有的標記檔（參考 kondo 的做法）。標記檔可用萬用字元。
# 只用名稱與標記檔判斷，不問 git（不知道它是否被 .gitignore 排除），所以只列出大小供參考，不會自動刪除。
$script:PccArtifactRules = @(
    @{ name = 'node_modules'; markers = @('package.json'); kind = 'Node.js' }
    @{ name = '.next'; markers = @('package.json'); kind = 'Next.js' }
    @{ name = '.nuxt'; markers = @('package.json'); kind = 'Nuxt' }
    @{ name = '.svelte-kit'; markers = @('package.json'); kind = 'SvelteKit' }
    @{ name = '.angular'; markers = @('angular.json'); kind = 'Angular' }
    @{ name = '.parcel-cache'; markers = @('package.json'); kind = 'Parcel' }
    @{ name = '.turbo'; markers = @('package.json', 'turbo.json'); kind = 'Turborepo' }
    @{ name = 'target'; markers = @('Cargo.toml'); kind = 'Rust' }
    @{ name = 'target'; markers = @('pom.xml'); kind = 'Maven' }
    @{ name = 'build'; markers = @('build.gradle', 'build.gradle.kts', 'settings.gradle', 'settings.gradle.kts'); kind = 'Gradle' }
    @{ name = '.gradle'; markers = @('build.gradle', 'build.gradle.kts', 'settings.gradle', 'settings.gradle.kts'); kind = 'Gradle' }
    @{ name = 'bin'; markers = @('*.csproj', '*.fsproj', '*.vbproj'); kind = '.NET' }
    @{ name = 'obj'; markers = @('*.csproj', '*.fsproj', '*.vbproj'); kind = '.NET' }
    @{ name = '.venv'; markers = @('pyproject.toml', 'requirements.txt', 'setup.py', 'Pipfile'); kind = 'Python' }
    @{ name = 'venv'; markers = @('pyproject.toml', 'requirements.txt', 'setup.py', 'Pipfile'); kind = 'Python' }
    @{ name = '__pycache__'; markers = @('*.py'); kind = 'Python' }
    @{ name = '.pytest_cache'; markers = @('pyproject.toml', 'pytest.ini', 'setup.cfg', 'tox.ini', 'setup.py'); kind = 'Python' }
    @{ name = '.mypy_cache'; markers = @('pyproject.toml', 'mypy.ini', 'setup.cfg', 'setup.py'); kind = 'Python' }
    @{ name = '.tox'; markers = @('tox.ini', 'pyproject.toml'); kind = 'Python' }
    @{ name = '.dart_tool'; markers = @('pubspec.yaml'); kind = 'Dart/Flutter' }
    @{ name = 'build'; markers = @('pubspec.yaml'); kind = 'Flutter' }
    @{ name = '.zig-cache'; markers = @('build.zig'); kind = 'Zig' }
    @{ name = 'zig-out'; markers = @('build.zig'); kind = 'Zig' }
    @{ name = '_build'; markers = @('mix.exs'); kind = 'Elixir' }
    @{ name = 'deps'; markers = @('mix.exs'); kind = 'Elixir' }
    @{ name = '.stack-work'; markers = @('stack.yaml'); kind = 'Haskell' }
    @{ name = 'dist-newstyle'; markers = @('*.cabal', 'cabal.project'); kind = 'Haskell' }
    @{ name = 'vendor'; markers = @('composer.json'); kind = 'PHP' }
    @{ name = 'Library'; markers = @('ProjectSettings'); kind = 'Unity' }
    @{ name = 'Temp'; markers = @('ProjectSettings'); kind = 'Unity' }
    @{ name = 'Intermediate'; markers = @('*.uproject'); kind = 'Unreal' }
    @{ name = 'Binaries'; markers = @('*.uproject'); kind = 'Unreal' }
    @{ name = 'DerivedDataCache'; markers = @('*.uproject'); kind = 'Unreal' }
    @{ name = '.terraform'; markers = @('*.tf'); kind = 'Terraform' }
)
function Get-PccArtifactKind {
    # 依名稱與同層的標記檔判斷是不是專案產物；不是時回傳 $null。Dir 是產物資料夾的完整路徑。
    # junction／符號連結不算產物：它指向的是別處的資料。
    param([string]$Dir)
    $it = Get-Item -LiteralPath $Dir -Force -ErrorAction SilentlyContinue
    if (-not $it -or -not $it.PSIsContainer -or (Test-PccReparsePoint $it)) { return $null }
    $name = Split-Path $Dir -Leaf; $parent = Split-Path $Dir -Parent
    foreach ($r in $script:PccArtifactRules) {
        if ($r.name -ne $name) { continue }
        foreach ($mk in $r.markers) {
            if (@(Get-ChildItem -LiteralPath $parent -Filter $mk -Force -ErrorAction SilentlyContinue | Select-Object -First 1).Count) { return $r.kind }
        }
    }
    return $null
}

# 專案產物重新產生的方式（列在掃描結果裡供參考）
$script:PccArtifactRebuild = @{
    'Node.js' = 'npm install / pnpm install / yarn'; 'Next.js' = 'next build'; 'Nuxt' = 'nuxt build'; 'SvelteKit' = 'vite build'; 'Angular' = 'ng build'
    'Parcel' = 'parcel build'; 'Turborepo' = 'turbo run build'; 'Rust' = 'cargo build'; 'Maven' = 'mvn package'; 'Gradle' = 'gradle build'; '.NET' = 'dotnet build'
    'Python' = 'pip install -r requirements.txt / uv sync'; 'Dart/Flutter' = 'flutter pub get'; 'Flutter' = 'flutter build'; 'Zig' = 'zig build'; 'Elixir' = 'mix deps.get && mix compile'
    'Haskell' = 'stack build / cabal build'; 'PHP' = 'composer install'; 'Unity' = (Msg '用 Unity 重新開啟專案' 'reopen the project in Unity'); 'Unreal' = (Msg '用 Unreal 重新開啟或建置專案' 'reopen or rebuild the project in Unreal'); 'Terraform' = 'terraform init'
}

# ---- 把資料夾搬到另一顆磁碟（relocate-*.ps1 共用） ----
# 流程與每一步的狀態見 relocate-apply.ps1 開頭。逐檔的清單、複製、核對與移除用 C#：一次開檔就取得屬性、大小、時間、連結數、替代資料流與雜湊，
# 路徑一律用 \\?\，不受 Windows PowerShell 5.1 的 260 字上限影響。
# 刪除只有一個入口（PccRelocate.Remove）：每個檔案刪除之前，都當場確認另一邊的同一個位置有一份獨立、內容相同的檔案，
# 不採信狀態檔或先前的清單；確認不了的一律留著並回報。所以不用 Remove-PccTree。
function Initialize-PccRelocate {
    if ('PccRelocate' -as [type]) { return }
    Add-Type -TypeDefinition (@'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;
using FT = System.Runtime.InteropServices.ComTypes.FILETIME;
// 一個檔案、資料夾或替代資料流（Stream 不是空字串）。Rel 是相對於根目錄的路徑
public class PccRelItem {
    public string Rel; public string Stream = ""; public bool IsDir; public long Size; public uint Attr;
    public long Created; public long Written; public long Changed; public string FileId = ""; public uint Volume; public uint Links; public string Hash = "";
    public string Key { get { return Rel + "\0" + Stream; } }
}
public class PccRelProblem { public string Kind; public string Rel; public int Code; }
public class PccRelList {
    public List<PccRelItem> Items = new List<PccRelItem>(); public List<PccRelProblem> Problems = new List<PccRelProblem>();
    public long Bytes; public long Files; public long Dirs; public string LongestRel = ""; public PccRelItem Root;
}
// Kind 與 Code（Windows 錯誤碼）由 PowerShell 端轉成中英文訊息
public class PccRelException : Exception {
    public string Kind; public string Rel; public int Code;
    public PccRelException(string kind, string rel, int code) : base(kind + ": " + rel + (code != 0 ? " (Windows error " + code + ")" : "")) { Kind = kind; Rel = rel; Code = code; }
}
public static class PccRelocate {
/*PCC_NOWALK*/
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct FindData {
        public uint Attr; public FT Created; public FT Accessed; public FT Written;
        public uint SizeHigh; public uint SizeLow; public uint Reserved0; public uint Reserved1;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string AltName;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct HandleInfo {
        public uint Attr; public FT Created; public FT Accessed; public FT Written; public uint Volume;
        public uint SizeHigh; public uint SizeLow; public uint Links; public uint IndexHigh; public uint IndexLow;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct BasicInfo { public long Created; public long Accessed; public long Written; public long Changed; public uint Attr; public uint Pad; }
    [StructLayout(LayoutKind.Sequential)]
    struct AttrData { public uint Attr; public FT Created; public FT Accessed; public FT Written; public uint SizeHigh; public uint SizeLow; }
    [StructLayout(LayoutKind.Sequential)]
    struct IoStatus { public IntPtr Status; public IntPtr Info; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr FindFirstFileExW(string name, int level, out FindData data, int op, IntPtr filter, int flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool FindNextFileW(IntPtr h, out FindData data);
    [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(SafeFileHandle h, out HandleInfo info);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandleEx(SafeFileHandle h, int cls, IntPtr buf, uint size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetFileInformationByHandle(SafeFileHandle h, int cls, ref BasicInfo info, uint size);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CopyFileExW(string from, string to, IntPtr cb, IntPtr data, IntPtr cancel, uint flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CreateDirectoryW(string name, IntPtr sa);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool RemoveDirectoryW(string name);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool SetFileAttributesW(string name, uint attr);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool GetFileAttributesExW(string name, int level, out AttrData data);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CreateHardLinkW(string name, string existing, IntPtr sa);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool MoveFileExW(string from, string to, uint flags);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool FlushFileBuffers(SafeFileHandle h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadFile(SafeFileHandle h, byte[] buf, int size, out int read, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetFileInformationByHandle(SafeFileHandle h, int cls, ref int info, uint size);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, StringBuilder buf, uint size, uint flags);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] input, int inSize, byte[] output, int outSize, out int returned, IntPtr overlapped);
    [DllImport("ntdll.dll")] static extern int NtFlushBuffersFileEx(SafeFileHandle h, uint flags, IntPtr p, uint size, out IoStatus io);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool GetFileSecurityW(string name, uint what, byte[] sd, int size, out int needed);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool SetFileSecurityW(string name, uint what, byte[] sd);

    const uint READ = 0x80000000, WRITE = 0x40000000, READ_ATTR = 0x80, WRITE_ATTR = 0x100, DELETE = 0x10000;
    const uint BACKUP = 0x02000000, NOFOLLOW = 0x00200000;
    const uint A_RO = 1, A_DIR = 0x10, A_SPARSE = 0x200, A_REPARSE = 0x400, A_COMPRESSED = 0x800, A_OFFLINE = 0x1000, A_ENCRYPTED = 0x4000, A_RECALL_OPEN = 0x40000, A_RECALL_DATA = 0x400000;
    // 會照抄並核對的屬性：唯讀、隱藏、系統、保存、不編製索引
    const uint A_KEEP = 0x1 | 0x2 | 0x4 | 0x20 | 0x2000;

    static string Long(string p) { return p.StartsWith(@"\\?\") ? p : @"\\?\" + p; }
    static string Join(string root, string rel) { return Long(root) + (rel.Length > 0 ? @"\" + rel : ""); }
    static long T(FT f) { return ((long)(uint)f.dwHighDateTime << 32) | (uint)f.dwLowDateTime; }

    // 開檔。別的程式（例如防毒軟體）短暫占用時重試幾次；檔案真的在使用中時不會一直等
    static SafeFileHandle Open(string p, uint access, uint share, uint flags, int tries, out int err) {
        for (int i = 0; ; i++) {
            SafeFileHandle h = CreateFileW(p, access, share, IntPtr.Zero, 3, flags, IntPtr.Zero);
            err = h.IsInvalid ? Marshal.GetLastWin32Error() : 0;
            if (err == 0) return h;
            h.Dispose();
            if ((err != 32 && err != 33) || i + 1 >= tries) return null;
            System.Threading.Thread.Sleep(200);
        }
    }

    // 5.1 的 SHA256.Create() 是 SHA256Managed：比較慢，開啟 FIPS 原則時也不能用，所以優先用系統提供的實作
    static HashAlgorithm Sha() {
        Type t = Type.GetType("System.Security.Cryptography.SHA256CryptoServiceProvider, System.Core, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089", false);
        return t != null ? (HashAlgorithm)Activator.CreateInstance(t) : SHA256.Create();
    }
    static int Fill(SafeFileHandle h, byte[] buf) {
        int at = 0, n; byte[] b = buf;
        while (at < buf.Length) {
            if (at > 0) b = new byte[buf.Length - at];
            if (!ReadFile(h, b, b.Length, out n, IntPtr.Zero)) throw new IOException("read", unchecked((int)0x80070000) | Marshal.GetLastWin32Error());
            if (n == 0) break;
            if (at > 0) Buffer.BlockCopy(b, 0, buf, at, n);
            at += n;
        }
        return at;
    }
    // 從 h 目前的位置（剛開啟時是開頭）讀到結尾；不會關閉 h
    static string Hash(SafeFileHandle h) {
        using (HashAlgorithm a = Sha()) {
            byte[] buf = new byte[1 << 20]; int n;
            while ((n = Fill(h, buf)) > 0) a.TransformBlock(buf, 0, n, null, 0);
            a.TransformFinalBlock(buf, 0, 0);
            return BitConverter.ToString(a.Hash).Replace("-", "");
        }
    }
    // 這個程序裡實際讀過的檔案內容。鍵值含磁碟區、檔案編號、大小、修改時間與 NTFS 變更時間，任何一項變了就要重讀
    static Dictionary<string, string> read = new Dictionary<string, string>();
    static string ReadKey(PccRelItem i) { return i.Volume.ToString("x8") + i.FileId + ":" + i.Size + ":" + i.Written + ":" + i.Changed; }
    static string HashPath(string p, string rel) {
        int err; SafeFileHandle h = Open(p, READ, 1, NOFOLLOW, 10, out err);
        if (h == null) throw new PccRelException(err == 32 || err == 33 ? "in-use" : "unreadable", rel, err);
        using (h) { try { return Hash(h); } catch (IOException e) { throw new PccRelException("unreadable", rel, Marshal.GetHRForException(e) & 0xFFFF); } }
    }

    static int Info(SafeFileHandle h, PccRelItem it, IntPtr buf) {
        HandleInfo hi; if (!GetFileInformationByHandle(h, out hi)) return Marshal.GetLastWin32Error();
        it.Attr = hi.Attr; it.Created = T(hi.Created); it.Written = T(hi.Written); it.Links = hi.Links;
        it.IsDir = (hi.Attr & A_DIR) != 0;
        it.Size = it.IsDir ? 0 : ((long)hi.SizeHigh << 32) | hi.SizeLow;
        it.Volume = hi.Volume; it.FileId = hi.IndexHigh.ToString("x8") + hi.IndexLow.ToString("x8");
        if (!GetFileInformationByHandleEx(h, 0, buf, 40)) return Marshal.GetLastWin32Error();
        it.Changed = Marshal.ReadInt64(buf, 24);
        return 0;
    }

    // 列出 root 底下的所有項目（資料夾排在它的內容之前），不跟進任何連結。不能搬的項目記在 Problems。
    // hash：同時計算每個檔案與替代資料流的 SHA256。開檔時不允許別人寫入，所以有程式開著要寫的檔案會列為 in-use。
    public static PccRelList List(string root, bool hash) {
        PccRelList res = new PccRelList();
        // Windows 容器的資料不進入（見 PccNoWalkReason）：起點在裡面，或途中遇到，都列為不能搬的項目
        if (NoWalk.Hit(root)) { Bad(res, "container", "", 0); return res; }
        Dictionary<string, List<PccRelItem>> links = new Dictionary<string, List<PccRelItem>>();
        Dictionary<string, string> linkHash = new Dictionary<string, string>();
        IntPtr buf = Marshal.AllocHGlobal(1 << 16);
        int busy = 0;
        try {
            Stack<string> work = new Stack<string>(); work.Push("");
            while (work.Count > 0) {
                string dir = work.Pop();
                int err;
                PccRelItem di = new PccRelItem(); di.Rel = dir; di.IsDir = true;
                using (SafeFileHandle h = Open(Join(root, dir), READ_ATTR, 7, BACKUP | (dir.Length > 0 ? NOFOLLOW : 0), 1, out err)) {
                    if (h == null) { Bad(res, "unreadable", dir, err); continue; }
                    err = Info(h, di, buf);
                    if (err != 0) { Bad(res, "unreadable", dir, err); continue; }
                    if ((di.Attr & A_ENCRYPTED) != 0) Bad(res, "encrypted", dir, 0);
                    if ((di.Attr & A_COMPRESSED) != 0) Bad(res, "compressed", dir, 0);
                    foreach (PccRelItem s in Streams(h, di, buf, out err)) Bad(res, "dir-stream", dir + ":" + s.Stream, 0);
                    if (err != 0) Bad(res, "unreadable", dir, err);
                    // 區分大小寫的資料夾（WSL 會建立）：一般資料夾放不下只差大小寫的同名檔
                    if (GetFileInformationByHandleEx(h, 23, buf, 4) && (Marshal.ReadInt32(buf) & 1) != 0) Bad(res, "case-sensitive", dir, 0);
                }
                if (dir.Length > 0) { res.Items.Add(di); res.Dirs++; } else res.Root = di;
                FindData d;
                IntPtr f = FindFirstFileExW(Join(root, dir) + @"\*", 1, out d, 0, IntPtr.Zero, 2);
                if (f == new IntPtr(-1)) { err = Marshal.GetLastWin32Error(); if (err != 2) Bad(res, "unreadable", dir, err); continue; }
                List<string> kids = new List<string>();
                try {
                    do {
                        string name = d.Name;
                        if (name == "." || name == "..") continue;
                        string rel = dir.Length > 0 ? dir + @"\" + name : name;
                        if (rel.Length > res.LongestRel.Length) res.LongestRel = rel;
                        if ((d.Attr & (A_OFFLINE | A_RECALL_OPEN | A_RECALL_DATA)) != 0) { Bad(res, "cloud-only", rel, 0); continue; }
                        if ((d.Attr & A_REPARSE) != 0) { Bad(res, "link", rel, 0); continue; }
                        if ((d.Attr & A_DIR) != 0) {
                            if (NoWalk.HitChild(name, root + @"\" + rel)) { Bad(res, "container", rel, 0); continue; }
                            kids.Add(rel); continue;
                        }
                        if ((d.Attr & A_ENCRYPTED) != 0) { Bad(res, "encrypted", rel, 0); continue; }
                        if ((d.Attr & A_COMPRESSED) != 0) { Bad(res, "compressed", rel, 0); continue; }
                        if ((d.Attr & A_SPARSE) != 0) { Bad(res, "sparse", rel, 0); continue; }
                        PccRelItem it = new PccRelItem(); it.Rel = rel;
                        List<PccRelItem> streams;
                        using (SafeFileHandle h = Open(Join(root, rel), READ, 1, NOFOLLOW, busy < 5 ? 5 : 1, out err)) {
                            if (h == null) { if (err == 32 || err == 33) busy++; Bad(res, err == 32 || err == 33 ? "in-use" : "unreadable", rel, err); continue; }
                            err = Info(h, it, buf);
                            if (err == 0 && (it.Attr & (A_REPARSE | A_DIR)) != 0) { Bad(res, "link", rel, 0); continue; }
                            streams = err == 0 ? Streams(h, it, buf, out err) : null;
                            if (err != 0) { Bad(res, "unreadable", rel, err); continue; }
                            if (hash) {
                                string known;
                                if (it.Links > 1 && linkHash.TryGetValue(it.FileId, out known)) it.Hash = known;
                                else {
                                    try { it.Hash = read[ReadKey(it)] = Hash(h); } catch (IOException e) { Bad(res, "unreadable", rel, Marshal.GetHRForException(e) & 0xFFFF); continue; }
                                    if (it.Links > 1) linkHash[it.FileId] = it.Hash;
                                }
                                foreach (PccRelItem s in streams) s.Hash = HashPath(Join(root, rel) + ":" + s.Stream, rel + ":" + s.Stream);
                            }
                        }
                        res.Items.Add(it); res.Items.AddRange(streams); res.Files++;
                        List<PccRelItem> group = null;
                        if (it.Links > 1 && !links.TryGetValue(it.FileId, out group)) { group = new List<PccRelItem>(); links[it.FileId] = group; }
                        if (group == null || group.Count == 0) { res.Bytes += it.Size; foreach (PccRelItem s in streams) res.Bytes += s.Size; }
                        if (group != null) group.Add(it);
                    } while (FindNextFileW(f, out d));
                    err = Marshal.GetLastWin32Error();
                    if (err != 18) Bad(res, "unreadable", dir, err);
                } finally { FindClose(f); }
                // 反過來放，走訪順序才會和列舉順序相同
                for (int i = kids.Count - 1; i >= 0; i--) work.Push(kids[i]);
            }
            // 硬連結的另一個名稱在資料夾外面：搬走後兩邊不再是同一個檔案，也不會真的釋放空間
            foreach (List<PccRelItem> g in links.Values) if (g.Count != g[0].Links) Bad(res, "hardlink-outside", g[0].Rel, 0);
            return res;
        } finally { Marshal.FreeHGlobal(buf); }
    }
    static void Bad(PccRelList res, string kind, string rel, int code) { PccRelProblem p = new PccRelProblem(); p.Kind = kind; p.Rel = rel; p.Code = code; res.Problems.Add(p); }

    // 檔案或資料夾上的替代資料流（不含檔案本身的內容）
    static List<PccRelItem> Streams(SafeFileHandle h, PccRelItem owner, IntPtr buf, out int err) {
        List<PccRelItem> list = new List<PccRelItem>(); err = 0;
        if (!GetFileInformationByHandleEx(h, 7, buf, 1 << 16)) {
            int e = Marshal.GetLastWin32Error();
            if (e != 38) err = e;   // 38：沒有任何資料流（一般資料夾）
            return list;
        }
        int at = 0;
        while (true) {
            int next = Marshal.ReadInt32(buf, at), len = Marshal.ReadInt32(buf, at + 4);
            string name = Marshal.PtrToStringUni(new IntPtr(buf.ToInt64() + at + 24), len / 2);
            if (name != "::$DATA") {
                PccRelItem s = new PccRelItem(); s.Rel = owner.Rel; s.Stream = name.TrimStart(':'); s.Size = Marshal.ReadInt64(buf, at + 8);
                s.Written = owner.Written; s.Changed = owner.Changed; s.Attr = owner.Attr; list.Add(s);
            }
            if (next == 0) return list;
            at += next;
        }
    }

    // 把 list（List(src, false) 的結果）從 src 複製到還不存在的 dst，並把來源的 SHA256 填進 list。
    // 每個檔案從開啟、複製到算完雜湊都不允許別人寫入；和 list 不同時丟出 changed。
    // Created：這個程序最後一次成功建立的新位置（dst 早就存在時 Copy 會失敗，那個資料夾不是我們的，不能清）
    public static string Created = "";
    public static void Copy(PccRelList list, string src, string dst) {
        if (list.Problems.Count > 0) throw new PccRelException(list.Problems[0].Kind, list.Problems[0].Rel, list.Problems[0].Code);
        if (!CreateDirectoryW(Long(dst), IntPtr.Zero)) throw new PccRelException("create", dst, Marshal.GetLastWin32Error());
        Created = dst;
        Dacl(Long(src), Long(dst), "", true);
        Dictionary<string, PccRelItem> first = new Dictionary<string, PccRelItem>();
        IntPtr buf = Marshal.AllocHGlobal(64);
        try {
            foreach (PccRelItem it in list.Items) {
                string s = Join(src, it.Rel), d = Join(dst, it.Rel);
                if (it.IsDir) {
                    if (!CreateDirectoryW(d, IntPtr.Zero)) throw new PccRelException("create", it.Rel, Marshal.GetLastWin32Error());
                    Dacl(s, d, it.Rel, false);
                    continue;
                }
                if (it.Stream.Length > 0) { it.Hash = HashPath(s + ":" + it.Stream, it.Rel + ":" + it.Stream); continue; }
                int err;
                using (SafeFileHandle h = Open(s, READ, 1, NOFOLLOW, 10, out err)) {
                    if (h == null) throw new PccRelException(err == 32 || err == 33 ? "in-use" : (err == 2 || err == 3 ? "changed" : "unreadable"), it.Rel, err);
                    PccRelItem now = new PccRelItem();
                    err = Info(h, now, buf);
                    if (err != 0) throw new PccRelException("unreadable", it.Rel, err);
                    if (now.Size != it.Size || now.Written != it.Written || now.FileId != it.FileId) throw new PccRelException("changed", it.Rel, 0);
                    PccRelItem f;
                    if (it.Links > 1 && first.TryGetValue(it.FileId, out f)) {
                        if (!CreateHardLinkW(d, Join(dst, f.Rel), IntPtr.Zero)) throw new PccRelException("create", it.Rel, Marshal.GetLastWin32Error());
                        it.Hash = f.Hash;
                        continue;
                    }
                    if (!CopyFileExW(s, d, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 1)) throw new PccRelException("copy", it.Rel, Marshal.GetLastWin32Error());
                    try { it.Hash = read[ReadKey(now)] = Hash(h); } catch (IOException e) { throw new PccRelException("unreadable", it.Rel, Marshal.GetHRForException(e) & 0xFFFF); }
                    if (it.Links > 1) first[it.FileId] = it;
                }
                SetFileAttributesW(d, 0x80);
                using (SafeFileHandle h = Open(d, WRITE | WRITE_ATTR | READ_ATTR, 1, NOFOLLOW, 25, out err)) {
                    if (h == null) throw new PccRelException("copy", it.Rel, err);
                    // 把內容寫到磁碟（不等磁碟快取，最後寫紀錄檔時會一起同步）；ReFS 不支援這個旗標時用一般的 flush
                    IoStatus io;
                    if (NtFlushBuffersFileEx(h, 2, IntPtr.Zero, 0, out io) != 0 && !FlushFileBuffers(h)) throw new PccRelException("copy", it.Rel, Marshal.GetLastWin32Error());
                    SetBasic(h, it, "copy");
                }
                Dacl(s, d, it.Rel, false);
            }
            // 資料夾的時間與屬性最後才設，放進檔案時才不會又被改掉
            for (int i = list.Items.Count - 1; i >= -1; i--) {
                PccRelItem it = i < 0 ? list.Root : list.Items[i];
                if (!it.IsDir) continue;
                int err;
                using (SafeFileHandle h = Open(Join(dst, it.Rel), WRITE_ATTR | READ_ATTR, 7, BACKUP | NOFOLLOW, 10, out err)) {
                    if (h == null) throw new PccRelException("copy", it.Rel, err);
                    SetBasic(h, it, "copy");
                }
            }
        } finally { Marshal.FreeHGlobal(buf); }
    }
    static void SetBasic(SafeFileHandle h, PccRelItem it, string kind) {
        BasicInfo b = new BasicInfo(); b.Created = it.Created; b.Written = it.Written;
        b.Attr = it.Attr & A_KEEP; if (b.Attr == 0) b.Attr = 0x80;
        if (!SetFileInformationByHandle(h, 0, ref b, 40)) throw new PccRelException(kind, it.Rel, Marshal.GetLastWin32Error());
    }

    // ---- 存取權限 ----
    // 新位置（例如 D:\）繼承來的權限通常比使用者資料夾寬，照預設會讓同一台電腦的其他帳號讀得到。
    // 比對兩邊實際的 ACE（不看是不是繼承來的），不同就把來源的 DACL 套過去；根目錄改成不再繼承，之後底下的新檔案也沿用。
    static byte[] ReadDacl(string p, string rel) {
        int need; GetFileSecurityW(p, 4, null, 0, out need);
        int err = Marshal.GetLastWin32Error();
        if (need == 0) throw new PccRelException("acl", rel, err);
        byte[] sd = new byte[need];
        if (!GetFileSecurityW(p, 4, sd, sd.Length, out need)) throw new PccRelException("acl", rel, Marshal.GetLastWin32Error());
        return sd;
    }
    static string Aces(byte[] sd, bool clear) {
        // 傳回去掉「繼承而來」旗標後的 ACE；clear 時直接改 sd
        int at = BitConverter.ToInt32(sd, 16);
        if ((BitConverter.ToUInt16(sd, 2) & 4) == 0 || at == 0) return "none";
        int count = BitConverter.ToUInt16(sd, at + 4), p = at + 8;
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < count; i++) {
            int len = BitConverter.ToUInt16(sd, p + 2);
            byte flags = (byte)(sd[p + 1] & ~0x10);
            if (clear) sd[p + 1] = flags;
            sb.Append(sd[p].ToString("x2")).Append(flags.ToString("x2")).Append(BitConverter.ToString(sd, p + 4, len - 4)).Append(';');
            p += len;
        }
        return sb.ToString();
    }
    static void Dacl(string from, string to, string rel, bool root) {
        byte[] a = ReadDacl(from, rel);
        string want = Aces(a, false);
        if (want == Aces(ReadDacl(to, rel), false)) return;
        if (want == "none") throw new PccRelException("acl", rel, 0);
        uint what = 4;
        if (root) {
            Aces(a, true);
            ushort c = (ushort)((BitConverter.ToUInt16(a, 2) & ~0x0400) | 0x1000);
            a[2] = (byte)c; a[3] = (byte)(c >> 8);
            what |= 0x80000000;
        }
        if (!SetFileSecurityW(to, what, a)) throw new PccRelException("acl", rel, Marshal.GetLastWin32Error());
        if (want != Aces(ReadDacl(to, rel), false)) throw new PccRelException("acl", rel, 0);
    }

    // ---- 核對 ----
    // mode "copy"：got 是新位置 List(…, true) 的結果，逐項比對大小、時間、屬性、雜湊與硬連結的對應。
    // mode "same"：got 是原本那份再列一次的結果，確認複製之後沒有變動；只有 NTFS 變更時間不同時，再算一次雜湊確認。
    // mode "light"：只比大小、時間與屬性（經由連結讀取時用）。回傳不同的地方（空的表示相同）。
    public static List<string> Compare(PccRelList want, PccRelList got, string gotRoot, string mode) {
        List<string> diff = new List<string>();
        foreach (PccRelProblem p in got.Problems) diff.Add(p.Kind + ": " + p.Rel);
        Dictionary<string, PccRelItem> g = new Dictionary<string, PccRelItem>(StringComparer.Ordinal);
        foreach (PccRelItem i in got.Items) g[i.Key] = i;
        Dictionary<string, string> ids = new Dictionary<string, string>();
        foreach (PccRelItem w in want.Items) {
            string name = w.Stream.Length > 0 ? w.Rel + ":" + w.Stream : w.Rel;
            PccRelItem x;
            if (!g.TryGetValue(w.Key, out x)) { diff.Add("missing: " + name); continue; }
            g.Remove(w.Key);
            if (x.IsDir != w.IsDir) { diff.Add("type: " + name); continue; }
            if ((x.Attr & A_KEEP) != (w.Attr & A_KEEP)) { diff.Add("attributes: " + name); continue; }
            if (w.IsDir) continue;
            if (x.Size != w.Size) { diff.Add("size: " + name); continue; }
            if (x.Written != w.Written) { diff.Add("time: " + name); continue; }
            if (mode == "copy" && (w.Hash.Length != 64 || x.Hash != w.Hash)) { diff.Add("hash: " + name); continue; }
            if (mode == "same" && x.Changed != w.Changed && (w.Hash.Length != 64 || HashPath(Join(gotRoot, w.Rel) + (w.Stream.Length > 0 ? ":" + w.Stream : ""), name) != w.Hash)) { diff.Add("hash: " + name); continue; }
            if (w.Stream.Length == 0) {
                if (x.Links != w.Links) { diff.Add("hard links: " + name); continue; }
                string id;
                if (w.Links > 1) { if (!ids.TryGetValue(w.FileId, out id)) ids[w.FileId] = x.FileId; else if (id != x.FileId) diff.Add("hard links: " + name); }
            }
        }
        foreach (PccRelItem i in g.Values) diff.Add("extra: " + (i.Stream.Length > 0 ? i.Rel + ":" + i.Stream : i.Rel));
        return diff;
    }

    // ---- 移除 ----
    static bool At(SafeFileHandle h, string p) {
        // 開到的檔案實際上就在 p：沿途有任何連結、subst 或掛載點時，實際位置會不同
        StringBuilder sb = new StringBuilder(32768);
        uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
        return n > 0 && n < sb.Capacity && String.Equals(sb.ToString(), p, StringComparison.OrdinalIgnoreCase);
    }
    static bool RealDir(string p) {
        int err; HandleInfo hi;
        using (SafeFileHandle h = Open(p, READ_ATTR, 7, BACKUP | NOFOLLOW, 5, out err))
            return h != null && GetFileInformationByHandle(h, out hi) && (hi.Attr & A_DIR) != 0 && (hi.Attr & A_REPARSE) == 0 && At(h, p);
    }
    // a 沒有 b 以外的資料。partial 是 false：內容完全相同。
    // partial 是 true：a 是 b 沒寫完的複本，也就是不比 b 長，而且每個位元組不是和 b 相同，就是還沒寫入的 0
    static bool Covered(SafeFileHandle a, PccRelItem ai, SafeFileHandle b, PccRelItem bi, bool partial) {
        if (partial ? ai.Size > bi.Size : ai.Size != bi.Size) return false;
        string ha = null, hb = null;
        bool known = ai.Stream.Length == 0 && read.TryGetValue(ReadKey(ai), out ha) && read.TryGetValue(ReadKey(bi), out hb);
        if (known && ha == hb) return true;
        if (!partial) {
            if (ai.Stream.Length > 0) return Hash(a) == Hash(b);
            if (!read.TryGetValue(ReadKey(ai), out ha)) ha = read[ReadKey(ai)] = Hash(a);
            if (!read.TryGetValue(ReadKey(bi), out hb)) hb = read[ReadKey(bi)] = Hash(b);
            return ha == hb;
        }
        byte[] x = new byte[1 << 20], y = new byte[1 << 20]; int n;
        while ((n = Fill(a, x)) > 0) {
            if (Fill(b, y) < n) return false;
            for (int i = 0; i < n; i++) if (x[i] != y[i] && x[i] != 0) return false;
        }
        return true;
    }
    // 移除 root\rel 這個檔案；test 時只檢查。可以移除（或已經不在）時回傳 null，否則回傳留著的原因。
    // 從確認到刪除都開著兩邊的檔案、不允許別人寫入，刪的是確認過的那個檔案，不是重新用路徑找到的
    static string Drop(string root, string keep, PccRelItem it, bool partial, bool test, IntPtr buf, out int code) {
        string pa = Join(root, it.Rel), pb = Join(keep, it.Rel);
        bool ro = (it.Attr & A_RO) != 0; int e;
        using (SafeFileHandle a = Open(pa, READ | (test ? 0 : DELETE | (ro ? WRITE_ATTR : 0)), 1, NOFOLLOW, 10, out code)) {
            if (a == null) { if (code == 2) return null; return code == 32 || code == 33 ? "in-use" : "not-removed"; }
            PccRelItem ai = new PccRelItem(), bi = new PccRelItem(); ai.Rel = bi.Rel = it.Rel;
            if ((code = Info(a, ai, buf)) != 0) return "unreadable";
            using (SafeFileHandle b = Open(pb, READ, 1, NOFOLLOW, 5, out code)) {
                if (b == null) {
                    if (code == 2 || code == 3) { code = 0; return "no-copy"; }
                    // 兩邊是同一個檔案時也會開不起來：分開說明
                    using (SafeFileHandle c = Open(pb, READ_ATTR, 7, NOFOLLOW, 1, out e))
                        if (c != null && Info(c, bi, buf) == 0 && bi.Volume == ai.Volume && bi.FileId == ai.FileId) { code = 0; return "same-file"; }
                    return "copy-unreadable";
                }
                if ((code = Info(b, bi, buf)) != 0) return "copy-unreadable";
                if (((ai.Attr | bi.Attr) & (A_DIR | A_REPARSE)) != 0) return "no-copy";
                if (ai.Volume == bi.Volume && ai.FileId == bi.FileId) return "same-file";
                if (!At(a, pa) || !At(b, pb)) return "through-link";
                List<PccRelItem> sa = Streams(a, ai, buf, out code); if (code != 0) return "unreadable";
                List<PccRelItem> sb = Streams(b, bi, buf, out code); if (code != 0) return "copy-unreadable";
                try {
                    if (!Covered(a, ai, b, bi, partial)) return "differs";
                    foreach (PccRelItem s in sa) {
                        PccRelItem t = sb.Find(delegate(PccRelItem q) { return q.Stream == s.Stream; });
                        if (t == null) return "differs";
                        using (SafeFileHandle x = Open(pa + ":" + s.Stream, READ, 5, NOFOLLOW, 5, out code))
                        using (SafeFileHandle y = Open(pb + ":" + s.Stream, READ, 5, NOFOLLOW, 5, out e))
                            if (x == null || y == null || !Covered(x, s, y, t, partial)) return "differs";
                    }
                } catch (IOException x) { code = Marshal.GetHRForException(x) & 0xFFFF; return "unreadable"; }
                if (test) return null;
                BasicInfo bas = new BasicInfo(); bas.Attr = 0x80;
                if ((ai.Attr & A_RO) != 0 && !SetFileInformationByHandle(a, 0, ref bas, 40)) { code = Marshal.GetLastWin32Error(); return "not-removed"; }
                int yes = 1;
                if (SetFileInformationByHandle(a, 4, ref yes, 4)) { Removed += ai.Links > 1 ? 0 : (ai.Size + 4095) / 4096 * 4096; return null; }
                code = Marshal.GetLastWin32Error();
                bas.Attr = ai.Attr & A_KEEP; if (bas.Attr != 0) SetFileInformationByHandle(a, 0, ref bas, 40);
                return "not-removed";
            }
        }
    }
    // 移除 root 整棵。每個檔案都要在 keep 的同一個相對位置，當場確認有一份獨立（不是同一個檔案、沿途沒有連結）而且內容涵蓋它的檔案；
    // 資料夾也要在 keep 有對應的資料夾。確認不了的留著，連同原因回傳（空的代表整棵都移除了）。partial 見 Covered；test 時只檢查，不移除。
    // Removed：累計移除的檔案大小（4 KB 叢集），用來判斷實測的釋放量合不合理。
    public static long Removed;
    public static List<PccRelProblem> Remove(string root, string keep, bool partial, bool test) {
        PccRelList res = new PccRelList(); string k = Kind(root);
        if (k == "none") return res.Problems;
        if (k != "dir" || !RealDir(Long(root))) { Bad(res, "through-link", root, 0); return res.Problems; }
        if (!RealDir(Long(keep))) { Bad(res, "no-copy", root, 0); return res.Problems; }
        PccRelList got = List(root, false);
        // 有問題的項目（使用中、連結、讀不到等）不在 Items 裡，不會被刪。硬連結少了另一個名稱不影響這裡的判斷
        Dictionary<string, bool> odd = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
        foreach (PccRelProblem p in got.Problems) {
            if (p.Kind == "hardlink-outside" || p.Kind == "case-sensitive") continue;
            res.Problems.Add(p); odd[p.Kind == "dir-stream" ? p.Rel.Substring(0, p.Rel.IndexOf(':')) : p.Rel] = true;
        }
        IntPtr buf = Marshal.AllocHGlobal(1 << 16);
        try {
            int code;
            foreach (PccRelItem i in got.Items) {
                if (i.IsDir || i.Stream.Length > 0) continue;
                string why = Drop(root, keep, i, partial, test, buf, out code);
                if (why != null) Bad(res, why, i.Rel, code);
            }
        } finally { Marshal.FreeHGlobal(buf); }
        for (int n = got.Items.Count - 1; n >= 0; n--) {
            PccRelItem i = got.Items[n];
            if (!i.IsDir || odd.ContainsKey(i.Rel)) continue;
            if (!RealDir(Join(keep, i.Rel))) { Bad(res, "no-copy", i.Rel, 0); continue; }
            if (!test) RmDir(Join(root, i.Rel), i.Attr);
        }
        if (!test && res.Problems.Count == 0 && !RmDir(Long(root), got.Root != null ? got.Root.Attr : 0)) Bad(res, "not-removed", root, Marshal.GetLastWin32Error());
        return res.Problems;
    }
    // 清單裡有、但 roots 每一個都沒有的檔案（兩邊都已經不見，只能回報）
    public static List<string> Gone(PccRelList list, string[] roots) {
        List<string> gone = new List<string>();
        foreach (PccRelItem i in list.Items) {
            if (i.IsDir || i.Stream.Length > 0) continue;
            bool any = false;
            foreach (string r in roots) if (Kind(Join(r, i.Rel)) != "none") any = true;
            if (!any) gone.Add(i.Rel);
        }
        return gone;
    }
    static bool RmDir(string p, uint attr) {
        if ((attr & A_RO) != 0) SetFileAttributesW(p, 0x80);
        for (int n = 0; n < 10; n++) {
            if (RemoveDirectoryW(p)) return true;
            int e = Marshal.GetLastWin32Error();
            if (e == 2) return true;
            if (e != 32 && e != 5 && e != 145) return false;
            if (e == 145 && n >= 2) return false;
            System.Threading.Thread.Sleep(100);
        }
        return false;
    }

    // ---- 改名、連結 ----
    // 同一顆磁碟內改名，不覆蓋、不跨磁碟複製。裡面有任何檔案被開啟時 Windows 會拒絕。回傳 0 或 Windows 錯誤碼
    public static int Rename(string from, string to) {
        int e = 0;
        for (int i = 0; i < 10; i++) {
            if (MoveFileExW(Long(from), Long(to), 8)) return 0;
            e = Marshal.GetLastWin32Error();
            if (e != 32 && e != 5) return e;
            System.Threading.Thread.Sleep(200);
        }
        return e;
    }
    // attr：原本資料夾的屬性，連結也套用（例如隱藏的資料夾搬走後，連結一樣是隱藏的）
    public static void CreateJunction(string link, string target, uint attr) {
        if (!CreateDirectoryW(Long(link), IntPtr.Zero)) throw new PccRelException("link-create", link, Marshal.GetLastWin32Error());
        byte[] sub = Encoding.Unicode.GetBytes(@"\??\" + target), print = Encoding.Unicode.GetBytes(target);
        byte[] b = new byte[16 + sub.Length + 2 + print.Length + 2];
        BitConverter.GetBytes(0xA0000003u).CopyTo(b, 0);
        BitConverter.GetBytes((ushort)(b.Length - 8)).CopyTo(b, 4);
        BitConverter.GetBytes((ushort)sub.Length).CopyTo(b, 10);
        BitConverter.GetBytes((ushort)(sub.Length + 2)).CopyTo(b, 12);
        BitConverter.GetBytes((ushort)print.Length).CopyTo(b, 14);
        sub.CopyTo(b, 16); print.CopyTo(b, 16 + sub.Length + 2);
        int err, n;
        using (SafeFileHandle h = Open(Long(link), WRITE, 7, BACKUP | NOFOLLOW, 5, out err)) {
            if (h != null && !DeviceIoControl(h, 0x900A4, b, b.Length, null, 0, out n, IntPtr.Zero)) err = Marshal.GetLastWin32Error();
        }
        if (err != 0) { RemoveDirectoryW(Long(link)); throw new PccRelException("link-create", link, err); }
        if ((attr & A_KEEP & ~A_RO) != 0) SetFileAttributesW(Long(link), attr & A_KEEP & ~A_RO);
    }
    // junction 記錄的目標（不跟進）；不是 junction 時回傳 null
    public static string JunctionTarget(string link) {
        AttrData ad;
        if (!GetFileAttributesExW(Long(link), 0, out ad) || (ad.Attr & A_REPARSE) == 0) return null;
        int err, n; byte[] b = new byte[16384];
        using (SafeFileHandle h = Open(Long(link), READ_ATTR, 7, BACKUP | NOFOLLOW, 5, out err)) {
            if (h == null || !DeviceIoControl(h, 0x900A8, null, 0, b, b.Length, out n, IntPtr.Zero)) return null;
        }
        if (BitConverter.ToUInt32(b, 0) != 0xA0000003u) return null;
        string t = Encoding.Unicode.GetString(b, 16 + BitConverter.ToUInt16(b, 8), BitConverter.ToUInt16(b, 10));
        return (t.StartsWith(@"\??\") ? t.Substring(4) : t).TrimEnd('\\');
    }
    // 只移除連結本身：先確認它還是指向 target 的 junction。RemoveDirectory 不會碰到連結指向的內容
    public static void RemoveJunction(string link, string target) {
        if (!String.Equals(JunctionTarget(link), target, StringComparison.OrdinalIgnoreCase)) throw new PccRelException("link-changed", link, 0);
        if (!RemoveDirectoryW(Long(link))) throw new PccRelException("link-remove", link, Marshal.GetLastWin32Error());
    }
    // 檔案系統項目的種類（不跟進連結）：none、dir、link、other
    public static string Kind(string p) {
        AttrData ad;
        if (!GetFileAttributesExW(Long(p), 0, out ad)) { int e = Marshal.GetLastWin32Error(); return e == 2 || e == 3 ? "none" : "other"; }
        return (ad.Attr & A_REPARSE) != 0 ? "link" : (ad.Attr & A_DIR) != 0 ? "dir" : "other";
    }

    // 磁碟的連接方式（STORAGE_BUS_TYPE）；查不到時 -1，媒體本身是抽取式時 -2。不需要系統管理員
    public static int BusType(string letter) {
        int err, n; byte[] o = new byte[1024];
        using (SafeFileHandle h = Open(@"\\.\" + letter + ":", 0, 3, 0, 1, out err)) {
            if (h == null || !DeviceIoControl(h, 0x2D1400, new byte[12], 12, o, o.Length, out n, IntPtr.Zero) || n < 32) return -1;
        }
        return o[10] != 0 ? -2 : BitConverter.ToInt32(o, 28);
    }

    // ---- 紀錄檔 ----
    // 先寫到旁邊的暫存檔、同步到磁碟，再換上去：中途斷電時留下的是完整的舊內容或完整的新內容
    public static void SaveText(string path, string text) {
        string tmp = path + ".tmp";
        using (FileStream fs = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None)) {
            byte[] b = new UTF8Encoding(false).GetBytes(text); fs.Write(b, 0, b.Length); fs.Flush(true);
        }
        if (!MoveFileExW(Long(tmp), Long(path), 1 | 8)) throw new PccRelException("record", path, Marshal.GetLastWin32Error());
    }
    // 逐檔清單（CSV，每一欄都有雙引號；Windows 檔名不能含雙引號）
    public static void SaveList(PccRelList list, string path) {
        StringBuilder sb = new StringBuilder("\"Path\",\"Stream\",\"Type\",\"Bytes\",\"SHA256\",\"Written\",\"Created\",\"Attributes\",\"Links\",\"FileId\"\r\n");
        foreach (PccRelItem i in list.Items)
            sb.Append('"').Append(String.Join("\",\"", new string[] { i.Rel, i.Stream, i.IsDir ? "dir" : "file", i.Size.ToString(), i.Hash, i.Written.ToString(), i.Created.ToString(), i.Attr.ToString(), i.Links.ToString(), i.FileId })).Append("\"\r\n");
        SaveText(path, sb.ToString());
    }
    public static PccRelList LoadList(string path) {
        PccRelList res = new PccRelList(); bool head = true;
        foreach (string line in File.ReadLines(path, Encoding.UTF8)) {
            if (head) { head = false; continue; }
            if (line.Length == 0) continue;
            string[] c = line.Substring(1, line.Length - 2).Split(new string[] { "\",\"" }, StringSplitOptions.None);
            // 清單只會放相對路徑：含 .. 或磁碟代號的內容不是這裡寫出來的
            if (c.Length != 10 || c[0].Length == 0 || c[0][0] == '\\' || c[0].IndexOf(':') >= 0 || Array.IndexOf(c[0].Split('\\'), "..") >= 0) throw new PccRelException("record", path, 0);
            PccRelItem i = new PccRelItem(); i.Rel = c[0]; i.Stream = c[1]; i.IsDir = c[2] == "dir"; i.Size = Int64.Parse(c[3]); i.Hash = c[4];
            i.Written = Int64.Parse(c[5]); i.Created = Int64.Parse(c[6]); i.Attr = UInt32.Parse(c[7]); i.Links = UInt32.Parse(c[8]); i.FileId = c[9];
            res.Items.Add(i);
            if (i.IsDir) res.Dirs++; else if (i.Stream.Length == 0) res.Files++;
        }
        return res;
    }
}
'@.Replace('/*PCC_NOWALK*/', $script:PccNoWalkCs))
}

function Format-PccRelProblem([string]$Kind, [string]$Rel, [int]$Code = 0) {
    # 把 C# 回報的問題種類轉成說明
    $why = switch -CaseSensitive ($Kind) {
        'link' { Msg '裡面有 junction、符號連結或其他重新解析點（含 WSL 建立的連結），搬走後可能指到錯的地方' 'contains a junction, symbolic link or other reparse point (including links made by WSL) that could point to the wrong place after the move' }
        'cloud-only' { Msg '內容只在雲端，本機沒有' 'its content is only in the cloud, not on this PC' }
        'encrypted' { Msg 'EFS 加密的項目，搬到別的磁碟可能解不開或變成沒有加密' 'EFS-encrypted; on another drive it may become unreadable or lose its encryption' }
        'compressed' { Msg 'NTFS 壓縮的項目，搬過去會變大' 'NTFS-compressed; it would grow when moved' }
        'sparse' { Msg '稀疏檔（常見於虛擬磁碟），複製後會占滿名目大小' 'a sparse file (often a virtual disk); a copy would take up its full nominal size' }
        'dir-stream' { Msg '資料夾上有替代資料流，複製不會保留' 'a folder with an alternate data stream, which the copy would not keep' }
        'case-sensitive' { Msg '區分大小寫的資料夾（WSL 建立），新位置不會保留這個設定' 'a case-sensitive folder (made by WSL); the new location would not keep that setting' }
        'hardlink-outside' { Msg '硬連結的另一個名稱在這個資料夾外面，搬走不會釋放空間，兩邊也不再是同一個檔案' 'a hard link whose other name is outside this folder; moving it frees no space and the two would stop being the same file' }
        'in-use' { Msg '正被其他程式使用' 'in use by another program' }
        'unreadable' { Msg '讀不到' 'cannot be read' }
        'changed' { Msg '複製期間內容有變動' 'changed while being copied' }
        'acl' { Msg '存取權限無法套用到新位置' 'its access permissions could not be applied at the new location' }
        'create' { Msg '無法建立（可能已存在或沒有權限）' 'could not be created (it may already exist, or access is denied)' }
        'copy' { Msg '複製失敗' 'could not be copied' }
        'link-create' { Msg '無法建立連結（junction）' 'the junction could not be created' }
        'link-remove' { Msg '無法移除連結（junction）' 'the junction could not be removed' }
        'link-changed' { Msg '這個連結已經不是指向搬移後的位置' 'this link no longer points to the moved folder' }
        'container' { Msg 'Windows 沙箱／容器的資料（...\Microsoft\Windows\Containers），列舉它會讓 Windows 的 wcifs.sys 洩漏核心記憶體，所以不進入也不搬' 'Windows Sandbox / container data (...\Microsoft\Windows\Containers); listing it makes the Windows driver wcifs.sys leak kernel memory, so it is neither entered nor moved' }
        'no-copy' { Msg '另一邊沒有這個項目' 'the other side does not have it' }
        'differs' { Msg '和另一邊的內容不同' 'its content differs from the other side' }
        'same-file' { Msg '兩邊其實是同一個檔案，不是獨立的複本' 'both sides are the same file, not separate copies' }
        'through-link' { Msg '路徑經過連結，沒辦法確認另一邊是獨立的複本' 'the path goes through a link, so the other side cannot be confirmed as a separate copy' }
        'copy-unreadable' { Msg '另一邊的檔案讀不到或正在使用，無法確認' 'the file on the other side cannot be read or is in use, so it cannot be confirmed' }
        'not-removed' { Msg '無法移除' 'could not be removed' }
        'record' { Msg '搬移紀錄檔寫不進去或內容不正確' 'the move record could not be written or is not valid' }
        default { $Kind }
    }
    if ($Code) { $why += " (Windows $Code)" }
    if ($Rel) { Msg "${Rel}：$why" "${Rel}: $why" } else { $why }
}
function Get-PccRelError($ErrorRecord) {
    # 例外轉成說明；C# 丟出的例外在 PowerShell 裡會被多包一層
    $e = $ErrorRecord.Exception
    while ($e) { if ($e.GetType().Name -eq 'PccRelException') { return (Format-PccRelProblem $e.Kind $e.Rel $e.Code) }; $e = $e.InnerException }
    $ErrorRecord.Exception.GetBaseException().Message
}
function Get-PccRelProblemText($List, [int]$Max = 10) {
    # 不能搬的項目：最多列出幾個，其餘只寫數量
    @($List.Problems | Select-Object -First $Max | ForEach-Object { '  ' + (Format-PccRelProblem $_.Kind $_.Rel $_.Code) })
    if ($List.Problems.Count -gt $Max) { Msg "  …另外還有 $($List.Problems.Count - $Max) 個" "  ... and $($List.Problems.Count - $Max) more" }
}

function Get-PccRelocateTestRoot {
    # 只給 tests\run-tests.ps1 用：測試環境不一定有第二顆磁碟，設定 PCC_TEST_RELOCATE_ROOT 可以在同一顆磁碟上測試搬移。
    # 只接受真正的暫存資料夾底下名稱是 pcc-test-* 的資料夾，而且來源與目的地都必須在它裡面才有作用，
    # 所以環境變數就算被誤設，也不影響使用者的資料夾；桌面版執行腳本前會移除這個變數。有作用時輸出與紀錄都會標示。
    if (-not $env:PCC_TEST_RELOCATE_ROOT) { return $null }
    $r = Get-PccFinalPath $env:PCC_TEST_RELOCATE_ROOT
    $tmp = Get-PccFinalPath ([System.IO.Path]::GetTempPath())
    if ($r -and $tmp -and (Split-Path $r -Leaf) -like 'pcc-test-*' -and ((Split-Path $r -Parent) -eq $tmp)) { return $r }
    return $null
}
function Invoke-PccRelocateTestStop($Rec, [string]$At) {
    # 只對測試模式建立的紀錄、而且在上面的測試資料夾裡有效：走到指定的步驟就直接結束程序，模擬當機或斷電
    if ($Rec.testMode -and $env:PCC_TEST_RELOCATE_STOP -and $env:PCC_TEST_RELOCATE_STOP -eq $At -and (Get-PccRelocateTestRoot)) { [Environment]::Exit(9) }
}

# ---- 同時只能有一個搬移或還原 ----
# 用具名的 Mutex：程序結束（包括當掉、被強制結束、關機）時 Windows 會自動放開，不會留下需要手動清除的鎖。
# 只試跑也要拿：試跑會開啟檔案檢查，不能干擾正在進行的搬移，看到的也會是搬到一半的狀態。
function Get-PccRelocateLockName {
    $t = Get-PccRelocateTestRoot
    "Global\PcCleanup-Relocate-$([System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value)$(if ($t) { '-' + (Split-Path $t -Leaf) })"
}
function Enter-PccRelocateLock {
    $got = $false; $m = $null
    try {
        $m = New-Object System.Threading.Mutex($false, (Get-PccRelocateLockName))
        # 上一個程序沒有正常結束時會丟出 AbandonedMutexException，這時鎖已經是我們的
        try { $got = $m.WaitOne(0) } catch { if ($_.Exception.GetBaseException() -is [System.Threading.AbandonedMutexException]) { $got = $true } else { throw } }
    } catch { $got = $false }
    if (-not $got) {
        if ($m) { $m.Dispose() }
        throw (Msg '另一個搬移或還原正在執行，什麼都沒有改動。請等它結束再試（App 或 agent 顯示逾時的時候，它可能還在背景執行）；程式當掉的話不必處理，重新執行即可。' 'Another move or undo is running; nothing was changed. Wait for it to finish and try again (it may still be running in the background after an app or agent reported a timeout). Nothing needs to be cleared after a crash; just run it again.')
    }
    $script:PccRelocateLock = $m
}
function Exit-PccRelocateLock {
    if ($script:PccRelocateLock) { try { $script:PccRelocateLock.ReleaseMutex() } catch { }; $script:PccRelocateLock.Dispose(); $script:PccRelocateLock = $null }
}
function Test-PccRelocateRunning {
    # 有沒有搬移或還原正在執行（只看，不拿鎖）
    $m = $null
    try { if ([System.Threading.Mutex]::TryOpenExisting((Get-PccRelocateLockName), [ref]$m)) { $m.Dispose(); return $true } } catch { return $true }
    return $false
}

function Get-PccSyncRoots {
    # 雲端同步程式向 Windows 登記的資料夾（OneDrive、iCloud、Dropbox 等），加上 OneDrive 的環境變數
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($v in $env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial) { if ($v) { $list.Add($v) } }
    foreach ($k in @(Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\SyncRootManager' -ErrorAction SilentlyContinue)) {
        $u = Get-Item -LiteralPath "$($k.PSPath)\UserSyncRoots" -ErrorAction SilentlyContinue
        if ($u) { foreach ($n in $u.GetValueNames()) { $x = "$($u.GetValue($n))"; if ($x -match '^[A-Za-z]:\\.') { $list.Add($x.TrimEnd('\')) } } }
    }
    @($list | Select-Object -Unique)
}
$script:PccCloudNames = '^(OneDrive( - .+)?|Dropbox( \(.+\))?|Google ?Drive|My Drive|iCloudDrive|iCloud ?Photos|Box( Sync)?|Nextcloud|ownCloud|MEGA(sync)?|pCloud ?Drive|SynologyDrive|Proton Drive|Creative Cloud Files.*)$'
function Get-PccCloudReason([string]$P) {
    foreach ($s in Get-PccSyncRoots) { if ((Test-PccUnder $P $s) -or (Test-PccUnder $s $P)) { return (Msg "雲端同步資料夾（$s）：同步程式不一定支援連結，請在同步程式的設定裡改位置" "a cloud-sync folder ($s): sync apps may not support links; change the location in the sync app instead") } }
    foreach ($seg in $P.Split('\')) { if ($seg -match $script:PccCloudNames) { return (Msg "看起來是雲端同步資料夾（$seg），請在同步程式的設定裡改位置" "looks like a cloud-sync folder ($seg); change the location in the sync app instead") } }
    return $null
}

function Get-PccRelocateSourceReason([string]$P) {
    # 這個位置不適合搬移的原因；可以搬時回傳 $null。只看位置，不看內容。P 是完整路徑。
    # 採白名單：只接受自己使用者資料夾底下的資料夾。Windows、Program Files、ProgramData、其他帳號與 C:\ 底下的其他資料夾
    # 可能有服務、更新程式或別的帳號在用，權限也不同，一律不搬。
    if (Test-PccNoWalkPath $P) { return (Format-PccRelProblem 'container') }
    $profileDir = Get-PccResolved $env:USERPROFILE
    # 先用既有規則（磁碟根目錄、整個使用者資料夾、系統與程式資料夾、.ssh、.gnupg、PCCleanup），原因比較具體
    $r = Get-PccUnsafeReason $P 'Recycle'
    if ($r) { return $r }
    if (-not (Test-PccUnder $P $profileDir)) { return (Msg "不在使用者資料夾（$profileDir）底下；其他位置可能有系統、服務或其他帳號在使用" "not inside the user folder ($profileDir); other places may be used by the system, services or other accounts") }
    # AppData 整個不搬：Microsoft Store 程式、低權限（LocalLow）與更新程式會檢查或重建自己的資料夾，常見的大項目是可以清理的快取，或有官方設定可以改位置
    if (Test-PccUnder $P (Join-Path $profileDir 'AppData')) { return (Msg '應用程式資料夾（AppData）：程式更新或沙箱可能因連結而失敗；快取請用清理功能，或用程式自己的設定改位置' 'an application data folder (AppData): app updates and sandboxes can fail on links; clean caches instead, or change the location in the app itself') }
    foreach ($n in '.aws', '.azure', '.kube', '.docker', '.password-store') { if (Test-PccUnder $P (Join-Path $profileDir $n)) { return (Msg "存放登入憑證的資料夾（$n）" "a folder that stores credentials ($n)") } }
    if ($P -match '\.pcc-(old|restoring)-[0-9a-f]{8}(\\|$)') { return (Msg '先前搬移留下的暫存資料夾，請用 relocate-undo.ps1 或 relocate-apply.ps1 -Record 處理' 'a temporary folder left by an earlier move; use relocate-undo.ps1 or relocate-apply.ps1 -Record') }
    $r = Get-PccCloudReason $P
    if ($r) { return $r }
    $known = @(Get-PccKnownUserFolders) + @('Desktop', 'Documents', 'Pictures', 'Videos', 'Music', 'Favorites', 'Contacts', 'Links', 'Searches', 'Saved Games', '3D Objects' | ForEach-Object { Join-Path $profileDir $_ })
    foreach ($k in $known) { if (Test-PccUnder (Get-PccResolved $k) $P) { return (Msg "Windows 的個人資料夾（$k）本身或它的上層；請用「內容 > 位置」改到其他磁碟。它底下的子資料夾可以搬" "a Windows personal folder ($k) or one of its parents; use Properties > Location to put it on another drive. Subfolders inside it can be moved") } }
    return $null
}

function Get-PccRelocateDestReason([string]$P) {
    # 這個位置不能當目的地（也不能當成「搬過去的那份」來還原或清除）的原因；可以時回傳 $null。只看位置，不看內容。
    if (Test-PccNoWalkPath $P) { return (Format-PccRelProblem 'container') }
    $r = Get-PccUnsafeReason $P 'Recycle'
    if (-not $r) { $r = Get-PccCloudReason $P }
    if ($r) { return $r }
    if ($P -match '\\(\$Recycle\.Bin|System Volume Information|WindowsApps)(\\|$)') { return (Msg '系統管理的資料夾' 'a folder managed by the system') }
    # 來源一定在使用者資料夾底下，目的地在另一顆磁碟，所以目的地不會在使用者資料夾裡
    if (Test-PccUnder $P (Get-PccResolved $env:USERPROFILE)) { return (Msg '在使用者資料夾裡面' 'inside the user folder') }
    foreach ($k in Get-PccKnownUserFolders) { if (Test-PccUnder (Get-PccResolved $k) $P) { return (Msg "Windows 的個人資料夾（$k）本身或它的上層" "a Windows personal folder ($k) or one of its parents") } }
    return $null
}

function Resolve-PccRelocatePath([string]$Path) {
    # 把呼叫端給的路徑變成完整路徑，並確認在本機固定磁碟上、路徑上（不含最後一段）沒有連結、subst 或短檔名。不合格時丟出例外。
    $p = ConvertTo-PccArgPath $Path
    $why = Get-PccUnsafePathReason $p
    if ($why) { throw (Msg "這個路徑不能使用：$Path（$why）" "This path cannot be used: $Path ($why)") }
    $full = (ConvertTo-PccLexicalFullPath $p).TrimEnd('\')
    $parent = Split-Path $full -Parent
    if ($parent) {
        # 往上找到存在的那一層來比對
        while ($parent -and -not [System.IO.Directory]::Exists($parent)) { $parent = Split-Path $parent -Parent }
        $final = Get-PccFinalPath $parent
        if (-not $final -or $final -ne $parent.TrimEnd('\')) { throw (Msg "這個路徑不能使用：$Path（路徑上有連結、subst 磁碟或短檔名，請改用實際位置 $final）" "This path cannot be used: $Path (it goes through a link, a subst drive or a short name; use the real location $final)") }
    }
    $full
}
function Get-PccVolumeId([string]$Path) {
    $g = Get-PccFinalPath $Path -VolumeGuid
    if ($g -match '\{[0-9a-fA-F-]+\}') { $Matches[0].ToLowerInvariant() } else { $null }
}
function Get-PccRelocateDriveReason([string]$Letter, [switch]$AllowExternal) {
    # 這顆磁碟不適合當目的地的原因；可以時回傳 $null
    Initialize-PccRelocate
    $why = Get-PccDriveProblem $Letter
    if ($why) { return (Msg "不是本機固定磁碟（$why）" "not a fixed local drive ($why)") }
    $d = New-Object System.IO.DriveInfo $Letter
    if (-not $d.IsReady) { return (Msg '磁碟還沒準備好' 'the drive is not ready') }
    if ($d.DriveFormat -notin 'NTFS', 'ReFS') { return (Msg "檔案系統是 $($d.DriveFormat)，不能保留權限；需要 NTFS 或 ReFS" "its file system is $($d.DriveFormat), which cannot keep permissions; NTFS or ReFS is needed") }
    if (-not $AllowExternal) {
        # USB 外接硬碟在 Windows 也算「固定磁碟」，要看連接方式。拔掉（或 VHD 卸載）之後原位置的連結會失效
        $bus = [PccRelocate]::BusType($Letter)
        if ($bus -in -2, 4, 7, 9, 12, 13, 15, 20) { return (Msg '外接、記憶卡、網路或掛載的虛擬磁碟：中斷連接後原位置的連結會失效' 'an external, memory card, network or mounted virtual disk: the link at the original location breaks when it is disconnected') }
        if ($bus -le 0) { return (Msg '無法確認是不是外接磁碟' 'cannot tell whether it is an external drive') }
    }
    return $null
}
function Get-PccRelocateReserve([int64]$DriveSize) {
    # 搬完後目的磁碟至少要留的空間：容量的 5%，最少 2 GB、最多 20 GB
    [int64][math]::Max(2GB, [math]::Min(20GB, $DriveSize * 0.05))
}
function Get-PccRelocateSpaceReason([int64]$Need, [int64]$Free, [int64]$Size) {
    $keep = Get-PccRelocateReserve $Size
    if ($Free - $Need -ge $keep) { return $null }
    Msg "空間不足：需要 $(Format-PccSize $Need)，可用 $(Format-PccSize $Free)，而且搬完後至少要留 $(Format-PccSize $keep)" "not enough space: $(Format-PccSize $Need) needed, $(Format-PccSize $Free) free, and at least $(Format-PccSize $keep) must remain afterwards"
}
function Get-PccRelocateNeed($List) {
    # 需要的空間：內容大小，加上每個檔案與資料夾最多多占一個 4 KB 叢集
    [int64]($List.Bytes + 4096 * ($List.Files + $List.Dirs + 1))
}

function Get-PccRelocateUsers {
    # 看起來正在使用這個資料夾的程式：執行檔在裡面、命令列提到它、或名稱在 Names 裡。只回傳名稱與 PID，不回傳命令列（可能含機密）。
    # 執行這支腳本的程序與它的上層（agent、終端機）命令列本來就會提到這個路徑，所以不看它們的命令列。
    # 工作目錄看不到，最後一關是改名：資料夾裡有任何檔案或目前目錄被開著時，Windows 會拒絕改名。
    param([string[]]$Paths, [string[]]$Names = @())
    $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, ExecutablePath, CommandLine -ErrorAction SilentlyContinue)
    $byId = @{}; foreach ($p in $all) { $byId[[int]$p.ProcessId] = $p }
    $mine = @{}; $id = $PID
    while ($id -and $byId.ContainsKey([int]$id) -and -not $mine.ContainsKey([int]$id)) { $mine[[int]$id] = $true; $id = $byId[[int]$id].ParentProcessId }
    $want = @($Names | Where-Object { $_ } | ForEach-Object { ($_ -replace '\.exe$', '') + '.exe' })
    $hits = foreach ($p in $all) {
        if ([int]$p.ProcessId -eq $PID) { continue }
        $hit = $want -contains $p.Name
        foreach ($d in $Paths) {
            if ($p.ExecutablePath -and (Test-PccUnder $p.ExecutablePath $d)) { $hit = $true }
            if (-not $hit -and $p.CommandLine -and -not $mine.ContainsKey([int]$p.ProcessId)) {
                $at = $p.CommandLine.Replace('/', '\').IndexOf($d, [StringComparison]::OrdinalIgnoreCase)
                # 後面接著其他字元（C:\a 對 C:\ab）不算
                if ($at -ge 0) { $next = $p.CommandLine.Substring($at + $d.Length); if ($next -notmatch '^[\w.-]') { $hit = $true } }
            }
        }
        if ($hit) { "$($p.Name -replace '\.exe$', '') (PID $($p.ProcessId))" }
    }
    @($hits | Select-Object -Unique)
}

function Get-PccRelocateCatalog {
    # 常見的大資料夾：搬走後經由連結仍能使用。Procs 是搬移前要關閉的程式；Official 是工具自己提供、應該優先採用的改位置方式。
    @(
        @{ Rel = '.cargo'; Name = 'Cargo'; Procs = @('cargo', 'rustc', 'rust-analyzer', 'rustup'); Official = (Msg '環境變數 CARGO_HOME；編譯產物用 CARGO_TARGET_DIR' 'the CARGO_HOME environment variable; CARGO_TARGET_DIR for build output') }
        @{ Rel = '.rustup'; Name = 'rustup'; Procs = @('cargo', 'rustc', 'rust-analyzer', 'rustup'); Official = (Msg '環境變數 RUSTUP_HOME' 'the RUSTUP_HOME environment variable') }
        @{ Rel = '.elan'; Name = 'elan (Lean)'; Procs = @('lean', 'lake', 'elan'); Official = (Msg '環境變數 ELAN_HOME' 'the ELAN_HOME environment variable') }
        @{ Rel = '.m2'; Name = 'Maven'; Procs = @('java'); Official = (Msg 'settings.xml 的 <localRepository>' '<localRepository> in settings.xml') }
        @{ Rel = '.gradle'; Name = 'Gradle'; Procs = @('java'); Official = (Msg '環境變數 GRADLE_USER_HOME' 'the GRADLE_USER_HOME environment variable') }
        @{ Rel = '.nuget'; Name = 'NuGet'; Procs = @('dotnet', 'devenv', 'MSBuild'); Official = (Msg '環境變數 NUGET_PACKAGES' 'the NUGET_PACKAGES environment variable') }
        @{ Rel = '.cache\huggingface'; Name = 'Hugging Face'; Procs = @(); Official = (Msg '環境變數 HF_HOME' 'the HF_HOME environment variable') }
        @{ Rel = '.ollama'; Name = 'Ollama'; Procs = @('ollama', 'ollama app'); Official = (Msg '環境變數 OLLAMA_MODELS' 'the OLLAMA_MODELS environment variable') }
        @{ Rel = '.android'; Name = 'Android'; Procs = @('emulator', 'studio64', 'adb'); Official = (Msg '環境變數 ANDROID_AVD_HOME（模擬器）或 ANDROID_USER_HOME' 'the ANDROID_AVD_HOME (emulators) or ANDROID_USER_HOME environment variable') }
        @{ Rel = 'VirtualBox VMs'; Name = 'VirtualBox'; Procs = @('VirtualBox', 'VBoxSVC', 'VirtualBoxVM', 'VBoxHeadless'); Official = (Msg 'VirtualBox 管理員的「移動」，或 VBoxManage movevm' 'Move in VirtualBox Manager, or VBoxManage movevm') }
        @{ Rel = '.conda'; Name = 'conda'; Procs = @('conda'); Official = (Msg '.condarc 的 pkgs_dirs、envs_dirs' 'pkgs_dirs and envs_dirs in .condarc') }
        @{ Rel = 'anaconda3'; Name = 'Anaconda'; Procs = @('conda'); Official = (Msg '.condarc 的 pkgs_dirs、envs_dirs' 'pkgs_dirs and envs_dirs in .condarc') }
        @{ Rel = 'miniconda3'; Name = 'Miniconda'; Procs = @('conda'); Official = (Msg '.condarc 的 pkgs_dirs、envs_dirs' 'pkgs_dirs and envs_dirs in .condarc') }
        @{ Rel = 'miniforge3'; Name = 'Miniforge'; Procs = @('conda', 'mamba'); Official = (Msg '.condarc 的 pkgs_dirs、envs_dirs' 'pkgs_dirs and envs_dirs in .condarc') }
        @{ Rel = '.vscode'; Name = 'VS Code'; Procs = @('Code'); Official = '' }
        @{ Rel = '.cursor'; Name = 'Cursor'; Procs = @('Cursor'); Official = '' }
        @{ Rel = '.claude'; Name = 'Claude Code'; Procs = @('claude'); Official = '' }
        @{ Rel = '.codex'; Name = 'Codex'; Procs = @('codex', 'ChatGPT'); Official = '' }
        @{ Rel = 'Documents\Codex'; Name = 'Codex'; Procs = @('codex', 'ChatGPT'); Official = '' }
    )
}
function Get-PccRelocateKnown([string]$Path) {
    # 清單裡和這個路徑相同或包含它的項目（決定要先關閉哪些程式）；沒有時回傳 $null
    $profileDir = Get-PccResolved $env:USERPROFILE; $docs = [Environment]::GetFolderPath('MyDocuments')
    foreach ($c in Get-PccRelocateCatalog) {
        $at = @(Join-Path $profileDir $c.Rel); if ($c.Rel -like 'Documents\*' -and $docs) { $at += Join-Path (Get-PccResolved $docs) $c.Rel.Substring(10) }
        foreach ($a in $at) { if ((Test-PccUnder $Path $a) -or (Test-PccUnder $a $Path)) { return $c } }
    }
    return $null
}

# ---- 搬移紀錄 ----
# relocate-<時間>-<id>.json 放在工作階段資料夾，另一份放在新位置旁邊（<新位置>.pcc-relocate.json）。每進入下一步之前先更新 state：
#   copying → renaming → linking → removing → done；中途失敗並復原成原狀時是 failed。
#   還原：undo-copying → undo-swapping → undo-removing → undone
function Save-PccRelocateRecord($Rec, [string]$State) {
    $Rec.state = $State; $Rec.updatedAt = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
    $json = $Rec | Select-Object * -ExcludeProperty file | ConvertTo-Json -Depth 4
    # 新位置旁邊那份放在前面寫：它同時讓新磁碟的寫入快取同步到磁碟。寫不進去時不影響資料，以工作階段那份為準
    if ([PccRelocate]::Kind((Split-Path $Rec.dest -Parent)) -eq 'dir') { try { [PccRelocate]::SaveText("$($Rec.dest).pcc-relocate.json", $json) } catch { } }
    try { [PccRelocate]::SaveText($Rec.file, $json) } catch { throw (Get-PccRelError $_) }
    Invoke-PccRelocateTestStop $Rec $State
}
$script:PccRelocateStates = 'copying', 'renaming', 'linking', 'removing', 'done', 'failed', 'undo-copying', 'undo-swapping', 'undo-removing', 'undone'
function Read-PccRelocateRecord([string]$File, [string]$SessionDir) {
    # 讀取並檢查紀錄。紀錄是一般的文字檔，可能壞掉或被改過，所以位置要通過和搬移時相同的檢查。
    # 暫存資料夾的名稱由 source／dest／id 推出來，不採用檔案裡寫的。
    # File 也可以是新位置旁邊那份（<新位置>.pcc-relocate.json）：原本的工作階段資料夾不在時用它還原，之後的狀態寫進 SessionDir。
    Initialize-PccRelocate
    $bad = Msg "不是有效的搬移紀錄：$File" "Not a valid move record: $File"
    $rec = try { Read-PccJson $File } catch { $null }
    if (-not $rec -or "$($rec.tool)" -ne 'pcc-relocate' -or "$($rec.id)" -notmatch '^[0-9a-f]{8}$') { throw $bad }
    foreach ($n in 'state', 'source', 'dest', 'manifest', 'undoManifest', 'updatedAt', 'freedBytes', 'bytes', 'files', 'dirs', 'testMode', 'attributes') { if (-not $rec.PSObject.Properties[$n]) { throw $bad } }
    foreach ($n in 'manifest', 'undoManifest') { if ("$($rec.$n)" -notmatch '^relocate-[0-9a-f-]+(-undo)?-files\.csv$') { throw $bad } }
    foreach ($n in 'freedBytes', 'bytes', 'files', 'dirs', 'attributes') { if ("$($rec.$n)" -notmatch '^\d{1,18}$') { throw $bad } }
    if ($rec.state -notin $script:PccRelocateStates -or "$($rec.source)" -notmatch '^[A-Za-z]:\\.' -or "$($rec.dest)" -notmatch '^[A-Za-z]:\\.') { throw $bad }
    $names = Get-PccRelocateNames $rec
    foreach ($n in 'source', 'dest') {
        $l = $rec.$n.Substring(0, 2)
        if ((New-Object System.IO.DriveInfo $l).DriveType -eq 'NoRootDirectory') {
            throw (Msg "找不到磁碟 $l，可能沒有連接，或磁碟代號改變了。什麼都沒有改動。接上之後再試；搬移的資料在 $($rec.dest)，沒有完成的搬移也可能在 $($names.Old)。" "Drive $l was not found. It may be disconnected, or its drive letter may have changed. Nothing was changed. Connect it and try again; the moved data is in $($rec.dest), and for an unfinished move possibly in $($names.Old).")
        }
        if ((Resolve-PccRelocatePath $rec.$n) -ne $rec.$n) { throw $bad }
    }
    $why = Get-PccRelocateSourceReason $rec.source
    if ($why) { throw (Msg "拒絕執行：紀錄裡的原位置不能處理（$($rec.source)：$why）" "Refused: the original location in the record cannot be handled ($($rec.source): $why)") }
    $why = Get-PccRelocateDestReason $rec.dest
    if (-not $why -and ((Test-PccUnder $rec.source $rec.dest) -or (Test-PccUnder $rec.dest $rec.source))) { $why = Msg '和原位置重疊' 'it overlaps the original location' }
    if (-not $why -and $rec.testMode) {
        $t = Get-PccRelocateTestRoot
        if (-not $t -or -not (Test-PccUnder $rec.source $t) -or -not (Test-PccUnder $rec.dest $t)) { throw (Msg '這是測試產生的紀錄。' 'This record was made by a test.') }
    } elseif (-not $why) {
        $a = Get-PccVolumeId (Get-PccRelocateAnchor $rec.source); $b = Get-PccVolumeId (Get-PccRelocateAnchor $rec.dest)
        if (-not $a -or -not $b -or $a -eq $b) { $why = Msg '不是在另一顆磁碟上' 'it is not on another drive' }
    }
    if ($why) { throw (Msg "拒絕執行：紀錄裡的新位置不能處理（$($rec.dest)：$why）" "Refused: the new location in the record cannot be handled ($($rec.dest): $why)") }
    if ($File -like '*.pcc-relocate.json') {
        if ($File -ne "$($rec.dest).pcc-relocate.json" -or -not $SessionDir) { throw $bad }
        $File = Join-Path $SessionDir ($rec.manifest -replace '-files\.csv$', '.json')
        if ([System.IO.File]::Exists($File)) { return (Read-PccRelocateRecord $File) }
    }
    $rec | Add-Member -NotePropertyName file -NotePropertyValue $File -Force
    $rec
}
function Get-PccRelocateAnchor([string]$P) {
    # 往上找到存在的資料夾（不含最後一段，它可能是連結）
    $a = Split-Path $P -Parent; while ($a -and -not [System.IO.Directory]::Exists($a)) { $a = Split-Path $a -Parent }
    $a
}
function Test-PccRelocateDestOwned($Rec) {
    # dest 真的是這筆搬移放資料的地方：原位置的連結指向它、有它改名後的那份，或旁邊有同一筆搬移的紀錄。
    # 只憑工作階段裡的紀錄檔寫著 dest 不算數，不能因此移動或移除那個資料夾
    if ([PccRelocate]::JunctionTarget($Rec.source) -eq $Rec.dest -or [PccRelocate]::Kind((Get-PccRelocateNames $Rec).DestOld) -eq 'dir') { return $true }
    $side = try { Read-PccJson "$($Rec.dest).pcc-relocate.json" } catch { $null }
    [bool]($side -and $side.tool -eq 'pcc-relocate' -and $side.id -eq $Rec.id -and $side.source -eq $Rec.source -and $side.dest -eq $Rec.dest)
}
function Get-PccRelocateRecords([string]$SessionDir) {
    # 同一個工作階段根目錄底下所有的搬移紀錄。讀不出來的也列出（State 是 unreadable），不當成沒有
    foreach ($f in @(Get-ChildItem -Path (Join-Path ([WildcardPattern]::Escape((Split-Path $SessionDir -Parent))) '*\relocate-*.json') -File -ErrorAction SilentlyContinue)) {
        if ($f.Name -notmatch '^relocate-\d{8}-\d{6}-([0-9a-f]{8})\.json$') { continue }
        $r = try { Read-PccJson $f.FullName } catch { $null }
        if ($r -and $r.tool -eq 'pcc-relocate') { [pscustomobject]@{ Record = $f.FullName; Id = "$($r.id)"; State = "$($r.state)"; Source = "$($r.source)"; Dest = "$($r.dest)"; UpdatedAt = "$($r.updatedAt)" } }
        else { [pscustomobject]@{ Record = $f.FullName; Id = ''; State = 'unreadable'; Source = ''; Dest = ''; UpdatedAt = '' } }
    }
}
function Get-PccRelocateOverlap([string]$SessionDir, [string]$Source, [string]$Dest) {
    # 來源或目的地和別的搬移重疊時回傳原因：沒有完成的，或已完成而且連結還在用的。疊在一起之後，還原其中一筆會動到另一筆的資料
    $list = @(Get-PccRelocateRecords $SessionDir)
    # 別的工作階段根目錄、或工作階段已經刪掉的搬移：看目的地沿途旁邊留的紀錄
    for ($a = $Dest; $a.Length -gt 3; $a = Split-Path $a -Parent) {
        $f = "$a.pcc-relocate.json"
        $r = if ([System.IO.File]::Exists($f)) { try { Read-PccJson $f } catch { $null } }
        if ($r -and $r.tool -eq 'pcc-relocate') { $list += [pscustomobject]@{ Record = $f; Id = "$($r.id)"; State = "$($r.state)"; Source = "$($r.source)"; Dest = "$($r.dest)"; UpdatedAt = '' } }
    }
    foreach ($r in $list) {
        if ($r.State -in 'failed', 'undone', 'unreadable' -or $r.Source -notmatch '^[A-Za-z]:\\.' -or $r.Dest -notmatch '^[A-Za-z]:\\.') { continue }
        if ($r.State -eq 'done' -and ((Get-PccUnsafePathReason (Split-Path $r.Source -Parent)) -or [PccRelocate]::JunctionTarget($r.Source) -ne $r.Dest)) { continue }
        $n = Get-PccRelocateNames $r
        foreach ($p in $r.Source, $r.Dest, $n.Old, $n.Restoring, $n.DestOld) {
            foreach ($q in $Source, $Dest) {
                if ((Test-PccUnder $p $q) -or (Test-PccUnder $q $p)) {
                    if ($r.State -eq 'done') { return (Msg "和已經搬走的資料夾重疊：$($r.Source) → $($r.Dest)。請選別的位置，或先用 relocate-undo.ps1 搬回來。紀錄：$($r.Record)" "it overlaps a folder that was already moved: $($r.Source) -> $($r.Dest). Choose another location, or move it back first with relocate-undo.ps1. Record: $($r.Record)") }
                    return (Msg "和沒有完成的搬移重疊：$($r.Source) → $($r.Dest)（狀態 $($r.State)）。請先用 relocate-undo.ps1 處理它。紀錄：$($r.Record)" "it overlaps a move that did not finish: $($r.Source) -> $($r.Dest) (state $($r.State)). Handle it first with relocate-undo.ps1. Record: $($r.Record)")
                }
            }
        }
    }
    foreach ($q in $Source, $Dest) {
        $up = Split-Path $q -Parent
        if (-not [System.IO.Directory]::Exists($up)) { continue }
        foreach ($e in [System.IO.Directory]::GetFileSystemEntries($up, "$(Split-Path $q -Leaf).pcc-*")) {
            if ($e -match '\.pcc-(old|restoring)-[0-9a-f]{8}$') { return (Msg "旁邊有先前搬移留下的資料：$e。請先處理它" "data left by an earlier move is next to it: $e. Handle it first") }
        }
    }
    return $null
}
function Get-PccRelocateNames($Rec) {
    [pscustomobject]@{ Old = "$($Rec.source).pcc-old-$($Rec.id)"; Restoring = "$($Rec.source).pcc-restoring-$($Rec.id)"; DestOld = "$($Rec.dest).pcc-old-$($Rec.id)" }
}
function Get-PccRelocateGoneText($Rec, [string[]]$Roots, [switch]$Undo) {
    # 搬移時的清單裡有、但 Roots 都找不到的檔案。只能回報：沒有東西可以保留。清單讀不到時也說明
    $f = Join-Path (Split-Path $Rec.file -Parent) $(if ($Undo) { $Rec.undoManifest } else { $Rec.manifest })
    try { $gone = [PccRelocate]::Gone([PccRelocate]::LoadList($f), $Roots) } catch { return (Msg "注意：逐檔清單讀不到（$f），無法比對有沒有檔案兩邊都不見了。" "Note: the file list cannot be read ($f), so it is not possible to tell whether any file is missing from both sides.") }
    if ($gone.Count) { Msg "注意：搬移時的清單裡有 $($gone.Count) 個檔案，現在兩邊都找不到：$(@($gone | Select-Object -First 5) -join '、')$(if ($gone.Count -gt 5) { '…' })" "Note: $($gone.Count) file(s) from the list made for the move are now missing from both sides: $(@($gone | Select-Object -First 5) -join ', ')$(if ($gone.Count -gt 5) { '...' })" }
}
function Get-PccFreeBytes([string]$Path) { (New-Object System.IO.DriveInfo $Path.Substring(0, 1)).AvailableFreeSpace }

function Copy-PccRelocateTree($List, [string]$From, [string]$To, [string]$Manifest) {
    # 複製到還不存在的 To，再把新的那份整個重讀一次、逐項核對。有問題就丟出例外（呼叫端負責清掉不完整的複本）。
    # 清單先寫一次（還沒有雜湊），中途當掉時留作對照
    [PccRelocate]::SaveList($List, $Manifest)
    [PccRelocate]::Copy($List, $From, $To)
    $diff = [PccRelocate]::Compare($List, [PccRelocate]::List($To, $true), $To, 'copy')
    if ($diff.Count) { throw (Msg "核對不符，共 $($diff.Count) 項（$(@($diff | Select-Object -First 3) -join '; ')）" "Verification failed for $($diff.Count) item(s) ($(@($diff | Select-Object -First 3) -join '; '))") }
    [PccRelocate]::SaveList($List, $Manifest)
}

function Remove-PccRelocateCopy([string]$Root, [string]$Keep, [switch]$Partial, [switch]$Whole, [switch]$Test) {
    # 移除 Root，條件是每一項都當場確認 Keep 有獨立而且內容相同的一份（見 PccRelocate.Remove）。回傳留著的項目，沒有回傳代表整棵都移除了。
    # Whole：先全部檢查一遍，有任何一項不能確認就整棵都不動。用在 Root 曾經是完整正本的時候，才不會讓兩邊都變得不完整。
    # Partial：Root 是可能沒寫完的複本。Test：只檢查。
    # C# 的例外在 PowerShell 裡預設不會中止腳本，會被當成「沒有留下東西」，所以在這裡轉成會中止的錯誤。
    try {
        if ($Whole -or $Test) { $left = [PccRelocate]::Remove($Root, $Keep, $Partial, $true) }
        if (-not $Test -and (-not $Whole -or $left.Count -eq 0)) { $left = [PccRelocate]::Remove($Root, $Keep, $Partial, $false) }
    } catch { throw (Msg "檢查或移除 $Root 時失敗：$(Get-PccRelError $_)" "Checking or removing $Root failed: $(Get-PccRelError $_)") }
    if ($null -eq $left) { throw "Remove-PccRelocateCopy: $Root" }
    $left
}
function Get-PccRelocateLeftText([string]$Root, $Left, [int]$Max = 10) {
    Msg "$Root 有 $(@($Left).Count) 個項目無法確認另一邊有相同的內容：" "$(@($Left).Count) item(s) in $Root could not be confirmed to have an identical copy on the other side:"
    Get-PccRelProblemText @{ Problems = @($Left) } $Max
}
function Restore-PccRelocateOriginal($Rec, [switch]$Mine) {
    # 復原成搬移之前的樣子：拿掉連結、把改名後的原本那份（Old）改回原名，再清掉新位置的複本。全部完成時回傳 $null，否則回傳卡住的原因。
    # - 連結還沒建立時，沒有人能經由原本的路徑寫到新位置，Old 就是正本，不論它在複製期間有沒有變動都改回原名。
    # - 連結建立過時，新位置可能已經有新的內容：確認它的每個檔案在 Old 都有相同的一份，才拿掉連結；否則維持原狀，由 relocate-undo.ps1 複製回來。
    # - 新位置的複本只移除「原位置現在有相同內容，或只是沒寫完」的檔案。複製期間變動過的舊版本會留著並回報，不自動刪除。
    # Mine：新位置是這個程序剛剛建立的。沒有指定時要有其他依據（Test-PccRelocateDestOwned）才清。
    $n = Get-PccRelocateNames $Rec
    $S = $Rec.source; $D = $Rec.dest
    $owned = $Mine -or (Test-PccRelocateDestOwned $Rec)   # 拿掉連結之前先看
    try {
        if ([PccRelocate]::Kind($n.Old) -eq 'dir') {
            if ([PccRelocate]::Kind($S) -eq 'link') {
                $newer = @(Remove-PccRelocateCopy $D $n.Old -Test)
                if ($newer.Count) { return (Msg "新位置（$D）有 $($newer.Count) 個項目和原本那份（$($n.Old)）不同，不能直接換回原本那份；連結照常可用，兩份都留著" "$($newer.Count) item(s) at the new location ($D) differ from the original ($($n.Old)), so the original cannot simply be put back; the link still works and both copies are kept") }
                [PccRelocate]::RemoveJunction($S, $D)
            }
            if ([PccRelocate]::Kind($S) -ne 'none') { return (Msg "原位置（$S）已經有別的項目；原本那份保留在 $($n.Old)" "something else is now at the original location ($S); the original is kept in $($n.Old)") }
            $e = [PccRelocate]::Rename($n.Old, $S)
            if ($e) { return (Msg "無法改回原名（Windows $e）；原本那份保留在 $($n.Old)" "could not be renamed back (Windows $e); the original is kept in $($n.Old)") }
        }
        if ([PccRelocate]::Kind($S) -ne 'dir') { return (Msg "原位置（$S）沒有原本的資料夾" "the original folder is not at $S") }
        if ([PccRelocate]::Kind($D) -ne 'none') {
            if (-not $owned) { return (Msg "資料在原位置 $S；$D 沒辦法確認是這次搬移建立的，所以沒有動它" "the data is at its original location $S; $D cannot be confirmed as created by this move, so it was left alone") }
            $left = @(Remove-PccRelocateCopy $D $S -Partial)
            if ($left.Count) { return (Msg "資料在原位置 $S，可以照常使用；但新位置的複本有 $($left.Count) 個項目和原位置現在的內容不同（例如複製期間被改過的舊版本），所以留在 $D：$(@($left | Select-Object -First 3 | ForEach-Object { Format-PccRelProblem $_.Kind $_.Rel $_.Code }) -join '; ')。確認不需要後請自行刪除" "the data is at its original location $S and usable, but $($left.Count) item(s) of the copy differ from what is there now (for example older versions of files changed during the copy), so they were kept in $D`: $(@($left | Select-Object -First 3 | ForEach-Object { Format-PccRelProblem $_.Kind $_.Rel $_.Code }) -join '; '). Delete them yourself once you know they are not needed") }
        }
    } catch { return "$(Get-PccRelError $_)$(Msg "（相關位置：$S、$D、$($n.Old)）" " (related locations: $S, $D, $($n.Old))")" }
    if ($owned) { Remove-PccRelocateSideRecord $Rec }
    return $null
}
function Get-PccRelocateMeasureNote([int64]$Measured, [int64]$Expected) {
    # 實測的可用空間變化會混到其他程式同時間的寫入與刪除；和資料大小差太多時加註
    if ([math]::Abs($Measured - $Expected) -le [math]::Max([double]64MB, [double]$Expected * 0.1)) { return '' }
    Msg "實測的空間變化（$(Format-PccSize $Measured)）和處理的資料大小（約 $(Format-PccSize $Expected)）差很多，可能混到其他程式同時間的寫入或刪除。" " The measured change in free space ($(Format-PccSize $Measured)) is far from the size of the data handled (about $(Format-PccSize $Expected)); other programs may have written or deleted files at the same time."
}
function Write-PccRelocateAction([hashtable]$Entry) {
    # 動作已經做完，紀錄寫不進去也要讓使用者看到後面的結果說明
    try { Write-PccAction @Entry } catch { Msg "注意：動作紀錄寫不進去（$($_.Exception.GetBaseException().Message)）。" "Note: the action could not be logged ($($_.Exception.GetBaseException().Message))." }
}
function Remove-PccRelocateSideRecord($Rec) {
    $f = "$($Rec.dest).pcc-relocate.json"
    if ([System.IO.File]::Exists($f)) { try { [System.IO.File]::Delete($f) } catch { } }
}
function Get-PccRelocateUndoHint($Rec) {
    "powershell -ExecutionPolicy Bypass -File `"$(Join-Path $PSScriptRoot 'relocate-undo.ps1')`" -SessionDir `"$(Split-Path $Rec.file -Parent)`" -Record `"$($Rec.file)`" -Apply"
}
