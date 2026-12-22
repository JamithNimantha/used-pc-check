# Buying used hardware

Notes and tools for buying **any used PC, laptop, Mac or drive** (Facebook Marketplace, Ikman, a shop, a friend): what to ask, what to test, when to walk away. Not specific to any one use.

| File | Read it when |
|---|---|
| [buying-guide.md](buying-guide.md) | **Start here.** Buying any used PC, laptop or Mac: questions for the seller, meetup checklist, laptop/desktop specifics, red flags, after-purchase steps |
| [pc-check/](pc-check/) | Running the automated health check and load test (Linux/Ubuntu live USB/macOS/Windows) |
| [used-disk-check.md](used-disk-check.md) | Checking a used HDD or SSD at a meetup |
| [tools-research.md](tools-research.md) | Which existing tools and bootable USB to use |

Related:
- [pc-check/](pc-check/) has the health-check and load-test scripts: `pccheck.sh` (Linux, Ubuntu live USB, macOS) and `Check-UsedPC.ps1` (Windows). No Python needed; `pccheck.sh` installs its own helper tools and reports what it could not check. Reports include a full spec inventory and a suitability rating (Proxmox, backup, NAS, Docker, media, desktop). See its README.
- `docs/hardware.md` is the inventory. Add anything you buy there and note it in `docs/changelog.md`.

## Run it straight from GitHub (no clone)
**Not technical?** For Windows, follow [pc-check/HOW-TO-RUN-WINDOWS.md](pc-check/HOW-TO-RUN-WINDOWS.md): download, double-click, read the verdict.

Read the script before running it: `https://github.com/JamithNimantha/used-pc-check/blob/main/pc-check/pccheck.sh`

**Ubuntu live USB / Linux** (connect to the internet first):
```bash
curl -fsSL https://raw.githubusercontent.com/JamithNimantha/used-pc-check/main/pc-check/pccheck.sh -o pccheck.sh && sudo bash pccheck.sh --interactive
```
**macOS (Intel or Apple silicon):**
```bash
curl -fsSL https://raw.githubusercontent.com/JamithNimantha/used-pc-check/main/pc-check/pccheck.sh -o pccheck.sh && bash pccheck.sh --quick
```
**Windows** (PowerShell, run as administrator for full details):
```powershell
irm https://raw.githubusercontent.com/JamithNimantha/used-pc-check/main/pc-check/Check-UsedPC.ps1 -OutFile Check-UsedPC.ps1; powershell -ExecutionPolicy Bypass -File .\Check-UsedPC.ps1
```
Reports are saved next to the script (or in your home folder). Use `--redact` on Linux/macOS before sharing one: it contains serial numbers.
