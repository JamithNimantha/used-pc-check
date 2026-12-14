# Tools for checking used hardware

Research from Dec 2026. Goal: check any used PC, laptop or Mac with one report, including from a bootable Ubuntu USB. Constraint: **Python is missing on most machines**, so the checker must use what is already there: bash (Linux/macOS) and PowerShell (Windows).

## Existing tools
No ready-made cross-OS buyer script was found. The closest pieces:

| Tool | What it gives | Fit |
|---|---|---|
| [Canonical MAAS hardware test scripts](https://canonical.com/maas/docs/reference-hardware-test-scripts) | SMART self-tests, memory pattern tests, `stress-ng` CPU/RAM | Server oriented, too heavy for a meetup; good source of test ideas |
| [Refurbished-PC audit guide](https://www.fosslinux.com/160208/linux-hardware-health-audit-refurbished.htm) | Two-phase Linux audit with `stress-ng`, `memtester`, SMART tools | Best template for a Linux script |
| [disk-burnin-and-testing](https://github.com/suppaduppax/disk-burnin-and-testing) | `badblocks` + SMART wrapper | Destructive and slow: for drives you already own |
| [Ventoy rescue USB](https://windowsforum.com/windows-news.4/ventoy-rescue-usb-build-a-curated-multiboot-toolkit.391575/) | One USB stick that boots many ISOs | The base of the toolkit |
| [Portable diagnostic USB writeup](https://thefilibusterblog.com/creating-a-portable-pc-diagnostic-usb-my-favorite-open-source-tools/) | MemTest86+, SystemRescue and friends | Confirms the tool choice |

Single-purpose tools worth knowing: `smartctl` (smartmontools), CrystalDiskInfo, GNOME Disks, `stress-ng`, `memtester`, MemTest86+, F3 / H2testw (fake capacity), `fio`, `lspci` / `lsusb`, `rfkill`, `bluetoothctl`, `glmark2` (Linux GPU load), `sensors` (lm-sensors).

Hiren's BootCD (Windows PE) is also mentioned for Windows tools, but the sources found were old and community-written: check the current version before relying on it.

## Plan
1. **Ventoy USB stick** with Ubuntu live, MemTest86+ and SystemRescue. Works on any PC/laptop and on Intel Macs (Apple-silicon Macs cannot boot it). Ubuntu's Disks app shows SMART and runs self-tests with nothing to install. Disable Secure Boot only if a tool refuses to boot.
2. **`pc-check/pccheck.sh`** (bash, **written**): for the Ubuntu live session, other Linux and macOS (Intel and Apple silicon). It installs its own helper tools (`apt` on a live USB, Homebrew on macOS after a prompt; `--install` / `--no-install` override), explains anything it could not run and how to fix it, writes a full hardware inventory (models, part numbers, BIOS and lock status), a GO / CAUTION / NO-GO verdict and a suitability-by-role rating. Tested on macOS (M4) and in an Ubuntu container only; see `pc-check/README.md`.
3. **`pc-check/Check-UsedPC.ps1`** (done, untested on Windows): Windows PowerShell, built-in cmdlets only, same inventory and rating. Parses cleanly under PowerShell 7.
4. Package `pc-check/` (or the whole `used-hardware/` folder) with a README and `.gitignore` (ignore generated `pccheck-*` reports) for GitHub. Reports contain serial numbers and MAC addresses: redact before publishing.

## Decisions
- Python rejected: not installed on most seller machines (macOS also prompts for developer tools).
- Reuse existing tools instead of reinventing them; the script only orchestrates and summarizes.
- Disk write tests only create one temporary file; raw whole-disk tests are read-only.

## Open items
- Run `pccheck.sh` once on real x86 Linux hardware (Ubuntu live USB) and `Check-UsedPC.ps1` once on Windows before relying on them.
- Possible additions: `f3probe` fake-capacity check for flash drives, `smartctl -t short` self-test with result polling.
- GPU load testing is limited: Linux can use `glmark2`; Windows/Mac need a manual tool (FurMark, Unigine).
- Pick a licence before publishing to GitHub.
