<#
.SYNOPSIS
  Pre-purchase health check for any used Windows PC or laptop (desktop, mini PC, gaming laptop, office laptop...).

.DESCRIPTION
  Collects hardware details, disk health, event-log history and runs a short CPU stress test,
  then writes a TXT and an HTML report with a GO / CAUTION / NO-GO verdict.

  It is read-only except for: (1) a temporary ~1 GB test file per drive (deleted afterwards),
  (2) a few minutes of CPU load. It sends nothing over the network and does not read product keys.
  Tell the seller what it does before running it.

.PARAMETER ExpectCpu      Regex the CPU name must match, e.g. 8400T or 'i7-1165G7'. Warns if the ad was wrong.
.PARAMETER MinRamGB       Warn below this much RAM (default 8).
.PARAMETER StressMinutes  CPU stress duration (default 5). Use 10 if the seller allows.
.PARAMETER SkipStress     Skip the CPU stress test.
.PARAMETER SkipSpeedTest  Skip the disk write-speed test.
.PARAMETER OutDir         Where to save the report (default: next to the script, i.e. your USB stick).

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
    [string]$OutDir
)

$ErrorActionPreference = 'Continue'
if (-not $OutDir) {
    if ($PSScriptRoot) { $OutDir = $PSScriptRoot } else { $OutDir = (Get-Location).Path }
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
elseif ($mods.Count -ge 1 -and $slots -ne '?' -and $mods.Count -lt [int]$slots) { Add-Finding 'OK' 'Memory' 'Free RAM slot available for an upgrade.' }
elseif ($slots -ne '?') { Add-Finding 'WARN' 'Memory' 'All RAM slots used: upgrade means replacing sticks.' }

# ---------------------------------------------------------------- Disks
Step 'Disks'
$diskRows = @()
# Models widely reported as SMR (shingled): poor for backups, RAID/ZFS and long writes.
$smrRe = 'WD10SPZX|WD20SPZX|WD20EFAX|WD40EFAX|WD60EFAX|WD20EZAZ|WD40EZAZ|WD60EZAZ|ST1000LM048|ST2000LM015|ST3000LM024|ST4000LM024|ST5000LM000|ST2000DM008|ST4000DM004|ST8000DM004'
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
    if ($d.MediaType -eq 'HDD') {
        Add-Finding 'WARN' "Disk $n" 'Spinning disk: look up the exact model for SMR (bad for backups). Model above.'
    }
    if ($n -match $smrRe) {
        Add-Finding 'WARN' "Disk $n" 'Model is commonly reported as SMR: slow on long writes, poor for backups/RAID/ZFS.'
    }
}
Add-Section 'Disks' $diskRows

# Optional: smartctl.exe next to the script gives real SMART attributes
$smart = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'smartctl.exe' } else { $null }
if ($smart -and (Test-Path $smart)) {
    Step 'SMART (smartctl)'
    $smartOut = New-Object System.Text.StringBuilder
    $scan = & $smart --scan 2>$null
    foreach ($line in $scan) {
        $dev = ($line -split ' ')[0]
        if (-not $dev) { continue }
        $txt = (& $smart -a $dev 2>&1) | Out-String
        [void]$smartOut.AppendLine("##### $dev"); [void]$smartOut.AppendLine($txt)
        foreach ($attr in 'Reallocated_Sector_Ct', 'Current_Pending_Sector', 'Offline_Uncorrectable', 'Reported_Uncorrect') {
            if ($txt -match "(?m)^\s*\d+\s+$attr\s.*?(\d+)\s*$") {
                $v = [int64]$Matches[1]
                if ($v -gt 0) { Add-Finding 'FAIL' "SMART $dev" "$attr = $v" }
            }
        }
        if ($txt -match 'SMART overall-health self-assessment test result: (\w+)' -and $Matches[1] -ne 'PASSED') {
            Add-Finding 'FAIL' "SMART $dev" "Overall health: $($Matches[1])"
        }
    }
    $sections['SMART raw (smartctl)'] = $smartOut.ToString()
} else {
    Add-Finding 'INFO' 'SMART' 'For full SMART, put smartctl.exe (smartmontools) next to this script and re-run.'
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
            $fs = New-Object IO.FileStream($path, 'Create', 'Write', 'None', 1MB, [IO.FileOptions]::WriteThrough)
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
if ($k41 -gt 0)  { Add-Finding 'WARN' 'Stability' "$k41 unexpected shutdown(s) logged (power loss, overheating or crashes)." } else { Add-Finding 'OK' 'Stability' 'No unexpected shutdowns logged.' }
if ($bug -gt 0)  { Add-Finding 'WARN' 'Stability' "$bug blue screen(s) logged." }
if ($whea -gt 0) { Add-Finding 'FAIL' 'Stability' "$whea WHEA hardware error(s) logged (CPU/RAM/PCIe faults)." }
if ($dskE -gt 0 -or $ntfs -gt 0) { Add-Finding 'WARN' 'Disk' "Disk/NTFS errors logged: disk $dskE, ntfs $ntfs." }

# ---------------------------------------------------------------- CPU stress
if (-not $SkipStress) {
    Step "CPU stress ($StressMinutes min)"
    $n = [Environment]::ProcessorCount
    $jobs = 1..$n | ForEach-Object { Start-Job -ScriptBlock { $x = 1.0; while ($true) { $x = [math]::Sqrt($x + 1.1) * 1.0001 } } }
    $samples = @()
    $end = (Get-Date).AddMinutes($StressMinutes)
    try {
        while ((Get-Date) -lt $end) {
            Start-Sleep -Seconds 10
            $mhz = (Get-CimInstance Win32_Processor | Select-Object -First 1).CurrentClockSpeed
            $tC = $null
            try {
                $tz = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1
                $tC = [math]::Round($tz.CurrentTemperature / 10 - 273.15, 0)
            } catch {}
            $perf = $null
            try { $perf = [math]::Round((Get-Counter '\Processor Information(_Total)\% Processor Performance' -ErrorAction Stop).CounterSamples[0].CookedValue, 0) } catch {}
            $samples += [pscustomobject]@{ Time = (Get-Date).ToString('HH:mm:ss'); MHz = $mhz; PerfPct = $perf; TempC = $tC }
            Write-Host ("  {0}  {1} MHz  perf {2}%  temp {3}" -f $samples[-1].Time, $mhz, $perf, $tC)
        }
    } finally {
        $jobs | Stop-Job -ErrorAction SilentlyContinue
        $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
    }
    Add-Section 'CPU stress samples' $samples
    if ($samples.Count -ge 4) {
        $mhzs = $samples | ForEach-Object { $_.MHz }
        $peak = ($mhzs | Measure-Object -Maximum).Maximum
        $last = $mhzs[-1]
        if ($last -lt 0.8 * $peak) { Add-Finding 'WARN' 'Thermals' "Clock fell from $peak to $last MHz under load: likely thermal throttling." }
        else { Add-Finding 'OK' 'Thermals' "Clock held steady (peak $peak, end $last MHz)." }
        $temps = @($samples | Where-Object { $null -ne $_.TempC } | ForEach-Object { $_.TempC })
        if ($temps.Count) {
            $tmax = ($temps | Measure-Object -Maximum).Maximum
            if ($tmax -ge 95) { Add-Finding 'FAIL' 'Thermals' "Hit $tmax C under load." }
            elseif ($tmax -ge 85) { Add-Finding 'WARN' 'Thermals' "Reached $tmax C under load." }
            else { Add-Finding 'OK' 'Thermals' "Peak $tmax C under load." }
        } else {
            Add-Finding 'INFO' 'Thermals' 'No temperature sensor exposed to Windows. Check temps with HWiNFO or in BIOS, and feel the case.'
        }
    }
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
        InvAdd 'Memory' ("Module " + $m.DeviceLocator) ("{0} GB | {1} MHz | {2} | PN {3}" -f [math]::Round($m.Capacity / 1GB, 0), $m.ConfiguredClockSpeed, $m.Manufacturer, ($m.PartNumber -replace '\s+$', ''))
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
if (-not (Get-Command smartctl -ErrorAction SilentlyContinue)) {
    $gaps.Add("smartctl (deeper SMART data than Windows reports)`tInstall: winget install smartmontools.smartmontools   (or https://www.smartmontools.org). Optional: the script works without it.")
    Add-Finding 'INFO' 'Tools' 'smartctl is not installed: using Windows built-in disk health only. To install: winget install smartmontools.smartmontools'
}
else { Add-Finding 'OK' 'Tools' 'smartctl is available.' }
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

function H([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }
$vc = @{ 'GO' = '#1a7f37'; 'CAUTION' = '#b08800'; 'NO-GO' = '#cf222e' }[$verdict]
$sc = @{ FAIL = '#cf222e'; WARN = '#b08800'; OK = '#1a7f37'; INFO = '#57606a' }
$html = New-Object System.Text.StringBuilder
[void]$html.AppendLine('<!DOCTYPE html><html><head><meta charset="utf-8"><title>Used PC check</title>')
[void]$html.AppendLine('<style>body{font:14px system-ui,sans-serif;max-width:960px;margin:24px auto;padding:0 16px;color:#1f2328}h1{margin:0}pre{background:#f6f8fa;padding:12px;overflow:auto;border-radius:6px}td,th{padding:4px 10px;text-align:left;vertical-align:top}.b{color:#fff;padding:2px 8px;border-radius:4px;font-weight:600}</style></head><body>')
[void]$html.AppendLine("<h1>Used PC check <span class='b' style='background:$vc'>$verdict</span></h1>")
[void]$html.AppendLine("<p>$(H (Get-Date -Format 'yyyy-MM-dd HH:mm')) &middot; $fails fail &middot; $warns warn</p><table>")
foreach ($f in $sorted) {
    [void]$html.AppendLine(("<tr><td><span class='b' style='background:{0}'>{1}</span></td><td>{2}</td><td>{3}</td></tr>" -f $sc[$f.Status], $f.Status, (H $f.Area), (H $f.Text)))
}
[void]$html.AppendLine('</table>')
[void]$html.AppendLine('<h2>Hardware inventory</h2><table>')
foreach ($row in $inv) { $p = $row -split "`t", 3; [void]$html.AppendLine(("<tr><td>{0}</td><td><b>{1}</b></td><td>{2}</td></tr>" -f (H $p[0]), (H $p[1]), (H $p[2]))) }
[void]$html.AppendLine('</table><h2>Could not check / how to fix</h2><ul>')
foreach ($g in $gaps) { $p = $g -split "`t", 2; [void]$html.AppendLine(("<li>{0}<br><code>{1}</code></li>" -f (H $p[0]), (H $p[1]))) }
[void]$html.AppendLine('</ul>')
[void]$html.AppendLine('<h2>Suitability by role</h2><p>0-5 guide from what was measured; health FAILs cap everything at 1. Not a promise.</p><table>')
foreach ($s in $suitRows) {
    [void]$html.AppendLine(("<tr><td><b>{0}</b></td><td><code>[{1}]</code> {2}</td><td>{3}</td></tr>" -f (H $s.Name), $s.Bar, (H $s.Label), (H $s.Why)))
}
[void]$html.AppendLine(("<tr><td>24/7 power cost</td><td></td><td>estimated {0} from the CPU model name</td></tr></table>" -f (H $powerText)))
foreach ($k in $sections.Keys) { [void]$html.AppendLine("<h3>$(H $k)</h3><pre>$(H $sections[$k])</pre>") }
[void]$html.AppendLine('</body></html>')
$html.ToString() | Out-File -FilePath ($base + '.html') -Encoding utf8

$vcol = if ($verdict -eq 'GO') { 'Green' } elseif ($verdict -eq 'CAUTION') { 'Yellow' } else { 'Red' }
Write-Host "`nVERDICT: $verdict  ($fails fail, $warns warn)" -ForegroundColor $vcol
Write-Host "Report saved:`n  $base.txt`n  $base.html"
