   # pc-check: health check and load test for any used PC, laptop or Mac

For any purchase: office laptop, gaming PC, mini PC, MacBook or home server. Two scripts, same idea, same report (TXT + HTML with a **GO / CAUTION / NO-GO** verdict). No Python needed. `pccheck.sh` installs its own small helper tools (apt on a live USB, Homebrew on macOS, with a prompt) and explains anything it could not do. See `../buying-guide.md` for the full buying checklist.

| Script | Runs on | Needs |
|---|---|---|
| `pccheck.sh` | Linux (including an **Ubuntu live USB**) and macOS | bash, awk, sed, dd, gzip (all built in) |
| `Check-UsedPC.ps1` | Windows 10/11 | PowerShell (built in) |

Optional extras are used when present: `smartctl` (smartmontools), `dmidecode`, `stress-ng`, `memtester`, `glmark2`, `nmcli`, `bluetoothctl`, `lm-sensors`.

## Quick start

**Ubuntu live USB (best for any PC/laptop, nothing touches the seller's OS):**
```bash
# boot "Try Ubuntu", open a terminal
# the script installs these itself on a live USB; to do it by hand first:
sudo apt update && sudo apt install -y smartmontools dmidecode stress-ng memtester glmark2
sudo bash pccheck.sh --interactive --expect-cpu 'i5-8400T'   # --expect-cpu is optional: use the CPU from the ad
```
Without internet the script still runs; it just skips the optional tools and says so.

**macOS:** `bash pccheck.sh --quick` (add `sudo` for the cached-read test; it offers to `brew install` smartmontools, stress-ng and memtester).

**Windows, easiest:** double-click `Run-Check.bat` It also saves everything shown in its window to `PC-Log-<name>-<date>.txt`, written as it goes (step-by-step guide for non-technical users: [HOW-TO-RUN-WINDOWS.md](HOW-TO-RUN-WINDOWS.md), in Sinhala: [HOW-TO-RUN-WINDOWS-SI.md](HOW-TO-RUN-WINDOWS-SI.md)).

**Windows, by hand:** start PowerShell as Administrator: `powershell -ExecutionPolicy Bypass -File .\Check-UsedPC.ps1 -StressMinutes 10`. Run this way it also writes `PC-Log-<name>-<date>.txt` and opens the HTML report at the end (`-NoLog`, `-NoOpen` to turn off; `Run-Check.bat` passes both because it does that itself). If the script's folder is a Windows system folder (an admin PowerShell starts in `C:\Windows\System32`) or isn't writable, the report goes to the Desktop.
The full run takes about 25 minutes. It adds a RAM pattern test, SMART self-tests, a read-only bad-sector sample, CPU turbo and calculation checks, device/port status, router ping, clock/CMOS-battery clues, a component health table and performance tips.
Optional: `-FullSurfaceScan` (reads every sector, about 3 h for a 1 TB laptop HDD), `-RamMinutes N`, `-SurfaceMinutes N`, `-PortsTested 'all USB, HDMI'`, `-SkipRamTest`, `-SkipSurfaceScan`, `-ExpectCpu 'i7-1165G7'` (warn if the ad's CPU is wrong), `-MinRamGB 16`, `-SkipStress`, `-SkipSpeedTest`, `-OutDir <folder>`.

Tell the seller what it does first: read-only except one temporary test file per drive (deleted) and a few minutes of CPU load. Nothing leaves the machine and no product keys are read.

## pccheck.sh options
| Option | Meaning |
|---|---|
| `--quick` | 30 s CPU, 256 MB disk, 128 MB RAM |
| `--stress-minutes N` | CPU stress length (default 3; use 10 for a thermal check) |
| `--disk-mb N` | disk test size (default 1024; use 8192 to expose SMR drives) |
| `--disk-path DIR` | write-test this folder (e.g. a mounted internal disk) |
| `--expect-cpu REGEX` | warn if the CPU is not what the ad claimed |
| `--interactive` | prompts for screen, keyboard, ports, camera, fan, power adapter, BIOS |
| `--redact` | strip serials, MAC addresses and hostname (safe to share/publish) |
| `--no-write`, `--skip-stress/disk/ram/gpu/raw` | skip parts |
| `--install`, `--no-install` | install missing helper tools without asking / never install |
| `--out DIR` | report folder (default: next to the script, else `$HOME`) |

Exit code is 1 on NO-GO, so it can be scripted.

## Helper tools: installed for you, failures explained
`pccheck.sh` needs a few small tools (smartctl, dmidecode, stress-ng, memtester, glmark2, lspci, lsusb, bluetoothctl, rfkill, nmcli, mokutil). It checks for them first:
- **Ubuntu live USB:** installs the missing ones automatically with `apt` (needs internet).
- **Installed Linux / macOS:** asks `[y/N]` first (macOS uses Homebrew and never runs remote installers for you). `--install` answers yes, `--no-install` answers no.
- **If a tool is missing or cannot be installed** (no internet, no Homebrew, not root) the script carries on and says exactly what was skipped and the one command that fixes it, in the console and under "HELPER TOOLS" and "COULD NOT CHECK / HOW TO FIX" in the report.
- `Check-UsedPC.ps1` uses only built-in Windows cmdlets. `smartctl` is optional (`winget install smartmontools.smartmontools`); every unreadable item lands in the same "could not check" list.

## Hardware inventory (top of the report)
Model, model number/SKU, serial (redactable), BIOS vendor/version/date, boot mode, board, CPU (cores, clocks, cache), every RAM module (size, speed, part number, max supported), each disk (model, size, type, serial, firmware), GPU, network/Wi-Fi/Bluetooth chips, display, battery, USB devices.
**Locks / "is the BIOS locked?":** Secure Boot, TPM, virtualization flag, BitLocker/FileVault, Activation Lock, MDM enrolment, Intel-Mac firmware password. A BIOS/UEFI setup password and a locked boot order **cannot be read by any script**: the report tells you to open the BIOS and try booting a USB stick yourself.
**Apple silicon (M1-M4):** fully supported. The report states it is arm64 with soldered RAM/SSD and that it cannot run Proxmox/Linux servers; no firmware password exists, so Activation Lock/Find My is the lock that matters.

## Suitability by role (end of the report)
A 0-5 bar per role: Proxmox/VM host, backup server, NAS, Docker/home services, media server, everyday desktop, plus an estimated 24/7 power cost from the CPU model. It is a rough guide from measured facts (threads, RAM, SSD, NIC, virtualization, disk size/SMR, iGPU). Any health FAIL caps every role at 1. It cannot see free drive bays or the seller's real condition.

## What it checks
| Area | Checks |
|---|---|
| System | model, serial, BIOS, laptop vs desktop, live-USB detection |
| Locks | macOS Activation Lock + MDM/DEP, BitLocker/LUKS volumes |
| CPU | model vs ad, cores, virtualization (x86) |
| Memory | size, slots/type/speed (root + dmidecode), free slot |
| Disk health | SMART (reallocated/pending/uncorrectable sectors, CRC, NVMe media errors, wear, hours), known SMR models; `diskutil` fallback on macOS |
| Network | wired NIC and link speed, **Wi-Fi scan**, **Bluetooth scan**, rfkill blocks |
| GPU | detection, driver loaded; load test with glmark2 on Linux |
| Battery | % of design capacity, cycles |
| Peripherals | webcam, audio, touchpad, USB |
| Logs | Linux kernel log (disk I/O, machine check, thermal, GPU faults); macOS panic reports |
| **Load tests** | RAM (memtester / stress-ng / basic fallback), disk write (and read as root) with per-chunk speeds and SMR-collapse detection, **read-only raw disk read** at start/middle/end (Linux root), CPU stress with result verification, throttling detection (throughput drop) and temperatures |
| Manual | `--interactive` checklist for what software can't see |

## Testing status (honest)
- `pccheck.sh`: **run for real on macOS** (bash 3.2, Apple silicon). **Linux paths were run in an Ubuntu 24.04 container (aarch64)** with a fake `smartctl` to check SMART parsing, redaction and fallbacks. **Not yet run on real x86 Linux hardware**: dmidecode parsing, hwmon temperatures, raw-disk `dd iflag=direct`, `drop_caches` read test, Wi-Fi/Bluetooth scans, battery and `--interactive` are untested.
- `Check-UsedPC.ps1`: the first version **ran on real Windows 10** (HJS OPS mini PC, 2026-12-21) and exposed two bugs, now fixed: the disk speed test failed, and the HTML report was empty. The extended version, including the raw disk scan, then **ran on the same PC** (2026-12-21). Two misleading results were corrected afterwards and that correction has not been re-run on Windows: a hard disk scan faster than 200 MB/s is no longer reported as a clean surface (SMR drives can answer for trimmed areas without reading them), and a freshly synced clock no longer marks the CMOS battery as good. Clicking inside the console window can pause a run (title starts with "Select"); press Esc.
- Run both once on a machine you own before relying on them at a meetup.

## Notes
- The macOS Activation Lock check reports FAIL on any Mac with Find My on, including your own. On a seller's Mac that is exactly the warning you want.
- macOS cannot read CPU temperature without `sudo powermetrics`, so throttling there is detected only from throughput drop.
- Verdicts are a screen, not proof. A clean SMART report does not guarantee a healthy drive (see `../used-disk-check.md`).
- Reports contain serial numbers and MAC addresses unless you pass `--redact`. Generated reports are ignored by git (`.gitignore`).
