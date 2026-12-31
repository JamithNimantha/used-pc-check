<#
.SYNOPSIS
  Pre-purchase health check for any used Windows PC or laptop (desktop, mini PC, gaming laptop, office laptop...).

.DESCRIPTION
  Collects hardware details, disk health, event-log history and runs a short CPU stress test,
  then writes a TXT and an HTML report with a GO / CAUTION / NO-GO verdict.

  It is read-only except for: (1) a temporary ~1 GB test file per drive (deleted afterwards),
  (2) a few minutes of CPU and RAM load, (3) a short self-test run by the drives themselves. Raw disk access is read-only. It sends nothing over the network and does not read product keys.
  Tell the seller what it does before running it.

.PARAMETER ExpectCpu      Regex the CPU name must match, e.g. 8400T or 'i7-1165G7'. Warns if the ad was wrong.
.PARAMETER MinRamGB       Warn below this much RAM (default 8).
.PARAMETER StressMinutes  CPU stress duration (default 5). Use 10 if the seller allows.
.PARAMETER SkipStress     Skip the CPU stress test.
.PARAMETER SkipSpeedTest  Skip the disk write-speed test.
.PARAMETER RamMinutes     RAM write/verify test duration (default 3). -SkipRamTest skips it.
.PARAMETER SurfaceMinutes Read-only bad-sector sample per disk (default 4). -SkipSurfaceScan skips it.
.PARAMETER FullSurfaceScan Read every sector of every internal disk instead (read-only; about 3 hours for a 1 TB laptop HDD).
.PARAMETER PortsTested    Note which ports you tried by hand, e.g. 'all USB, HDMI, LAN'. Goes in the report.
.PARAMETER OutDir         Where to save the report (default: next to the script, i.e. your USB stick;
                          the Desktop if that is a Windows system folder such as C:\Windows\System32,
                          which is where an administrator PowerShell window starts).
.PARAMETER NoOpen         Don't open the HTML report in the browser at the end.
.PARAMETER NoLog          Don't save the window output to PC-Log-<name>-<date>.txt (Run-Check.bat keeps its own).

.EXAMPLE
  Right-click PowerShell -> Run as administrator, then:
  powershell -ExecutionPolicy Bypass -File .\Check-UsedPC.ps1
#>
[CmdletBinding()]
param(
    [string]$ExpectCpu,
    [int]$MinRamGB = 8,
    [int]$StressMinutes = 5,
    [switch]$SkipStress,
    [switch]$SkipSpeedTest,
    [int]$RamMinutes = 3,
    [switch]$SkipRamTest,
    [int]$SurfaceMinutes = 4,
    [switch]$SkipSurfaceScan,
    [switch]$FullSurfaceScan,
    [string]$PortsTested,
    [string]$OutDir,
    [switch]$NoOpen,
    [switch]$NoLog
)

$ErrorActionPreference = 'Continue'
if (-not $OutDir) {
    if ($PSScriptRoot) { $OutDir = $PSScriptRoot } else { $OutDir = (Get-Location).Path }
    # An admin PowerShell starts in C:\Windows\System32: a report saved there is never found. Use the Desktop.
    $winDir = $env:windir.TrimEnd('\')
    if ($OutDir -like "$winDir*") { $OutDir = [Environment]::GetFolderPath('Desktop') }
}
try {
    $probe = Join-Path $OutDir ('.pccheck-write-test-' + [guid]::NewGuid().ToString('N'))
    [IO.File]::WriteAllText($probe, 'x'); Remove-Item -LiteralPath $probe -Force
} catch {
    $OutDir = [Environment]::GetFolderPath('Desktop')
    if (-not $OutDir -or -not (Test-Path -LiteralPath $OutDir)) { $OutDir = $env:USERPROFILE }
}
Write-Host "The report will be saved in: $OutDir" -ForegroundColor Cyan
$pcLog = $null
if (-not $NoLog) {
    $pcLog = Join-Path $OutDir ('PC-Log-' + $env:COMPUTERNAME + '-' + (Get-Date -Format 'yyyyMMdd-HHmm') + '.txt')
    try { Start-Transcript -LiteralPath $pcLog | Out-Null } catch { $pcLog = $null }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Warning 'Not running as Administrator: disk health counters and some event logs may be missing.'
}

$findings = New-Object System.Collections.Generic.List[object]
$sections = [ordered]@{}
function Add-Finding([string]$Status, [string]$Area, [string]$Text) {
    $findings.Add([pscustomobject]@{ Status = $Status; Area = $Area; Text = $Text })
    $color = @{ FAIL = 'Red'; WARN = 'Yellow'; OK = 'Green'; INFO = 'Cyan' }[$Status]
    Write-Host ("[{0}] {1}: {2}" -f $Status, $Area, $Text) -ForegroundColor $color
}
function Add-Section([string]$Name, $Obj) {
    $sections[$Name] = ($Obj | Out-String -Width 200).TrimEnd()
}
function Step([string]$msg) { Write-Host "`n== $msg ==" -ForegroundColor White }

# ---------------------------------------------------------------- Native helpers (C# 5 syntax so Windows PowerShell 5.1 can compile it)
$nativeOk = $true
$nativeSrc = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

public class PcScanResult {
    public long BytesRead; public long Slow; public long VerySlow; public double MaxMs; public double Seconds;
    public long BadBlocks; public List<long> BadOffsets = new List<long>(); public string Error = "";
}

// Read-only raw disk reader. It opens the drive with read access only and never writes.
public class PcDiskReader : IDisposable {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool ReadFile(IntPtr h, IntPtr buf, uint count, out uint read, IntPtr ov);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetFilePointerEx(IntPtr h, long dist, out long pos, uint method);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr VirtualAlloc(IntPtr addr, UIntPtr size, uint type, uint protect);
    [DllImport("kernel32.dll")] static extern bool VirtualFree(IntPtr addr, UIntPtr size, uint type);

    const int Block = 1048576; const int Small = 4096;
    IntPtr h; IntPtr buf;
    public PcDiskReader(int number) {
        h = CreateFileW("\\\\.\\PhysicalDrive" + number, 0x80000000, 3, IntPtr.Zero, 3, 0x20000000, IntPtr.Zero);
        if (h == new IntPtr(-1)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        buf = VirtualAlloc(IntPtr.Zero, new UIntPtr((uint)Block), 0x3000, 4);
        if (buf == IntPtr.Zero) { CloseHandle(h); throw new OutOfMemoryException(); }
    }
    int ReadAt(long off, int len, out uint got) {
        long p; got = 0;
        if (!SetFilePointerEx(h, off, out p, 0)) return Marshal.GetLastWin32Error();
        if (!ReadFile(h, buf, (uint)len, out got, IntPtr.Zero)) return Marshal.GetLastWin32Error();
        return 0;
    }
    public PcScanResult Scan(long start, long length) {
        PcScanResult r = new PcScanResult();
        Stopwatch all = Stopwatch.StartNew(); Stopwatch one = new Stopwatch();
        long end = start + length;
        for (long off = start; off < end; off += Block) {
            int len = (int)Math.Min((long)Block, end - off); len -= len % Small;
            if (len <= 0) break;
            uint got; one.Restart();
            int err = ReadAt(off, len, out got);
            double ms = one.Elapsed.TotalMilliseconds;
            if (ms > r.MaxMs) r.MaxMs = ms;
            if (ms > 1000) r.VerySlow++; else if (ms > 300) r.Slow++;
            if (err == 0) { r.BytesRead += got; if (got == 0) break; continue; }
            // 23 = CRC (unreadable sector), 1117 = I/O device error, 27 = sector not found, 483 = device hardware error
            if (err != 23 && err != 1117 && err != 27 && err != 483) { r.Error = "Windows error " + err + " at byte " + off; break; }
            bool small = false;
            for (int k = 0; k < len; k += Small) {
                uint g2; int e2 = ReadAt(off + k, Small, out g2);
                if (e2 == 0) { r.BytesRead += g2; continue; }
                small = true; r.BadBlocks++;
                if (r.BadOffsets.Count < 50) r.BadOffsets.Add(off + k);
                if (r.BadBlocks >= 200) { r.Error = "Stopped after 200 unreadable blocks"; break; }
            }
            if (!small) r.VerySlow++;   // failed once, readable on retry: weak area
            if (r.Error != "") break;
        }
        r.Seconds = all.Elapsed.TotalSeconds; return r;
    }
    public void Dispose() {
        if (buf != IntPtr.Zero) { VirtualFree(buf, UIntPtr.Zero, 0x8000); buf = IntPtr.Zero; }
        if (h != IntPtr.Zero && h != new IntPtr(-1)) { CloseHandle(h); h = IntPtr.Zero; }
    }
}

public static class PcRam {
    const int N = 8388608;   // 64 MB of ulong
    static List<ulong[]> mem;
    public static int Allocate(int mb) {
        mem = new List<ulong[]>();
        try { while ((mem.Count + 1) * 64 <= mb) mem.Add(new ulong[N]); } catch (OutOfMemoryException) { }
        return mem.Count * 64;
    }
    static ulong Val(int pattern, ulong idx, ulong seed) {
        switch (pattern) {
            case 0: return 0UL;
            case 1: return ulong.MaxValue;
            case 2: return 0xAAAAAAAAAAAAAAAAUL;
            case 3: return 0x5555555555555555UL;
            case 4: return idx;
            default: ulong x = (idx + seed) * 0x9E3779B97F4A7C15UL; x ^= x >> 29; return x * 0xBF58476D1CE4E5B9UL;
        }
    }
    public static long Pass(int pattern, ulong seed) {
        long bad = 0;
        Parallel.For(0, mem.Count, delegate(int c) { ulong[] a = mem[c]; ulong b = (ulong)c * (ulong)N;
            for (int i = 0; i < a.Length; i++) a[i] = Val(pattern, b + (ulong)i, seed); });
        Parallel.For(0, mem.Count, delegate(int c) { ulong[] a = mem[c]; ulong b = (ulong)c * (ulong)N; long e = 0;
            for (int i = 0; i < a.Length; i++) if (a[i] != Val(pattern, b + (ulong)i, seed)) e++;
            if (e > 0) Interlocked.Add(ref bad, e); });
        return bad;
    }
    public static double CopyGBps() {
        byte[] s = new byte[268435456]; byte[] d = new byte[268435456]; double best = 0;
        for (int i = 0; i < s.Length; i += 4096) { s[i] = 1; d[i] = 1; }
        for (int k = 0; k < 5; k++) { Stopwatch w = Stopwatch.StartNew(); Buffer.BlockCopy(s, 0, d, 0, s.Length);
            double g = 0.268435456 / w.Elapsed.TotalSeconds; if (g > best) best = g; }
        return best;
    }
    public static void Release() { mem = null; GC.Collect(); }
}

public static class PcCpu {
    static volatile bool stop; static long units; static long errors; static List<Thread> th;
    static ulong Work() {
        ulong x = 88172645463325252UL; double d = 1.0;
        for (int i = 0; i < 2000000; i++) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; d = Math.Sqrt(d + (double)(x & 1023UL)) * 1.0001; }
        return x ^ (ulong)BitConverter.DoubleToInt64Bits(d);
    }
    public static double SingleThread(double seconds) {
        Work(); Stopwatch w = Stopwatch.StartNew(); long n = 0;
        while (w.Elapsed.TotalSeconds < seconds) { Work(); n++; }
        return n / w.Elapsed.TotalSeconds;
    }
    public static void Start(int threads) {
        stop = false; units = 0; errors = 0; th = new List<Thread>(); ulong good = Work();
        for (int i = 0; i < threads; i++) {
            Thread t = new Thread(delegate() { while (!stop) { if (Work() != good) Interlocked.Increment(ref errors); Interlocked.Increment(ref units); } });
            t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start(); th.Add(t);
        }
    }
    public static long Units() { return Interlocked.Read(ref units); }
    public static long Errors() { return Interlocked.Read(ref errors); }
    public static void Stop() { stop = true; if (th != null) foreach (Thread t in th) t.Join(5000); }
}
'@
try { Add-Type -TypeDefinition $nativeSrc -ErrorAction Stop }
catch { $nativeOk = $false; Add-Finding 'WARN' 'Tools' "Could not load the test helpers, so the RAM, CPU stress and disk surface tests are skipped: $($_.Exception.Message)" }

# ---------------------------------------------------------------- System
Step 'System'
$cs   = Get-CimInstance Win32_ComputerSystem
$bios = Get-CimInstance Win32_BIOS
$bb   = Get-CimInstance Win32_BaseBoard
$os   = Get-CimInstance Win32_OperatingSystem
$cpu  = Get-CimInstance Win32_Processor | Select-Object -First 1
$gpu  = Get-CimInstance Win32_VideoController

$bootMode = 'UEFI'
try { $null = Confirm-SecureBootUEFI -ErrorAction Stop } catch { $bootMode = 'Legacy BIOS (or unknown)' }
$uptime = (Get-Date) - $os.LastBootUpTime

Add-Section 'System' ([pscustomobject]@{
    Manufacturer = $cs.Manufacturer
    Model        = $cs.Model
    Board        = ('{0} {1}' -f $bb.Manufacturer, $bb.Product)
    Serial       = $bios.SerialNumber
    BIOS         = ('{0} {1} ({2})' -f $bios.Manufacturer, $bios.SMBIOSBIOSVersion, $bios.ReleaseDate)
    BootMode     = $bootMode
    Windows      = ('{0} build {1}' -f $os.Caption, $os.BuildNumber)
    WindowsInstalled = $os.InstallDate
    UptimeHours  = [math]::Round($uptime.TotalHours, 1)
    Graphics     = (($gpu | ForEach-Object { $_.Name }) -join '; ')
})
Add-Finding 'INFO' 'System' ("{0} {1} / board {2}" -f $cs.Manufacturer, $cs.Model, $bb.Product)

# ---------------------------------------------------------------- CPU
Step 'CPU'
Add-Section 'CPU' ([pscustomobject]@{
    Name       = $cpu.Name.Trim()
    Cores      = $cpu.NumberOfCores
    Threads    = $cpu.NumberOfLogicalProcessors
    MaxMHz     = $cpu.MaxClockSpeed
    L3CacheKB  = $cpu.L3CacheSize
    VirtFirmwareEnabled = $cpu.VirtualizationFirmwareEnabled
    HypervisorPresent   = $cs.HypervisorPresent
})
if ($ExpectCpu) {
    if ($cpu.Name -match $ExpectCpu) { Add-Finding 'OK' 'CPU' ("Matches the advertised CPU ({0})." -f $ExpectCpu) }
    else { Add-Finding 'WARN' 'CPU' ("CPU is '{0}', which does not match the advertised '{1}'." -f $cpu.Name.Trim(), $ExpectCpu) }
}
if ($cpu.NumberOfCores -lt 4) { Add-Finding 'WARN' 'CPU' "Only $($cpu.NumberOfCores) cores." }
if ($cs.HypervisorPresent -or $cpu.VirtualizationFirmwareEnabled) {
    Add-Finding 'OK' 'CPU' 'Hardware virtualization (VT-x) is on or a hypervisor is already running.'
} else {
    Add-Finding 'INFO' 'CPU' 'VT-x reported OFF. Only matters if you want VMs/Hyper-V/WSL2/Android emulators; usually a BIOS toggle.'
}

# ---------------------------------------------------------------- RAM
Step 'Memory'
$mods = @(Get-CimInstance Win32_PhysicalMemory)
$arr  = Get-CimInstance Win32_PhysicalMemoryArray | Select-Object -First 1
$typeMap = @{ 20 = 'DDR'; 21 = 'DDR2'; 24 = 'DDR3'; 26 = 'DDR4'; 34 = 'DDR5' }
$ffMap   = @{ 8 = 'DIMM'; 12 = 'SODIMM' }
$ramRows = $mods | ForEach-Object {
    [pscustomobject]@{
        Slot   = $_.DeviceLocator
        SizeGB = [math]::Round($_.Capacity / 1GB, 1)
        Type   = $(if ($typeMap.ContainsKey([int]$_.SMBIOSMemoryType)) { $typeMap[[int]$_.SMBIOSMemoryType] } else { $_.SMBIOSMemoryType })
        Form   = $(if ($ffMap.ContainsKey([int]$_.FormFactor)) { $ffMap[[int]$_.FormFactor] } else { $_.FormFactor })
        MHz    = $_.ConfiguredClockSpeed
        Maker  = $_.Manufacturer
        Part   = ($_.PartNumber + '').Trim()
    }
}
Add-Section 'Memory' $ramRows
$totalGB = [math]::Round(($mods | Measure-Object Capacity -Sum).Sum / 1GB, 1)
$slots = if ($arr) { $arr.MemoryDevices } else { '?' }
$maxGB = if ($arr) { [math]::Round($arr.MaxCapacity / 1MB, 0) } else { '?' }
Add-Finding 'INFO' 'Memory' ("{0} GB in {1} of {2} slots (platform max about {3} GB)" -f $totalGB, $mods.Count, $slots, $maxGB)
if ($totalGB -lt $MinRamGB) { Add-Finding 'WARN' 'Memory' "Only $totalGB GB RAM (target at least $MinRamGB GB; change with -MinRamGB)." }
elseif ($mods.Count -ge 1 -and $slots -ne '?' -and $mods.Count -lt [int]$slots) { Add-Finding 'INFO' 'Memory' 'The BIOS reports a free RAM slot. Small and OEM boards often report this wrongly: check inside the case.' }
elseif ($slots -ne '?') { Add-Finding 'WARN' 'Memory' 'All RAM slots used: upgrade means replacing sticks.' }

$ramTypes = @($ramRows | ForEach-Object { "$($_.Type)" } | Sort-Object -Unique)
Add-Finding 'INFO' 'Memory' ("RAM generation: {0} at {1} MT/s, {2}." -f ($ramTypes -join '/'), ((@($ramRows | ForEach-Object { $_.MHz }) | Sort-Object -Unique) -join '/'), ((@($ramRows | ForEach-Object { $_.Form }) | Sort-Object -Unique) -join '/'))
$ramChannels = @($mods | ForEach-Object { if ("$($_.DeviceLocator) $($_.BankLabel)" -match 'Channel\s*-?([A-D])') { $Matches[1] } } | Sort-Object -Unique).Count
$singleChannel = ($mods.Count -eq 1)
if ($singleChannel) { Add-Finding 'INFO' 'Memory' 'One stick = single channel. A matching second stick would roughly double memory bandwidth.' }

# ---------------------------------------------------------------- RAM test
$ramCopy = $null
if ($nativeOk -and -not $SkipRamTest) {
    Step "RAM test ($RamMinutes min of write/verify patterns)"
    $freeMB = [math]::Floor((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1024)
    $wantMB = [int][math]::Min($freeMB * 0.75, $freeMB - 1024)
    if ($wantMB -lt 256) { Add-Finding 'INFO' 'Memory' "RAM test skipped: only $freeMB MB free. Close programs and re-run." }
    else {
        try {
            $ramCopy = [math]::Round([PcRam]::CopyGBps(), 1)
            $gotMB = [PcRam]::Allocate($wantMB)
            [int64]$ramErr = 0; $ramPass = 0; $limit = (Get-Date).AddMinutes($RamMinutes); $names = 'zeros', 'ones', 'AA', '55', 'address', 'random'
            do {
                for ($p = 0; $p -lt 6; $p++) { $e = [PcRam]::Pass($p, [uint64]($ramPass * 7919 + 1)); $ramErr += $e; if ($e) { Write-Host "  pattern $($names[$p]): $e errors" -ForegroundColor Red } }
                $ramPass++
                Write-Host "  pass $ramPass done, $gotMB MB, $ramErr errors"
            } while ((Get-Date) -lt $limit -and $ramErr -eq 0)
            Add-Section 'RAM test' ([pscustomobject]@{ TestedMB = $gotMB; InstalledGB = $totalGB; Passes = $ramPass; Patterns = ($names -join ', '); Errors = $ramErr; CopySpeedGBps = $ramCopy })
            if ($ramErr -gt 0) { Add-Finding 'FAIL' 'Memory' "$ramErr memory errors: the RAM (or its slot) is faulty." }
            else { Add-Finding 'OK' 'Memory' "RAM test: 0 errors in $ramPass pass(es) over $gotMB MB. The part used by Windows can't be tested here; run MemTest86+ overnight from USB for full proof." }
        } catch { Add-Finding 'WARN' 'Memory' "RAM test could not run: $($_.Exception.Message)" }
        finally { [PcRam]::Release() }
    }
}
try {
    $md = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results' } -MaxEvents 1 -ErrorAction Stop
    Add-Finding 'INFO' 'Memory' ("Last Windows Memory Diagnostic ({0:yyyy-MM-dd}): {1}" -f $md.TimeCreated, (($md.Message -split "`n")[0]).Trim())
} catch {}

# ---------------------------------------------------------------- Disks
Step 'Disks'
$diskRows = @()
# Models widely reported as SMR (shingled): poor for backups, RAID/ZFS and long writes.
$smrRe = 'WD10SPZX|WD20SPZX|WD20EFAX|WD40EFAX|WD60EFAX|WD20EZAZ|WD40EZAZ|WD60EZAZ|ST1000LM035|ST1000LM048|ST2000LM007|ST2000LM015|ST3000LM024|ST4000LM024|ST5000LM000|ST2000DM008|ST4000DM004|ST8000DM004'
$physDisks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
foreach ($d in $physDisks) {
    $rc = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
    $row = [pscustomobject]@{
        Name        = $d.FriendlyName
        Media       = $d.MediaType
        Bus         = $d.BusType
        SizeGB      = [math]::Round($d.Size / 1GB, 0)
        Health      = $d.HealthStatus
        Operational = ($d.OperationalStatus -join ',')
        TempC       = $rc.Temperature
        WearPct     = $rc.Wear
        PowerOnHrs  = $rc.PowerOnHours
        ReadErrTot  = $rc.ReadErrorsTotal
        ReadErrUnc  = $rc.ReadErrorsUncorrected
        WriteErrTot = $rc.WriteErrorsTotal
        Serial      = ($d.SerialNumber + '').Trim()
    }
    $diskRows += $row
    $n = $d.FriendlyName
    if ($d.HealthStatus -ne 'Healthy') { Add-Finding 'FAIL' "Disk $n" "Health status is $($d.HealthStatus)." }
    else { Add-Finding 'OK' "Disk $n" 'Windows reports Healthy.' }
    if ($rc) {
        if ($rc.ReadErrorsUncorrected -gt 0) { Add-Finding 'FAIL' "Disk $n" "$($rc.ReadErrorsUncorrected) uncorrected read errors." }
        if ($null -ne $rc.Wear -and $rc.Wear -ge 80) { Add-Finding 'WARN' "Disk $n" "SSD wear $($rc.Wear) percent used." }
        if ($rc.PowerOnHours -gt 30000) { Add-Finding 'WARN' "Disk $n" "$($rc.PowerOnHours) power-on hours (old drive)." }
        elseif ($rc.PowerOnHours) { Add-Finding 'INFO' "Disk $n" "$($rc.PowerOnHours) power-on hours." }
        if ($rc.Temperature -ge 55) { Add-Finding 'WARN' "Disk $n" "Running hot: $($rc.Temperature) C." }
    } elseif ($isAdmin) {
        Add-Finding 'INFO' "Disk $n" 'No reliability counters exposed; use smartctl or CrystalDiskInfo for this drive.'
    }
    if ($d.MediaType -eq 'HDD' -and $n -notmatch $smrRe) {
        Add-Finding 'WARN' "Disk $n" 'Spinning disk: look up the exact model for SMR (bad for backups). Model above.'
    }
    if ($n -match $smrRe) {
        Add-Finding 'WARN' "Disk $n" 'Model is commonly reported as SMR: slow on long writes, poor for backups/RAID/ZFS.'
    }
}
Add-Section 'Disks' $diskRows

# SMART via smartctl: next to the script, on PATH, or in the default install folder
$smart = $null
$smartCand = @()
if ($PSScriptRoot) { $smartCand += (Join-Path $PSScriptRoot 'smartctl.exe') }
$smartCmd = Get-Command smartctl -ErrorAction SilentlyContinue | Select-Object -First 1
if ($smartCmd) { $smartCand += $smartCmd.Source }
if ($env:ProgramFiles) { $smartCand += "$env:ProgramFiles\smartmontools\bin\smartctl.exe" }
foreach ($c in $smartCand) { if ($c -and (Test-Path $c)) { $smart = $c; break } }
$smartAttrs = @()
if ($smart) {
    Step 'SMART details and short self-test (about 2-3 minutes)'
    $devs = @(& $smart --scan 2>$null | ForEach-Object { ($_ -split ' ')[0] } | Where-Object { $_ })
    foreach ($dev in $devs) { $null = & $smart -t short $dev 2>&1 }
    if ($devs.Count) {
        $limit = (Get-Date).AddMinutes(6)
        do {
            Start-Sleep -Seconds 15
            $busy = $false
            foreach ($dev in $devs) {
                $c = (& $smart -c $dev 2>&1) | Out-String
                if ($c -match 'Self-test execution status:\s*\(\s*(\d+)\)' -and [int]$Matches[1] -ge 240) { $busy = $true }
                elseif ($c -match 'Self-test status:.*in progress') { $busy = $true }
            }
        } while ($busy -and (Get-Date) -lt $limit)
    }
    $smartOut = New-Object System.Text.StringBuilder
    foreach ($dev in $devs) {
        $txt = (& $smart -a $dev 2>&1) | Out-String
        [void]$smartOut.AppendLine("##### $dev"); [void]$smartOut.AppendLine($txt)
        $dn = $dev
        if ($txt -match '(?m)^(?:Device Model|Model Number):\s*(.+?)\s*$') { $dn = $Matches[1] }
        $area = "Disk $dn"
        $a = @{}
        foreach ($m in [regex]::Matches($txt, '(?m)^\s*(\d+)\s+(\S+)\s+0x[0-9a-fA-F]+\s+(\d+)\s+(\d+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\d+)(.*)$')) {
            $id = [int]$m.Groups[1].Value
            $a[$id] = [int64]$m.Groups[9].Value
            $smartAttrs += [pscustomobject]@{ Disk = $dn; ID = $id; Attribute = $m.Groups[2].Value; Value = $m.Groups[3].Value; Worst = $m.Groups[4].Value; Limit = $m.Groups[5].Value; Failed = $m.Groups[8].Value; Raw = ($m.Groups[9].Value + $m.Groups[10].Value).Trim() }
        }
        if ($txt -match 'overall-health self-assessment test result:\s*(\S+)') {
            if ($Matches[1] -match 'PASSED') { Add-Finding 'OK' $area 'SMART overall health: PASSED.' } else { Add-Finding 'FAIL' $area "SMART overall health: $($Matches[1])" }
        }
        $badAttr = 0
        foreach ($p in @(@(5, 'reallocated (replaced) sectors'), @(197, 'pending (unstable) sectors'), @(198, 'uncorrectable sectors'), @(187, 'reported uncorrectable errors'))) {
            if ($a.ContainsKey($p[0]) -and $a[$p[0]] -gt 0) { $badAttr++; Add-Finding 'FAIL' $area "$($a[$p[0]]) $($p[1])." }
        }
        if ($a.Count -and $badAttr -eq 0) { Add-Finding 'OK' $area 'Bad sectors per SMART: none (0 reallocated, 0 pending, 0 uncorrectable).' }
        if ($a[199] -gt 0) { Add-Finding 'WARN' $area "$($a[199]) CRC (link) errors in its lifetime: usually a cable/connector. It is only a problem if this number keeps rising." }
        if ($a[10] -gt 0) { Add-Finding 'WARN' $area "$($a[10]) spin retries: possible motor or power problem." }
        if ($txt -match '(?m)^\s*190\s+\S+\s+\S+\s+\d+\s+(\d+)\s+\d+\s.*In_the_past') { Add-Finding 'WARN' $area "Overheated in the past (reached about $(100 - [int]$Matches[1]) C). Give it airflow." }
        if ($txt -match 'Percentage Used:\s*(\d+)%') {
            if ([int]$Matches[1] -ge 80) { Add-Finding 'WARN' $area "SSD life used: $($Matches[1])%." } else { Add-Finding 'OK' $area "SSD life used: $($Matches[1])%." }
        }
        if ($txt -match 'Media and Data Integrity Errors:\s*([1-9][\d,]*)') { Add-Finding 'FAIL' $area "$($Matches[1]) media/data integrity errors." }
        if ($txt -match '(?m)^#\s*1\s+\S.*$') {
            $t1 = $Matches[0] -replace '\s+', ' '
            if ($t1 -match 'without error') { Add-Finding 'OK' $area 'Drive self-test (short) completed without error.' }
            elseif ($t1 -match 'read failure|servo|electrical|fail') { Add-Finding 'FAIL' $area "Drive self-test failed: $t1" }
            else { Add-Finding 'INFO' $area "Drive self-test: $t1" }
        } else { Add-Finding 'INFO' $area 'Drive self-test result is not reported by this drive.' }
    }
    $sections['SMART attributes'] = ($smartAttrs | Format-Table -AutoSize | Out-String -Width 220).TrimEnd()
    $sections['SMART raw (smartctl)'] = $smartOut.ToString()
} else {
    Add-Finding 'INFO' 'Tools' 'smartctl not found: disk health comes from Windows only. Install: winget install smartmontools.smartmontools'
}

# ---------------------------------------------------------------- Surface scan (read-only)
if ($nativeOk -and -not $SkipSurfaceScan) {
    $mode = if ($FullSurfaceScan) { 'FULL, every sector; can take hours on a big HDD' } else { "sample, up to $SurfaceMinutes min per disk" }
    Step "Disk surface scan for bad sectors ($mode, read-only)"
    $scanRows = @()
    foreach ($d in ($physDisks | Where-Object { $_.BusType -ne 'USB' })) {
        $n = $d.FriendlyName; $rd = $null
        try {
            $rd = New-Object PcDiskReader ([int]$d.DeviceId)
            [int64]$size = $d.Size; [int64]$read = 0; [int64]$bad = 0; $slow = 0; $vslow = 0; $max = 0.0; $err = ''; $offs = @(); $rates = @()
            $t0 = Get-Date; $lastMsg = $t0; $limit = $t0.AddMinutes($SurfaceMinutes)
            if ($FullSurfaceScan) { $parts = [int][math]::Ceiling($size / 1GB); [int64]$len = 1GB; [int64]$gap = 1GB }
            else { $parts = 1000; [int64]$len = 16MB; [int64]$gap = [math]::Floor(($size - 16MB) / 999 / 1MB) * 1MB }
            # visit samples in an even spread, so a time limit still covers the whole disk
            $order2 = if ($FullSurfaceScan) { 0..($parts - 1) } else { foreach ($o in 0, 5, 2, 7, 1, 6, 3, 8, 4, 9) { for ($i = $o; $i -lt $parts; $i += 10) { $i } } }
            $done = 0
            foreach ($i in $order2) {
                [int64]$start = $i * $gap
                if ($start -ge $size) { continue }
                $r = $rd.Scan($start, [math]::Min($len, $size - $start))
                $done++; $read += $r.BytesRead; $bad += $r.BadBlocks; $slow += $r.Slow; $vslow += $r.VerySlow
                if ($r.MaxMs -gt $max) { $max = $r.MaxMs }
                if ($r.BadOffsets.Count) { $offs += $r.BadOffsets }
                if ($r.Seconds -gt 0) { $rates += [pscustomobject]@{ Pos = $start / $size; MBps = $r.BytesRead / 1MB / $r.Seconds } }
                if ($r.Error) { $err = $r.Error; break }
                if (((Get-Date) - $lastMsg).TotalSeconds -ge 20) {
                    $lastMsg = Get-Date
                    Write-Host ("  {0}: {1:N0}% done, {2:N0} GB read, {3} bad blocks" -f $n, (100 * $done / $parts), ($read / 1GB), $bad)
                }
                if (-not $FullSurfaceScan -and (Get-Date) -gt $limit) { break }
            }
            $cover = [math]::Round(100 * $read / $size, 1)
            $fast = [math]::Round(($rates | Where-Object { $_.Pos -lt 0.1 } | Measure-Object MBps -Average).Average, 0)
            $inner = [math]::Round(($rates | Where-Object { $_.Pos -ge 0.9 } | Measure-Object MBps -Average).Average, 0)
            $scanRows += [pscustomobject]@{ Disk = $n; CoveredPct = $cover; ReadGB = [math]::Round($read / 1GB, 1); BadBlocks4K = $bad; Slow300ms = $slow; VerySlow1s = $vslow; SlowestMs = [math]::Round($max, 0); StartMBps = $fast; EndMBps = $inner; Minutes = [math]::Round(((Get-Date) - $t0).TotalMinutes, 1); BadAtByte = (($offs | Select-Object -First 10) -join ',') }
            if ($bad -gt 0) { Add-Finding 'FAIL' "Disk $n" "$bad unreadable 4 KB block(s) found in the surface scan ($cover% of the disk read)." }
            elseif ($err) { Add-Finding 'WARN' "Disk $n" "Surface scan stopped early at $cover%: $err" }
            elseif ("$($d.MediaType)" -eq 'HDD' -and ($read / 1MB / [math]::Max(1, ((Get-Date) - $t0).TotalSeconds)) -gt 200) { Add-Finding 'INFO' "Disk $n" "Surface scan: no read errors, but it ran faster than a laptop hard disk can physically read. The drive probably answered for empty (trimmed) areas without reading the platters, so this does not prove the surface is good. Run the drive's own long test: smartctl -t long" }
            elseif ($FullSurfaceScan) { Add-Finding 'OK' "Disk $n" "Full surface scan: no unreadable sectors ($cover% read)." }
            else { Add-Finding 'OK' "Disk $n" "Surface sample: no unreadable sectors in the $cover% that was read, spread across the disk. Use -FullSurfaceScan to read every sector." }
            if ($vslow -gt 0) { Add-Finding 'WARN' "Disk $n" "$vslow area(s) took over 1 second to read or needed a retry: possible weak sectors." }
        } catch { Add-Finding 'WARN' "Disk $n" "Surface scan could not run: $($_.Exception.Message)" }
        finally { if ($rd) { $rd.Dispose() } }
    }
    $sections['Disk surface scan (read-only)'] = ($scanRows | Format-List | Out-String -Width 200).Trim()
}

# ---------------------------------------------------------------- Disk speed
if (-not $SkipSpeedTest) {
    Step 'Disk write speed (1 GB test file per drive, deleted after)'
    $speedRows = @()
    $vols = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3'
    foreach ($v in $vols) {
        $sizeMB = 1024
        if ($v.FreeSpace -lt ($sizeMB * 3MB)) { continue }
        $path = Join-Path ($v.DeviceID + '\') ('pccheck_' + [guid]::NewGuid().ToString('N') + '.tmp')
        $buf = New-Object byte[] (1MB)
        (New-Object Random).NextBytes($buf)
        $speeds = @()
        try {
            $fs = New-Object IO.FileStream($path, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, [int]1MB, [IO.FileOptions]::WriteThrough)
            for ($c = 0; $c -lt ($sizeMB / 128); $c++) {
                $sw = [Diagnostics.Stopwatch]::StartNew()
                for ($i = 0; $i -lt 128; $i++) { $fs.Write($buf, 0, $buf.Length) }
                $fs.Flush()
                $sw.Stop()
                $speeds += [math]::Round(128 / $sw.Elapsed.TotalSeconds, 0)
            }
            $fs.Dispose()
        } catch {
            Add-Finding 'WARN' "Speed $($v.DeviceID)" "Test failed: $($_.Exception.Message)"
        } finally {
            if (Test-Path $path) { Remove-Item $path -Force -ErrorAction SilentlyContinue }
        }
        if ($speeds.Count) {
            $min = ($speeds | Measure-Object -Minimum).Minimum
            $avg = [math]::Round(($speeds | Measure-Object -Average).Average, 0)
            $speedRows += [pscustomobject]@{ Drive = $v.DeviceID; Label = $v.VolumeName; AvgMBps = $avg; SlowestChunkMBps = $min }
            if ($avg -lt 60) { Add-Finding 'WARN' "Speed $($v.DeviceID)" "Average write $avg MB/s is slow." }
            else { Add-Finding 'OK' "Speed $($v.DeviceID)" "Average write $avg MB/s (slowest chunk $min)." }
        }
    }
    Add-Section 'Disk write speed' $speedRows
}

# ---------------------------------------------------------------- Network
Step 'Network'
$nics = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)
$nicRows = $nics | ForEach-Object {
    [pscustomobject]@{ Name = $_.Name; Adapter = $_.InterfaceDescription; Status = $_.Status; LinkSpeed = $_.LinkSpeed; MAC = $_.MacAddress }
}
Add-Section 'Network adapters' $nicRows
$wired = @($nics | Where-Object { $_.InterfaceDescription -notmatch 'Wireless|Wi-?Fi|802\.11|Bluetooth|WLAN' })
if ($wired.Count -eq 0) { Add-Finding 'FAIL' 'Network' 'No wired Ethernet adapter found. Needed for a server.' }
else {
    Add-Finding 'OK' 'Network' ("Wired NIC: {0}" -f ($wired[0].InterfaceDescription))
    $up = @($wired | Where-Object { $_.Status -eq 'Up' })
    if ($up.Count -eq 0) { Add-Finding 'INFO' 'Network' 'No cable plugged in during the test: link speed not checked. Plug in a LAN cable and re-run if possible.' }
    elseif ($up[0].LinkSpeed -match 'Mbps' -and $up[0].LinkSpeed -notmatch '1000|2500') { Add-Finding 'WARN' 'Network' "Linked at $($up[0].LinkSpeed) (cable or port issue?)." }
    else { Add-Finding 'OK' 'Network' "Linked at $($up[0].LinkSpeed)." }
}

$nicErr = @($nics | Where-Object { $_.Status -eq 'Up' } | Get-NetAdapterStatistics -ErrorAction SilentlyContinue)
foreach ($s in $nicErr) {
    $ne = [int64]$s.ReceivedPacketErrors + [int64]$s.OutboundPacketErrors
    if ($ne -gt 0) { Add-Finding 'WARN' 'Network' "$($s.Name): $ne packet errors since boot (cable or port?)." } else { Add-Finding 'OK' 'Network' "$($s.Name): 0 packet errors since boot." }
}
try {
    $gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object RouteMetric | Select-Object -First 1).NextHop
    $pg = New-Object Net.NetworkInformation.Ping; $lost = 0; $rtt = @()
    for ($i = 0; $i -lt 100; $i++) { $rp = $pg.Send($gw, 1000); if ("$($rp.Status)" -eq 'Success') { $rtt += $rp.RoundtripTime } else { $lost++ }; Start-Sleep -Milliseconds 50 }
    $avgR = [math]::Round(($rtt | Measure-Object -Average).Average, 1)
    if ($lost -gt 2) { Add-Finding 'WARN' 'Network' "$lost of 100 pings to the router were lost." } else { Add-Finding 'OK' 'Network' "Router ping: $lost of 100 lost, average $avgR ms." }
} catch { Add-Finding 'INFO' 'Network' 'Router ping test skipped (no default route).' }

# ---------------------------------------------------------------- Ports and devices
Step 'Ports and devices'
$pnp = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)
$codes = @{ 1 = 'not configured'; 10 = 'cannot start'; 12 = 'resource conflict'; 22 = 'disabled'; 24 = 'not present or not working'; 28 = 'driver missing'; 31 = 'not working properly'; 43 = 'reported a hardware problem' }
$badDev = @($pnp | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 0 -and $_.ConfigManagerErrorCode -ne 45 })
foreach ($b in $badDev) {
    $code = [int]$b.ConfigManagerErrorCode; $ct = if ($codes.ContainsKey($code)) { $codes[$code] } else { 'see Device Manager' }
    $st = if ($code -eq 43 -or $code -eq 10) { 'WARN' } else { 'INFO' }
    Add-Finding $st 'Devices' "$($b.Name): code $code, $ct."
}
if ($badDev.Count -eq 0) { Add-Finding 'OK' 'Devices' "All $($pnp.Count) devices report working in Device Manager." }
Add-Section 'Devices with problems' ($badDev | Select-Object Name, ConfigManagerErrorCode, PNPClass)
$portRows = @($pnp | Where-Object { $_.PNPClass -in 'USB', 'Ports', 'Media', 'AudioEndpoint', 'Image', 'Camera', 'Bluetooth', 'HIDClass', 'Monitor', 'Net' -and $_.Name -notmatch 'WAN Miniport|Kernel Debug' } | Sort-Object PNPClass, Name | Select-Object PNPClass, Name, Status)
$sections['Ports and connected devices'] = ($portRows | Format-Table -AutoSize | Out-String -Width 200).TrimEnd()
Add-Section 'Board connectors (from the BIOS, often generic)' (Get-CimInstance Win32_PortConnector -ErrorAction SilentlyContinue | Select-Object ExternalReferenceDesignator, InternalReferenceDesignator, PortType)
$vt = @{ 0 = 'VGA'; 4 = 'DVI'; 5 = 'HDMI'; 6 = 'LVDS'; 10 = 'DisplayPort'; 11 = 'eDP (built-in)' }
try {
    foreach ($m in @(Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorConnectionParams -ErrorAction Stop)) {
        $vo = [int64]$m.VideoOutputTechnology; $vn = if ($vo -le 11 -and $vt.ContainsKey([int]$vo)) { $vt[[int]$vo] } else { "type $vo" }
        Add-Finding 'OK' 'Devices' "Monitor connected through $vn."
    }
} catch {}
if ($PortsTested) { Add-Finding 'OK' 'Devices' "Ports tested by hand: $PortsTested" }
else { Add-Finding 'INFO' 'Devices' 'Software only sees ports that have something plugged in. Try each port by hand, then re-run with -PortsTested "what you tried".' }

# ---------------------------------------------------------------- Clock / CMOS battery
# Windows cannot read the coin cell's voltage on most boards. A clock that is wrong or jumps is the software clue.
Step 'Clock and CMOS battery'
$clockOff = $null; $clockSrc = ''
try {
    $w = (w32tm /stripchart /computer:time.windows.com /samples:3 /period:1 /dataonly 2>$null) | Out-String
    $wm = [regex]::Matches($w, ',\s*([+-]\d+[\.,]\d+)s')
    if ($wm.Count) { $clockOff = [double]($wm[$wm.Count - 1].Groups[1].Value -replace ',', '.'); $clockSrc = 'time.windows.com' }
} catch {}
if ($null -eq $clockOff) {
    try {
        $rsp = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 8
        $clockOff = ([DateTimeOffset]::Parse("$($rsp.Headers['Date'])", [Globalization.CultureInfo]::InvariantCulture).UtcDateTime - [DateTime]::UtcNow).TotalSeconds; $clockSrc = 'internet time (web)'
    } catch {}
}
$clockJumps = @()
try {
    $clockJumps = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-General'; Id = 1 } -MaxEvents 300 -ErrorAction Stop | ForEach-Object {
        $new = $_.Properties[0].Value; $old = $_.Properties[1].Value
        if ($new -is [datetime] -and $old -is [datetime]) { $j = ($new - $old).TotalMinutes; if ([math]::Abs($j) -ge 5) { [pscustomobject]@{ OldTime = $old; NewTime = $new; JumpMinutes = [math]::Round($j, 1) } } }
    } | Select-Object -First 15)
} catch {}
$bigJumps = @($clockJumps | Where-Object { [math]::Abs($_.JumpMinutes) -ge 43200 }).Count
$timeSvc = Get-Service w32time -ErrorAction SilentlyContinue
Add-Section 'Clock' ([pscustomobject]@{ PcTimeUtc = [DateTime]::UtcNow; TimeZone = [TimeZoneInfo]::Local.Id; ClockIsSlowBySeconds = $(if ($null -ne $clockOff) { [math]::Round($clockOff, 1) } else { 'unknown' }); ComparedWith = $clockSrc; WindowsTimeService = "$($timeSvc.Status)" })
if ($clockJumps.Count) { Add-Section 'Clock corrections of 5 minutes or more' $clockJumps }
if ($bigJumps) { Add-Finding 'WARN' 'CMOS battery' "The clock was corrected by a month or more $bigJumps time(s): the CMOS battery is probably dead or was removed." }
if ($null -eq $clockOff) { Add-Finding 'INFO' 'CMOS battery' 'Clock accuracy not checked: no internet time available.' }
elseif ([math]::Abs($clockOff) -gt 120) { Add-Finding 'WARN' 'CMOS battery' ("The clock is {0:N0} minutes {1}. Possible weak CMOS battery, or just time sync being off. Do the unplug test below." -f ([math]::Abs($clockOff) / 60), $(if ($clockOff -gt 0) { 'slow' } else { 'fast' })) }
elseif (-not $bigJumps) { Add-Finding 'INFO' 'CMOS battery' ("Clock is within {0:N0} seconds of internet time now, but it may just have been synced. The battery itself is not tested." -f [math]::Ceiling([math]::Abs($clockOff))) }
Add-Finding 'INFO' 'CMOS battery' 'Real test: set the BIOS clock, shut down, unplug the power for 30+ minutes, then check the BIOS clock. If it reset or fell behind, replace the coin cell (usually a CR2032). A new cell measures about 3.0-3.3 V; replace below about 2.8 V.'

# ---------------------------------------------------------------- Small details
Step 'Small details'
$small = [ordered]@{}
function Try-Small([string]$name, [scriptblock]$b) { try { $v = "$(& $b)".Trim(); if ($v) { $small[$name] = $v } } catch {} }
Try-Small 'BIOS age (years)' { [math]::Round(((Get-Date) - $bios.ReleaseDate).TotalDays / 365, 1) }
Try-Small 'CPU stepping / id' { $cpu.Description }
Try-Small 'CPU microcode' { $x = (Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -ErrorAction Stop).'Update Revision'; if ($x -is [byte[]]) { '0x' + ((@($x | Where-Object { $true })[($x.Length - 1)..0] | ForEach-Object { $_.ToString('X2') }) -join '').TrimStart('0') } }
Try-Small 'CPU voltage reported' { if ($cpu.CurrentVoltage -gt 0 -and $cpu.CurrentVoltage -lt 128) { "$($cpu.CurrentVoltage / 10) V (often a fixed BIOS value)" } }
Try-Small 'Fans visible to Windows' { @(Get-CimInstance Win32_Fan -ErrorAction Stop).Count }
Try-Small 'Voltage sensors' { $v = @(Get-CimInstance Win32_VoltageProbe -ErrorAction Stop | Where-Object { $_.CurrentReading }); if ($v.Count) { ($v | ForEach-Object { "$($_.Description)=$($_.CurrentReading / 1000)V" }) -join '; ' } else { 'none exposed' } }
Try-Small 'Expansion slots (BIOS list)' { (@(Get-CimInstance Win32_SystemSlot -ErrorAction Stop) | ForEach-Object { "$($_.SlotDesignation):$(if ($_.CurrentUsage -eq 4) { 'used' } elseif ($_.CurrentUsage -eq 3) { 'free' } else { '?' })" }) -join '; ' }
Try-Small 'Storage controllers' { (@(Get-CimInstance Win32_IDEController -ErrorAction Stop) + @(Get-CimInstance Win32_SCSIController -ErrorAction Stop) | ForEach-Object { $_.Name }) -join '; ' }
Try-Small 'USB controllers' { (@(Get-CimInstance Win32_USBController -ErrorAction Stop) | ForEach-Object { $_.Name }) -join '; ' }
Try-Small 'SSD TRIM' { $t = (fsutil behavior query DisableDeleteNotify 2>$null) | Out-String; if ($t -match 'NTFS DisableDeleteNotify\s*=\s*0' -or $t -match '^DisableDeleteNotify\s*=\s*0') { 'on' } elseif ($t -match '=\s*1') { 'OFF' } }
Try-Small 'Power plan' { $t = (powercfg /getactivescheme 2>$null) | Out-String; if ($t -match '\(([^)]+)\)') { $Matches[1] } }
Try-Small 'Page file' { (@(Get-CimInstance Win32_PageFileUsage -ErrorAction Stop) | ForEach-Object { "$($_.Name) $($_.AllocatedBaseSize) MB, peak $($_.PeakUsage) MB" }) -join '; ' }
Try-Small 'Last boot took (seconds)' { $e = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 1 -ErrorAction Stop; $x = [xml]$e.ToXml(); $ms = ($x.Event.EventData.Data | Where-Object { $_.Name -eq 'BootTime' }).'#text'; [math]::Round([int64]$ms / 1000, 0) }
Try-Small 'Power-on hours / starts per disk' { ($smartAttrs | Where-Object { $_.ID -in 9, 12 } | Group-Object Disk | ForEach-Object { "$($_.Name): " + (($_.Group | Sort-Object ID | ForEach-Object { ($_.Raw -split ' ')[0] }) -join ' h, ') + ' starts' }) -join '; ' }
Try-Small 'Partitions with data' { (@(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop) | ForEach-Object { "$($_.DeviceID) $([math]::Round(($_.Size - $_.FreeSpace) / 1GB, 1)) of $([math]::Round($_.Size / 1GB, 0)) GB used" }) -join '; ' }
$sections['Small details'] = (($small.Keys | ForEach-Object { '{0,-34} {1}' -f $_, $small[$_] }) -join "`r`n")
if ($small['SSD TRIM'] -eq 'OFF') { Add-Finding 'WARN' 'Storage' 'SSD TRIM is off: the SSD will slow down over time. Turn it on with: fsutil behavior set DisableDeleteNotify 0' }

# ---------------------------------------------------------------- Event logs
Step 'Event logs (last 30 days)'
$since = (Get-Date).AddDays(-30)
function Count-Events($filter) {
    try { @(Get-WinEvent -FilterHashtable $filter -ErrorAction Stop).Count } catch { 0 }
}
$k41  = Count-Events @{ LogName = 'System'; Id = 41; ProviderName = 'Microsoft-Windows-Kernel-Power'; StartTime = $since }
$bug  = Count-Events @{ LogName = 'System'; Id = 1001; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; StartTime = $since }
$whea = Count-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $since }
$dskE = Count-Events @{ LogName = 'System'; ProviderName = 'disk'; Level = 1, 2, 3; StartTime = $since }
$ntfs = Count-Events @{ LogName = 'System'; ProviderName = 'Ntfs'; Level = 1, 2; StartTime = $since }
Add-Section 'Event counts (30 days)' ([pscustomobject]@{
    UnexpectedShutdowns_KernelPower41 = $k41
    BlueScreens_BugCheck = $bug
    HardwareErrors_WHEA = $whea
    DiskErrors = $dskE
    NtfsErrors = $ntfs
})
if ($k41 -gt 0) {
    $k41Rows = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 41; ProviderName = 'Microsoft-Windows-Kernel-Power'; StartTime = $since } -ErrorAction SilentlyContinue | ForEach-Object {
        $bc = [int64]$_.Properties[0].Value
        [pscustomobject]@{ When = $_.TimeCreated; BugcheckCode = $bc; Meaning = $(if ($bc) { 'crashed (blue screen)' } else { 'power lost, reset, or froze' }) }
    })
    Add-Section 'Unexpected shutdowns' $k41Rows
}
if ($k41 -gt 0)  { Add-Finding 'WARN' 'Stability' "$k41 unexpected shutdown(s) logged (power loss, overheating or crashes)." } else { Add-Finding 'OK' 'Stability' 'No unexpected shutdowns logged.' }
if ($bug -gt 0)  { Add-Finding 'WARN' 'Stability' "$bug blue screen(s) logged." }
if ($whea -gt 0) { Add-Finding 'FAIL' 'Stability' "$whea WHEA hardware error(s) logged (CPU/RAM/PCIe faults)." }
if ($dskE -gt 0 -or $ntfs -gt 0) { Add-Finding 'WARN' 'Disk' "Disk/NTFS errors logged: disk $dskE, ntfs $ntfs." }

# ---------------------------------------------------------------- CPU speed + stress
$perfMax = $null; $boostLimit = $null; $tempStuck = $false; $st1 = $null
$hasTurbo = $cpu.Name -match 'i[579]-|i3-(9|1\d)\d{2,3}|Ryzen|Ultra|Xeon'
try {
    $pc = (powercfg /query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 2>$null) | Out-String
    $hex = [regex]::Matches($pc, '0x([0-9a-fA-F]{8})')
    if ($hex.Count -ge 2) { $boostLimit = [Convert]::ToInt32($hex[$hex.Count - 2].Groups[1].Value, 16) }
} catch {}
function Read-Perf { try { [math]::Round((Get-Counter '\Processor Information(_Total)\% Processor Performance' -ErrorAction Stop).CounterSamples[0].CookedValue, 0) } catch { $null } }
if ($nativeOk -and -not $SkipStress) {
    Step "CPU speed and stress ($StressMinutes min)"
    $st1 = [math]::Round([PcCpu]::SingleThread(5), 1)
    $n = [Environment]::ProcessorCount
    $samples = @(); $lastU = 0; $lastT = Get-Date
    # one busy thread first: this is where turbo should be highest
    [PcCpu]::Start(1); Start-Sleep -Seconds 3; $perfOne = Read-Perf; [PcCpu]::Stop()
    [PcCpu]::Start($n)
    $lastT = Get-Date; $end = $lastT.AddMinutes($StressMinutes)
    try {
        while ((Get-Date) -lt $end) {
            Start-Sleep -Seconds 10
            $tC = $null
            try { $tC = [math]::Round((Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Measure-Object CurrentTemperature -Maximum).Maximum / 10 - 273.15, 0) } catch {}
            $perf = Read-Perf
            $u = [PcCpu]::Units(); $now = Get-Date
            $rate = [math]::Round(($u - $lastU) / ($now - $lastT).TotalSeconds, 1); $lastU = $u; $lastT = $now
            $mhz = if ($perf) { [math]::Round($cpu.MaxClockSpeed * $perf / 100, 0) } else { $null }
            $samples += [pscustomobject]@{ Time = $now.ToString('HH:mm:ss'); RealMHz = $mhz; PerfPct = $perf; WorkPerSec = $rate; TempC = $tC }
            Write-Host ("  {0}  {1} MHz ({2}% of base)  work {3}/s  temp {4}" -f $samples[-1].Time, $mhz, $perf, $rate, $tC)
        }
    } finally { [PcCpu]::Stop() }
    $cpuErr = [PcCpu]::Errors()
    $sections['CPU stress samples'] = ($samples | Format-Table -AutoSize | Out-String -Width 200).TrimEnd()
    if ($cpuErr -gt 0) { Add-Finding 'FAIL' 'CPU' "$cpuErr wrong calculation(s) under load: unstable CPU, RAM or power." }
    else { Add-Finding 'OK' 'CPU' "Every calculation was correct during $StressMinutes min of full load on $n threads." }
    $perfs = @(@($perfOne) + @($samples | ForEach-Object { $_.PerfPct }) | Where-Object { $_ })
    if ($perfs.Count) {
        $perfMax = ($perfs | Measure-Object -Maximum).Maximum
        if ($perfMax -le 102 -and $hasTurbo) { Add-Finding 'WARN' 'CPU' "Turbo Boost never engaged: stuck at base speed ($($cpu.MaxClockSpeed) MHz), even with one busy core." }
        elseif ($perfMax -gt 102) { Add-Finding 'OK' 'CPU' "Turbo works: reached $perfMax% of base (about $([math]::Round($cpu.MaxClockSpeed * $perfMax / 100)) MHz)." }
    }
    Add-Section 'CPU speed' ([pscustomobject]@{ SingleThreadWorkPerSec = $st1; AllThreadsWorkPerSec = [math]::Round(($samples | Measure-Object WorkPerSec -Average).Average, 1); OneCorePerfPct = $perfOne; HighestPerfPct = $perfMax; WindowsMaxProcessorState = $boostLimit; WrongResults = $cpuErr })
    if ($samples.Count -ge 6) {
        $k = [math]::Max(2, [math]::Floor($samples.Count / 4))
        $first = ($samples | Select-Object -First $k | Measure-Object WorkPerSec -Average).Average
        $lastA = ($samples | Select-Object -Last $k | Measure-Object WorkPerSec -Average).Average
        if ($lastA -lt 0.8 * $first) { Add-Finding 'WARN' 'Thermals' ("Speed fell {0}% during the stress test: likely overheating or a power limit." -f [math]::Round(100 - 100 * $lastA / $first)) }
        else { Add-Finding 'OK' 'Thermals' 'Speed stayed steady for the whole stress test (no throttling).' }
    }
    $temps = @($samples | Where-Object { $null -ne $_.TempC } | ForEach-Object { $_.TempC })
    $uniq = @($temps | Sort-Object -Unique)
    if ($temps.Count -ge 6 -and $uniq.Count -eq 1) { $tempStuck = $true; Add-Finding 'INFO' 'Thermals' "The temperature sensor is stuck at $($uniq[0]) C, so it is ignored. Read the real CPU temperature with HWiNFO or Linux 'sensors'." }
    elseif ($temps.Count) {
        $tmax = ($temps | Measure-Object -Maximum).Maximum
        if ($tmax -ge 95) { Add-Finding 'FAIL' 'Thermals' "Hit $tmax C under load." }
        elseif ($tmax -ge 85) { Add-Finding 'WARN' 'Thermals' "Reached $tmax C under load." }
        else { Add-Finding 'OK' 'Thermals' "Peak $tmax C under load (board sensor, may not be the CPU itself)." }
    } else { Add-Finding 'INFO' 'Thermals' 'No temperature sensor exposed to Windows. Check with HWiNFO or in the BIOS.' }
}

# ---------------------------------------------------------------- Summary
Step 'Summary'
$bigDisk = $physDisks | Sort-Object Size -Descending | Select-Object -First 1
if ($bigDisk) {
    Add-Finding 'INFO' 'Storage' ("Largest disk: {0}, {1} GB, {2}" -f $bigDisk.FriendlyName, [math]::Round($bigDisk.Size / 1GB, 0), $bigDisk.MediaType)
}
Add-Finding 'INFO' 'Manual' 'Still check by hand: screen, keyboard, trackpad, speakers, ports, webcam, hinges, fan noise, boots/charges on the seller charger, BIOS password. For a server also: boot from USB, power-on after AC loss. See README.md.'

# ---------------------------------------------------------------- Hardware inventory
# Built-in Windows cmdlets only (no downloads). Anything that cannot be read is listed with how to fix it.
Step 'Hardware inventory'
$inv = New-Object System.Collections.Generic.List[string]
$gaps = New-Object System.Collections.Generic.List[string]
function InvAdd([string]$group, [string]$key, $val) {
    $v = ("$val").Trim()
    if ($v) { $inv.Add(("{0}`t{1}`t{2}" -f $group, $key, $v)) }
}
function Try-Inv([string]$what, [string]$fix, [scriptblock]$block) {
    try { & $block } catch { $gaps.Add("$what`t$fix  ($($_.Exception.Message))") }
}
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { $gaps.Add("Some details (BitLocker, TPM, Secure Boot)`tRight-click PowerShell > Run as administrator, then run the script again") }

Try-Inv 'System model / BIOS' 'Needs WMI/CIM access: run as administrator' {
    $csp = Get-CimInstance Win32_ComputerSystemProduct
    $bios = Get-CimInstance Win32_BIOS
    $bb = Get-CimInstance Win32_BaseBoard
    $enc = Get-CimInstance Win32_SystemEnclosure
    InvAdd 'System' 'Manufacturer' $cs.Manufacturer
    InvAdd 'System' 'Model' $cs.Model
    InvAdd 'System' 'SKU / part number' $cs.SystemSKUNumber
    InvAdd 'System' 'Product version' $csp.Version
    InvAdd 'System' 'Serial number' $bios.SerialNumber
    InvAdd 'System' 'Chassis type' (($enc.ChassisTypes) -join ',')
    InvAdd 'System' 'Asset tag' $enc.SMBIOSAssetTag
    InvAdd 'Board' 'Board' ("{0} {1} {2}" -f $bb.Manufacturer, $bb.Product, $bb.Version)
    InvAdd 'BIOS' 'Vendor' $bios.Manufacturer
    InvAdd 'BIOS' 'Version' $bios.SMBIOSBIOSVersion
    InvAdd 'BIOS' 'Date' $bios.ReleaseDate
}
Try-Inv 'Boot mode / Secure Boot' 'Run as administrator on a UEFI machine' {
    $fw = (Get-ComputerInfo -Property BiosFirmwareType -ErrorAction Stop).BiosFirmwareType
    InvAdd 'BIOS / lock' 'Boot mode' $fw
    try { InvAdd 'BIOS / lock' 'Secure Boot' $(if (Confirm-SecureBootUEFI) { 'enabled' } else { 'disabled' }) }
    catch { InvAdd 'BIOS / lock' 'Secure Boot' 'not supported (legacy BIOS) or needs administrator' }
}
Try-Inv 'TPM' 'Run as administrator' {
    $t = Get-Tpm -ErrorAction Stop
    InvAdd 'BIOS / lock' 'TPM' ("present={0} ready={1}" -f $t.TpmPresent, $t.TpmReady)
}
Try-Inv 'BitLocker' 'Run as administrator' {
    $bl = @(Get-BitLockerVolume -ErrorAction Stop | Where-Object ProtectionStatus -eq 'On')
    if ($bl.Count) { InvAdd 'BIOS / lock' 'BitLocker' ("ON for: " + (($bl | ForEach-Object MountPoint) -join ', ') + ' (ask the seller to decrypt)') }
    else { InvAdd 'BIOS / lock' 'BitLocker' 'not protecting any volume' }
}
InvAdd 'BIOS / lock' 'BIOS/UEFI setup password' 'CANNOT be read by software. Check by hand: press F2/Del/F10 at power-on. If it asks for a password, ask the seller to remove it.'
InvAdd 'BIOS / lock' 'Boot menu / USB boot' 'check by hand: can you boot a USB stick (F12/Esc)? A locked boot order blocks installing Proxmox or Linux.'
$virtNow = [bool]($cs.HypervisorPresent -or $cpu.VirtualizationFirmwareEnabled)
InvAdd 'BIOS / lock' 'CPU virtualization' $(if ($virtNow) { 'enabled' } else { 'off (enable in BIOS) or unsupported' })
Try-Inv 'CPU' 'Needs WMI/CIM access' {
    InvAdd 'CPU' 'Model' $cpu.Name
    InvAdd 'CPU' 'Cores / threads' ("{0} / {1}" -f $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors)
    InvAdd 'CPU' 'Max clock MHz' $cpu.MaxClockSpeed
    InvAdd 'CPU' 'L2 / L3 cache KB' ("{0} / {1}" -f $cpu.L2CacheSize, $cpu.L3CacheSize)
    InvAdd 'CPU' 'Socket' $cpu.SocketDesignation
}
Try-Inv 'RAM modules' 'Needs WMI/CIM access' {
    foreach ($m in @(Get-CimInstance Win32_PhysicalMemory)) {
        InvAdd 'Memory' ("Module " + $m.DeviceLocator) ("{0} GB | {1} | {2} MHz | {3} | PN {4}" -f [math]::Round($m.Capacity / 1GB, 0), $(if ($typeMap.ContainsKey([int]$m.SMBIOSMemoryType)) { $typeMap[[int]$m.SMBIOSMemoryType] } else { 'type ?' }), $m.ConfiguredClockSpeed, $m.Manufacturer, ($m.PartNumber -replace '\s+$', ''))
    }
    $arr = Get-CimInstance Win32_PhysicalMemoryArray | Select-Object -First 1
    if ($arr) { InvAdd 'Memory' 'Max supported' ("{0} GB, {1} slots" -f [math]::Round($arr.MaxCapacity / 1MB, 0), $arr.MemoryDevices) }
}
Try-Inv 'Disk models / firmware' 'Run as administrator' {
    foreach ($d in @(Get-PhysicalDisk -ErrorAction Stop)) {
        InvAdd 'Storage' $d.FriendlyName ("{0} GB | {1} | {2} | firmware {3} | serial {4}" -f [math]::Round($d.Size / 1e9, 0), $d.MediaType, $d.BusType, $d.FirmwareVersion, ($d.SerialNumber -replace '\s+$', ''))
    }
}
Try-Inv 'GPU' 'Needs WMI/CIM access' {
    foreach ($g in @($gpu)) { InvAdd 'GPU' $g.Name ("driver {0} | VRAM {1} MB | {2}" -f $g.DriverVersion, [math]::Round($g.AdapterRAM / 1MB, 0), $g.VideoModeDescription) }
}
Try-Inv 'Network adapters' 'Needs the NetAdapter module (Windows 8+)' {
    foreach ($n in @(Get-NetAdapter -Physical -ErrorAction Stop)) { InvAdd 'Network' $n.Name ("{0} | {1} | link {2} | MAC {3}" -f $n.InterfaceDescription, $n.Status, $n.LinkSpeed, $n.MacAddress) }
}
Try-Inv 'Battery' 'Laptop only' {
    foreach ($b in @(Get-CimInstance Win32_Battery)) { InvAdd 'Battery' $b.Name ("charge {0}% | status {1}" -f $b.EstimatedChargeRemaining, $b.BatteryStatus) }
}
Try-Inv 'Monitors' 'Needs WMI/CIM access' {
    foreach ($m in @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -ErrorAction Stop)) {
        InvAdd 'Display' 'Monitor' (([char[]]$m.UserFriendlyName | Where-Object { $_ -ne 0 }) -join '')
    }
}
if (-not $smart) { $gaps.Add("smartctl (deeper SMART data than Windows reports)`tInstall: winget install smartmontools.smartmontools") }
Add-Finding 'INFO' 'Inventory' ("Collected {0} hardware facts; {1} item(s) could not be read (see the report)." -f $inv.Count, $gaps.Count)

# ---------------------------------------------------------------- Suitability by role
# Rough 0-5 guide per role from what was measured. A screen, not a promise.
Step 'Suitability by role'
$healthFails = @($findings | Where-Object Status -eq 'FAIL').Count
$thr = [int]$cpu.NumberOfLogicalProcessors
$ram = $totalGB
$diskN = @($physDisks).Count
$ssdN = @($physDisks | Where-Object { $_.MediaType -eq 'SSD' }).Count
$bigGB = 0; $totGB = 0
if ($diskN) {
    $bigGB = [math]::Round((($physDisks | Measure-Object Size -Maximum).Maximum) / 1e9)
    $totGB = [math]::Round((($physDisks | Measure-Object Size -Sum).Sum) / 1e9)
}
$smrN = @($physDisks | Where-Object { $_.FriendlyName -match $smrRe }).Count
$hasNic = (@($wired).Count -gt 0)
$gpuNames = ($gpu | ForEach-Object { $_.Name }) -join ' '
$igpu = $gpuNames -match 'Intel'
$dgpu = $gpuNames -match 'NVIDIA|Radeon|AMD'
$virtOn = [bool]($cs.HypervisorPresent -or $cpu.VirtualizationFirmwareEnabled)
$isX86 = $env:PROCESSOR_ARCHITECTURE -match 'AMD64|x86'
$power = 'typical'
if ($cpu.Name -match '\d[TU]\b|Celeron|Pentium|Atom|\sN\d{2,3}\b') { $power = 'low' }
elseif ($cpu.Name -match 'Xeon|\d{4,5}K|HX|Threadripper') { $power = 'high' }

$roles = New-Object System.Collections.Generic.List[object]
function New-Role([string]$name, [int]$base) { [pscustomobject]@{ Name = $name; Score = $base; Why = (New-Object System.Collections.Generic.List[string]) } }
function Adj($r, [int]$d, [string]$why) { $r.Score += $d; if ($why) { $r.Why.Add($why) } }
function Note($r, [string]$why) { $r.Why.Add($why) }
function Finish($r) {
    $s = [math]::Max(0, [math]::Min(5, $r.Score))
    if ($healthFails -gt 0 -and $s -gt 1) { $s = 1; $r.Why.Add('capped: the health checks above have FAIL(s)') }
    $r.Score = [int]$s
    $roles.Add($r)
}

$r = New-Role 'Proxmox / VM host' 3
if (-not $isX86) { $r.Score = 0; Note $r 'Proxmox VE needs an x86-64 CPU' }
else {
    if (-not $virtOn) { Adj $r -2 'virtualization is OFF (try enabling it in the BIOS)' }
    if ($thr -ge 6) { Adj $r 1 "$thr threads" } elseif ($thr -lt 4) { Adj $r -2 "only $thr threads" } else { Note $r "$thr threads" }
    if ($ram -ge 15) { Adj $r 1 "$ram GB RAM" } elseif ($ram -lt 7) { Adj $r -2 "only $ram GB RAM" } else { Note $r "$ram GB RAM (16+ is comfortable)" }
    if (-not $hasNic) { Adj $r -2 'no wired NIC' }
    if ($diskN -gt 0 -and $ssdN -eq 0) { Adj $r -1 'no SSD seen: VMs are slow on a spinning disk' }
    if ($power -eq 'low') { Note $r 'low-power CPU: cheap to run 24/7' }
}
Finish $r

$r = New-Role 'Backup server' 3
if ($ram -lt 3.5) { Adj $r -2 'under 4 GB RAM' } elseif ($ram -lt 7) { Adj $r -1 'under 8 GB RAM' } elseif ($ram -ge 15) { Adj $r 1 "$ram GB RAM" }
if (-not $hasNic) { Adj $r -2 'no wired NIC' }
if ($bigGB -ge 1000) { Adj $r 1 "$bigGB GB disk for the datastore" }
elseif ($bigGB -gt 0 -and $bigGB -lt 500) { Adj $r -2 "largest disk is only $bigGB GB" }
elseif ($bigGB -eq 0) { Note $r 'disk size unknown' }
if ($smrN -gt 0) { Adj $r -2 'SMR disk(s): backups and verify jobs crawl' }
if ($thr -lt 2) { Adj $r -1 'single-thread CPU' }
if ($ssdN -gt 0) { Note $r 'SSD present for the OS' }
if ($power -eq 'low') { Note $r 'low-power CPU: cheap to run 24/7' }
Finish $r

$r = New-Role 'NAS / file server' 3
if (-not $hasNic) { Adj $r -2 'no wired NIC' }
if ($ram -lt 3.5) { Adj $r -2 'under 4 GB RAM' }
if ($diskN -ge 2) { Adj $r 1 "$diskN disks already" }
if ($totGB -ge 2000) { Adj $r 1 "$totGB GB total storage" } elseif ($totGB -gt 0 -and $totGB -lt 500) { Adj $r -2 "only $totGB GB storage" }
if ($smrN -gt 0) { Adj $r -1 'SMR disk(s): bad for RAID/ZFS and big copies' }
Note $r 'spare drive bays/SATA ports cannot be detected: check the chassis'
Finish $r

$r = New-Role 'Docker / home services' 3
if ($thr -ge 4) { Adj $r 1 "$thr threads" } elseif ($thr -lt 2) { Adj $r -2 'single-thread CPU' }
if ($ram -ge 7) { Adj $r 1 "$ram GB RAM" } elseif ($ram -lt 3.5) { Adj $r -2 'under 4 GB RAM' }
if ($diskN -gt 0 -and $ssdN -eq 0) { Adj $r -1 'no SSD seen' }
if (-not $hasNic) { Adj $r -1 'no wired NIC (Wi-Fi works but is less reliable)' }
if ($power -eq 'low') { Note $r 'low-power CPU: cheap to run 24/7' }
Finish $r

$r = New-Role 'Media server' 2
if ($igpu) { Adj $r 2 'Intel iGPU (Quick Sync) can transcode cheaply' }
elseif ($dgpu) { Adj $r 2 'dedicated GPU can transcode' }
else { Note $r 'no GPU found for hardware transcoding' }
if ($thr -ge 6) { Adj $r 1 "$thr threads" }
if (-not $hasNic) { Adj $r -1 'no wired NIC' }
if ($ram -lt 3.5) { Adj $r -1 'under 4 GB RAM' }
Finish $r

$r = New-Role 'Everyday desktop / laptop' 3
if ($ram -ge 15) { Adj $r 1 "$ram GB RAM" } elseif ($ram -ge 7) { Note $r "$ram GB RAM" } elseif ($ram -ge 3.5) { Adj $r -1 "only $ram GB RAM" } else { Adj $r -2 'under 4 GB RAM' }
if ($diskN -gt 0) { if ($ssdN -gt 0) { Adj $r 1 'SSD present' } else { Adj $r -2 'no SSD: slow to boot and use' } }
if ($thr -lt 4) { Adj $r -1 "only $thr threads" }
Finish $r

$labels = @('No', 'Poor', 'Weak', 'OK', 'Good', 'Excellent')
$powerText = @{ low = 'low (cheap to run 24/7)'; typical = 'typical'; high = 'high (expect 65-125 W+ under load)' }[$power]
$suitLines = New-Object System.Collections.Generic.List[string]
$suitRows = New-Object System.Collections.Generic.List[object]
Write-Host ''
Write-Host ('{0,-27}{1,-8} {2,-10} {3}' -f 'Role', 'Rating', '', 'Why (0-5 guide; health FAILs cap everything at 1)')
foreach ($role in $roles) {
    $bar = ('#' * $role.Score) + ('-' * (5 - $role.Score))
    $why = $role.Why -join '; '
    $line = '{0,-26} [{1}] {2,-9} {3}' -f $role.Name, $bar, $labels[$role.Score], $why
    $suitLines.Add($line)
    $suitRows.Add([pscustomobject]@{ Name = $role.Name; Bar = $bar; Label = $labels[$role.Score]; Why = $why })
    $col = if ($role.Score -ge 4) { 'Green' } elseif ($role.Score -ge 3) { 'Yellow' } else { 'Red' }
    Write-Host $line -ForegroundColor $col
}
$suitLines.Add(('{0,-26} estimated {1} from the CPU model name' -f '24/7 power cost', $powerText))
Write-Host $suitLines[$suitLines.Count - 1]

# ---------------------------------------------------------------- Component health + performance tips
$rank = @{ FAIL = 3; WARN = 2; OK = 1; INFO = 0 }
$compRows = @()
foreach ($c in @(@('CPU', '^CPU$'), @('RAM', '^Memory$'), @('Network', '^Network$'), @('Ports / devices', '^Devices$'), @('Cooling', '^Thermals$'), @('CMOS battery (clock clues)', '^CMOS battery$'), @('Stability (crash logs)', '^Stability$')) + @($physDisks | ForEach-Object { , @("Disk $($_.FriendlyName)", ('^Disk ' + [regex]::Escape($_.FriendlyName) + '$')) })) {
    $fs2 = @($findings | Where-Object { $_.Area -match $c[1] })
    $worst = $fs2 | Sort-Object { $rank[$_.Status] } -Descending | Select-Object -First 1
    $h2 = if (-not $worst) { 'Not tested' } else { @{ FAIL = 'BAD'; WARN = 'Check'; OK = 'Good'; INFO = 'Not tested' }[$worst.Status] }
    $compRows += [pscustomobject]@{ Component = $c[0]; Health = $h2; Reason = $(if ($worst) { $worst.Text } else { '' }) }
}
$tips = New-Object System.Collections.Generic.List[string]
if ($perfMax -and $perfMax -le 102 -and $hasTurbo) {
    if ($null -ne $boostLimit -and $boostLimit -lt 100) { $tips.Add("CPU: Windows limits the processor to $boostLimit%, which blocks Turbo Boost. Set 'Maximum processor state' to 100% in the power plan. A new OS such as Proxmox clears this.") }
    else { $tips.Add('CPU: Turbo Boost is not working. In the BIOS enable Intel Turbo Boost / Turbo Mode and SpeedStep / Speed Shift. This is usually the biggest free speed gain. Watch temperatures afterwards.') }
}
if ($singleChannel) { $tips.Add("RAM: one $totalGB GB $($ramTypes -join '/') stick runs in single channel. If the case has a free slot, add a matching $($ramTypes -join '/') $(($ramRows | Select-Object -First 1).Form) of the same size: double the memory and about double the bandwidth. Check the slot and its type by eye first; DDR3 and DDR4 do not fit each other.") }
elseif ($totalGB -lt 16) { $tips.Add("RAM: $totalGB GB is tight for virtual machines; 16 GB or more is comfortable.") }
foreach ($d in $physDisks) {
    if ($d.MediaType -eq 'HDD') {
        $why = if ($d.FriendlyName -match $smrRe) { 'it is an SMR hard disk, very slow on long or random writes' } else { 'hard disks are slow on random access' }
        $tips.Add("Storage: replace $($d.FriendlyName) with a SATA SSD of the same size ($why).")
    }
}
if ($bootMode -ne 'UEFI') { $tips.Add('BIOS: this Windows boots in legacy mode. If the BIOS offers UEFI, use it for the new install.') }
if ($nics | Where-Object { $_.Status -eq 'Up' -and $_.LinkSpeed -match '^\s*(10|100) Mbps' }) { $tips.Add('Network: linked below 1 Gbps. Try another cable or router port.') }
if ($findings | Where-Object { $_.Text -match 'Overheated in the past|Running hot|throttling|likely overheating' }) { $tips.Add('Cooling: clean the vents and fan, leave space around the case, and renew the CPU thermal paste if it is old.') }
if ($tips.Count -eq 0) { $tips.Add('Nothing obvious to improve from what was measured.') }
Step 'Component health'
$compRows | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
Step 'How to improve performance'
foreach ($t in $tips) { Write-Host "  - $t" }

# ---------------------------------------------------------------- Verdict + report
$fails = @($findings | Where-Object Status -eq 'FAIL').Count
$warns = @($findings | Where-Object Status -eq 'WARN').Count
$verdict = if ($fails -gt 0) { 'NO-GO' } elseif ($warns -gt 0) { 'CAUTION' } else { 'GO' }

$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$base = Join-Path $OutDir ("PC-Report-{0}-{1}" -f ($env:COMPUTERNAME), $stamp)
$order = @{ FAIL = 0; WARN = 1; OK = 2; INFO = 3 }
$sorted = $findings | Sort-Object { $order[$_.Status] }

$txt = New-Object System.Text.StringBuilder
[void]$txt.AppendLine("USED PC CHECK REPORT  -  $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
[void]$txt.AppendLine("VERDICT: $verdict   ($fails fail, $warns warn)")
[void]$txt.AppendLine('')
[void]$txt.AppendLine('COMPONENT HEALTH')
foreach ($c in $compRows) { [void]$txt.AppendLine(("  {0,-32} {1,-11} {2}" -f $c.Component, $c.Health, $c.Reason)) }
[void]$txt.AppendLine('')
[void]$txt.AppendLine('HOW TO IMPROVE PERFORMANCE')
foreach ($t in $tips) { [void]$txt.AppendLine("  - $t") }
[void]$txt.AppendLine('')
[void]$txt.AppendLine('HARDWARE INVENTORY')
$lastGroup = ''
foreach ($row in $inv) {
    $p = $row -split "`t", 3
    if ($p[0] -ne $lastGroup) { [void]$txt.AppendLine(''); [void]$txt.AppendLine("  [$($p[0])]"); $lastGroup = $p[0] }
    [void]$txt.AppendLine(("    {0,-26} {1}" -f $p[1], $p[2]))
}
[void]$txt.AppendLine('')
[void]$txt.AppendLine('COULD NOT CHECK / HOW TO FIX')
if ($gaps.Count -eq 0) { [void]$txt.AppendLine('  Nothing: every check could run.') }
foreach ($g in $gaps) { $p = $g -split "`t", 2; [void]$txt.AppendLine("  - $($p[0])"); [void]$txt.AppendLine("      fix: $($p[1])") }
[void]$txt.AppendLine('')
[void]$txt.AppendLine('FINDINGS')
foreach ($f in $sorted) {
    [void]$txt.AppendLine(("  [{0}] {1}: {2}" -f $f.Status, $f.Area, $f.Text))
}
[void]$txt.AppendLine('')
[void]$txt.AppendLine('SUITABILITY BY ROLE (0-5 guide from what was measured; health FAILs cap everything at 1)')
foreach ($l in $suitLines) { [void]$txt.AppendLine("  $l") }
foreach ($k in $sections.Keys) {
    [void]$txt.AppendLine(''); [void]$txt.AppendLine("=== $k ==="); [void]$txt.AppendLine($sections[$k])
}
$txt.ToString() | Out-File -FilePath ($base + '.txt') -Encoding utf8

# Not called H: that is a built-in alias of Get-History, and aliases win over functions
function ConvertTo-SafeHtml([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }
$vc = @{ 'GO' = '#1a7f37'; 'CAUTION' = '#b08800'; 'NO-GO' = '#cf222e' }[$verdict]
$sc = @{ FAIL = '#cf222e'; WARN = '#b08800'; OK = '#1a7f37'; INFO = '#57606a' }
$html = New-Object System.Text.StringBuilder
[void]$html.AppendLine('<!DOCTYPE html><html><head><meta charset="utf-8"><title>Used PC check</title>')
[void]$html.AppendLine('<style>body{font:14px system-ui,sans-serif;max-width:960px;margin:24px auto;padding:0 16px;color:#1f2328}h1{margin:0}pre{background:#f6f8fa;padding:12px;overflow:auto;border-radius:6px}td,th{padding:4px 10px;text-align:left;vertical-align:top}.b{color:#fff;padding:2px 8px;border-radius:4px;font-weight:600}</style></head><body>')
[void]$html.AppendLine("<h1>Used PC check <span class='b' style='background:$vc'>$verdict</span></h1>")
[void]$html.AppendLine("<p>$(ConvertTo-SafeHtml (Get-Date -Format 'yyyy-MM-dd HH:mm')) &middot; $fails fail &middot; $warns warn</p><h2>Component health</h2><table>")
$hc = @{ BAD = '#cf222e'; Check = '#b08800'; Good = '#1a7f37'; 'Not tested' = '#57606a' }
foreach ($c in $compRows) { [void]$html.AppendLine(("<tr><td><b>{0}</b></td><td><span class='b' style='background:{1}'>{2}</span></td><td>{3}</td></tr>" -f (ConvertTo-SafeHtml $c.Component), $hc[$c.Health], $c.Health, (ConvertTo-SafeHtml $c.Reason))) }
[void]$html.AppendLine('</table><h2>How to improve performance</h2><ul>')
foreach ($t in $tips) { [void]$html.AppendLine("<li>$(ConvertTo-SafeHtml $t)</li>") }
[void]$html.AppendLine('</ul><h2>All findings</h2><table>')
foreach ($f in $sorted) {
    [void]$html.AppendLine(("<tr><td><span class='b' style='background:{0}'>{1}</span></td><td>{2}</td><td>{3}</td></tr>" -f $sc[$f.Status], $f.Status, (ConvertTo-SafeHtml $f.Area), (ConvertTo-SafeHtml $f.Text)))
}
[void]$html.AppendLine('</table>')
[void]$html.AppendLine('<h2>Hardware inventory</h2><table>')
foreach ($row in $inv) { $p = $row -split "`t", 3; [void]$html.AppendLine(("<tr><td>{0}</td><td><b>{1}</b></td><td>{2}</td></tr>" -f (ConvertTo-SafeHtml $p[0]), (ConvertTo-SafeHtml $p[1]), (ConvertTo-SafeHtml $p[2]))) }
[void]$html.AppendLine('</table><h2>Could not check / how to fix</h2><ul>')
foreach ($g in $gaps) { $p = $g -split "`t", 2; [void]$html.AppendLine(("<li>{0}<br><code>{1}</code></li>" -f (ConvertTo-SafeHtml $p[0]), (ConvertTo-SafeHtml $p[1]))) }
[void]$html.AppendLine('</ul>')
[void]$html.AppendLine('<h2>Suitability by role</h2><p>0-5 guide from what was measured; health FAILs cap everything at 1. Not a promise.</p><table>')
foreach ($s in $suitRows) {
    [void]$html.AppendLine(("<tr><td><b>{0}</b></td><td><code>[{1}]</code> {2}</td><td>{3}</td></tr>" -f (ConvertTo-SafeHtml $s.Name), $s.Bar, (ConvertTo-SafeHtml $s.Label), (ConvertTo-SafeHtml $s.Why)))
}
[void]$html.AppendLine(("<tr><td>24/7 power cost</td><td></td><td>estimated {0} from the CPU model name</td></tr></table>" -f (ConvertTo-SafeHtml $powerText)))
foreach ($k in $sections.Keys) { [void]$html.AppendLine("<h3>$(ConvertTo-SafeHtml $k)</h3><pre>$(ConvertTo-SafeHtml $sections[$k])</pre>") }
[void]$html.AppendLine('</body></html>')
$html.ToString() | Out-File -FilePath ($base + '.html') -Encoding utf8

$vcol = if ($verdict -eq 'GO') { 'Green' } elseif ($verdict -eq 'CAUTION') { 'Yellow' } else { 'Red' }
Write-Host "`nVERDICT: $verdict  ($fails fail, $warns warn)" -ForegroundColor $vcol
Write-Host "Report saved:`n  $base.txt`n  $base.html"
if ($pcLog) { Write-Host "Log saved:`n  $pcLog"; try { Stop-Transcript | Out-Null } catch {} }
if (-not $NoOpen) {
    try { Invoke-Item -LiteralPath ($base + '.html'); Write-Host 'The report is now open in your web browser.' -ForegroundColor Green }
    catch { Write-Host "Open this file to see the report: $base.html" -ForegroundColor Yellow }
}
Write-Host "`nFINISHED." -ForegroundColor Green
