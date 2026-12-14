# Checking a used HDD or SSD (Facebook Marketplace)

Meet in person. Bring a laptop with a SATA-to-USB adapter or enclosure, and ideally a bootable Ubuntu/Ventoy stick (see `tools-research.md`).

## Steps
1. **Match the label to the drive.** Model and serial printed on it should equal what SMART reports. Ask to see the drive outside any USB enclosure: many fake "SSDs" are USB sticks inside an enclosure.
2. **Read SMART.** CrystalDiskInfo (Windows), Disks app or `smartctl -a` (Linux), DriveDx (Mac). SMART survives a reformat, so a wiped drive still shows its history.
   - **HDD:** Reallocated sectors (05), Current Pending (C5), Offline Uncorrectable (C6). **Any value above 0: walk away.** Rising CRC errors (C7) usually mean a bad cable.
   - **SSD:** percentage used / total bytes written vs rated endurance (TBW), available spare, media errors.
   - **Both:** health reads Good; power-on hours plausible for the drive's age.
3. **Short self-test** (about 2 min): `smartctl -t short /dev/sdX` or the Disks app. A long test takes hours, so agree a 24-48 h return window and run it at home.
4. **Fake capacity (mostly SSD, USB, microSD).** F3 on Linux/Mac, H2testw on Windows: writes and verifies the whole drive (hours for 1 TB). `f3probe` is faster for a meetup but wipes the drive.
5. **Speed.** Write 8-10 GB with CrystalDiskMark or `fio`. A healthy 2.5" HDD does about 80-120 MB/s. Speed collapsing partway through suggests SMR.
6. **SMR check (HDDs).** Look up the exact model's datasheet. SMR (shingled) drives are fine for occasional reads but poor for backups, NAS/RAID/ZFS and long writes. Example: a WD20SPZX 2.5" drive drops from about 45 MB/s to about 5 MB/s after tens of GB of continuous writing. For those uses prefer CMR HDDs or an SSD with low wear.
7. **Physical.** Dents, scratches, bent SATA pins. Listen at spin-up: clicking or grinding means walk away.

## Red flags
- Price far below normal for the capacity.
- Seller refuses a SMART check or won't remove it from the enclosure.
- Hours suspiciously low for an old drive (SMART can be tampered with on cheap fakes).
- SMART shows N/A for most fields.

## Notes
- A clean SMART reading is necessary, not proof. For a backup disk, a new CMR drive with a warranty is often safer if the price gap is small.
- `badblocks` is destructive and takes days: run it at home after buying, before trusting the drive with backups.
- After buying: run a long SMART test and re-check SMART after a week of use.

Sources: [EaseUS guide to testing used HDD/SSD](https://www.easeus.com/partition-master/what-to-do-test-when-buy-used-hdd-ssd.html) (vendor page), [PCWorld on fake SSD capacity](https://www.pcworld.com/article/3251958/your-ssd-might-be-lying-about-its-storage-capacity-heres-how-to-check.html).
