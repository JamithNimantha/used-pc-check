# Buying a used PC, laptop or Mac

A general checklist for any used computer (Facebook Marketplace, Ikman, a friend, a shop): office laptop, gaming rig, mini PC, MacBook, home server. Use `pc-check/` to automate the technical part, and `used-disk-check.md` for loose drives.

## 1. Before you contact the seller
- **Decide the use and the budget.** Browsing/office: 8 GB RAM and an SSD are enough. Coding/creative: 16 GB+. Gaming: check the GPU. Server/VMs: cores, RAM slots and a wired NIC.
- **Price-check at least three similar listings.** A price far below the rest is a warning, not a bargain.
- **Look up the exact model** (the label on the base or bottom): spec sheet, known problems, RAM/SSD upgradeability, battery availability, CPU generation. Soldered RAM or a glued battery changes the value.
- **Read the listing photos.** Ask for extra ones if they hide the keyboard, screen-on, ports, underside or label.

## 2. Questions to ask the seller (copy and paste)
1. Exact model and the CPU/RAM/storage. Can you send a screenshot of the system info page and of the disk health (CrystalDiskInfo on Windows, `smartctl`/Disks on Linux)?
2. Age, purchase receipt or warranty status, and why are you selling?
3. Any repairs, liquid damage, dents, replaced screen, battery or motherboard?
4. Does it run on its **own original charger/power adapter**? Is the charger included?
5. Battery health and how long does it last now? (Laptop)
6. Is it clean: no BIOS/UEFI password, no Windows/Google/Apple account lock, no company/school management (MDM)? For a Mac: signed out of iCloud and Find My off?
7. Is the OS licence genuine, or will I need to reinstall? Is the SSD/RAM original or upgraded?
8. May I test it for 15 minutes before paying (stress test, USB boot)? Any return window?

## 3. At the meetup
Bring: a bootable USB with Ubuntu (see `tools-research.md`), `pc-check/`, a phone for photos, a small flashlight, a USB drive, headphones and a LAN cable if you can. Meet in a public, well-lit place with a power socket.

**Look first (5 min)**
- Body: cracks, dents, loose or missing screws, bent hinges, pry marks around the base (previous opening).
- Screen: bright white, black and colour fills: dead pixels, backlight bleed, yellow patches, flicker. Check at full brightness.
- Ports: wiggle test, plug a USB drive into each; charge port is tight.
- Keyboard and trackpad: every key, click, two-finger scroll. Check the fan: spins up, no grinding.
- Serial/label: matches the listing. Check the serial on the maker's site (warranty and specs: Lenovo, Dell, HP, Apple "Check Coverage").

**Run the checker (10-15 min)**
- Windows: `Check-UsedPC.ps1` (PowerShell as Administrator).
- Linux live USB or Mac: `sudo bash pccheck.sh --interactive`.
- Read the verdict. Any **FAIL** (bad disk sectors, hardware errors, activation lock, overheating, wrong CPU) = walk away or renegotiate hard.

**Then**
- Check the BIOS: no password, boot from USB works, virtualization on if you need VMs.
- Check Windows activation (Settings > Activation) or whether you will reinstall.
- Pay only after the machine has run 10-15 minutes without crashing. Prefer a method with a record (bank transfer after testing), and a written receipt with the serial number.

## 4. Laptop-specific
- **Battery:** capacity vs design (the scripts report this), cycle count, swelling (case or trackpad lifting = danger, walk away). A worn battery is a negotiation point and a cost.
- **Hinges and screen:** open and close slowly; the screen should stay put and not wobble or creak.
- **Charging:** works with the original charger; USB-C charging models check the USB-C port works too.
- **Wi-Fi and Bluetooth:** the checker scans for both. A missing Wi-Fi card or disconnected antenna shows as 0 networks.
- **Webcam, microphone, speakers** (the checker detects them; test by hand with `--interactive`).
- **Macs:** Activation Lock and MDM are the big risks (a locked Mac is a brick). Check the model year and macOS support, battery condition in System Information, and for Apple silicon that storage and RAM are fixed.

## 5. Desktop and mini-PC specific
- **Power supply:** standard or proprietary? Proprietary bricks and all-in-one/OPS modules can be hard or costly to replace. Ask to see it running from its own supply.
- **Upgradeability:** free RAM slot, M.2 slot, 2.5" bay; check the RAM type (DDR3/DDR4/DDR5, SODIMM vs DIMM).
- **Cooling:** dust, fan noise, temperatures under the stress test.
- **GPU (gaming rigs):** run a load test and watch for artifacts and crashes; ask whether it was used for mining.
- **Ports and network:** wired NIC link at 1 Gb/s, enough USB/HDMI/DisplayPort.

## 6. Red flags: walk away if
- The seller refuses a test, a SMART screenshot, or won't show it running on its own charger.
- The price is far below the market for no stated reason.
- The BIOS has a password, the OS is locked, or an Apple ID/Activation Lock is on.
- Any FAIL from the checker, or a battery that is swollen or at under 50% of its design capacity and not priced for it.
- The serial is scratched off, does not match the label or the listing, or the seller cannot show how it was acquired.
- You are asked to pay or "reserve" before you see it.

## 7. After buying
1. Back up nothing from it; wipe and reinstall the OS yourself (a clean install removes the previous owner's software and accounts).
2. Update BIOS/firmware and drivers; run `pc-check` again at home with `--stress-minutes 10` and a longer disk test (`--disk-mb 8192`).
3. Run a long SMART test (`smartctl -t long` or CrystalDiskInfo) and re-check SMART after a week.
4. For a Mac: confirm it signs in to your Apple ID and that Find My works.
5. If something fails inside the return window, return it. Keep the receipt.

## Where the pieces are
- `pc-check/`: `pccheck.sh` (Linux, Ubuntu live USB, macOS incl. Apple silicon) and `Check-UsedPC.ps1` (Windows). The report lists all specs, model numbers, BIOS/lock status and rates the machine by role. A BIOS password cannot be read by software: always open the BIOS and try a USB boot yourself.
- `used-disk-check.md`: used HDD/SSD checks.
- `tools-research.md`: existing tools and the bootable USB plan.
