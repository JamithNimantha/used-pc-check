# How to check a used Windows PC (no technical knowledge needed)

සිංහලෙන්: [HOW-TO-RUN-WINDOWS-SI.md](HOW-TO-RUN-WINDOWS-SI.md)

This checks a Windows PC or laptop for hidden problems: a failing hard disk, bad memory, overheating, a slow or wrong processor, missing parts and past crashes. At the end you get a report with a simple verdict:

| Verdict | Meaning |
|---|---|
| **GO** (green) | Nothing wrong found |
| **CAUTION** (yellow) | Usable, but read the yellow items before you pay |
| **NO-GO** (red) | A real problem was found: don't buy it, or ask for a much lower price |

It takes **about 20-30 minutes**. It doesn't change, upload or delete anything on the PC (it writes one temporary test file and removes it). If it isn't your PC yet, tell the seller what it does and ask first.

## Quickest way (the PC has internet)

1. Plug it into its charger and connect it to the internet.
2. Press **Start**, type `powershell`, right-click **Windows PowerShell** → **Run as administrator** → **Yes**. The window title must say **Administrator: Windows PowerShell** (not Command Prompt).
3. Copy this whole line, right-click inside the window to paste it, press **Enter**:
   ```powershell
   cd ([Environment]::GetFolderPath('Desktop')); [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; irm https://raw.githubusercontent.com/JamithNimantha/used-pc-check/main/pc-check/Check-UsedPC.ps1 -OutFile Check-UsedPC.ps1; powershell -ExecutionPolicy Bypass -File .\Check-UsedPC.ps1
   ```
4. Leave the PC alone for 20–30 minutes (don't click inside the window). At **FINISHED** the report opens in the browser; it and `PC-Log-....txt` are on the **Desktop**.

No internet, or prefer double-clicking? Use the USB-stick way below.

## Before you go (at home)

1. Open https://github.com/JamithNimantha/used-pc-check
2. Click the green **Code** button, then **Download ZIP**.
3. Open your Downloads folder, right-click `used-pc-check-main.zip` and choose **Extract All** → **Extract**.
4. Copy the extracted `used-pc-check-main` folder to a **USB stick**. Take the stick with you.

No USB stick? You can do these steps on the PC you are checking instead, if it has internet.

## On the PC you are checking

1. Plug it into its **own charger**, so it doesn't run flat during the check (and you know the charger works).
2. Plug in the USB stick and open it in **File Explorer**.
3. Keep opening the `used-pc-check-main` folders (there may be two, one inside the other) until you see the `pc-check` folder. Open it.
4. Double-click **`Run-Check.bat`**.
   - If a blue box says **"Windows protected your PC"**: click **More info**, then **Run anyway**.
   - If a box asks **"Do you want to allow this app to make changes?"**: click **Yes**.
5. A black window opens and starts working. **Leave the PC alone** until it says **FINISHED**:
   - Don't click inside the black window. That pauses the check. If the window title starts with **"Select"**, press **Esc** to continue.
   - It may look stuck for a few minutes, and the fan may get loud. That's normal.
   - Don't let a laptop close or sleep.
6. When it finishes, the report opens in the web browser. Three files are saved on the USB stick in the `pc-check` folder:
   - `PC-Report-....html`: the report, easy to read in a browser
   - `PC-Report-....txt`: the same report as plain text
   - `PC-Log-....txt`: everything the black window showed, including any errors. It is saved as the check runs, so it exists even if the check gets stuck or you close the window early.
7. Press any key to close the black window.

## Reading the report

- The **verdict** is at the top. Below it, **Component health** shows each part as Good, Check or Bad, with one line of explanation.
- **Not tested** just means that part couldn't be measured on this PC; it is not a fault.
- Some things software can't see. Check them by hand: screen, keyboard, touchpad, speakers, webcam, every USB port, charger, hinges, fan noise, and whether the BIOS asks for a password (press F2 or Del while it starts).
- Not sure what something means? Send the `PC-Report-....txt` and `PC-Log-....txt` files to someone who knows computers. They contain serial numbers and the PC's name, so don't post them publicly.

## Problems

| What you see | What to do |
|---|---|
| "Check-UsedPC.ps1 is missing" | You opened it from inside the ZIP. Do **Extract All** first, then run it from the extracted folder |
| "This Check-UsedPC.ps1 is an old version" | Old files from an earlier download are mixed in. Download the ZIP again, extract it to a new folder and run `Run-Check.bat` from that `pc-check` folder |
| Nothing happens after clicking **Yes** | Your account isn't an administrator. Ask the owner to log in with theirs, or type their admin password when asked |
| Red text in the black window | The check usually carries on; the report lists what it couldn't do, and the red text is saved in the `PC-Log-....txt` file |
| It seems stuck for more than an hour | Press **Esc** once in case it was paused by a click. If nothing changes, close the window and send the `PC-Log-....txt` file: it shows where it stopped |
| No report appeared | Look in the `pc-check` folder (USB way) or on the **Desktop** (PowerShell way) for files starting with `PC-Report-`. The last lines of the window show the exact path under `Report saved:`. Runs with an older script from an admin PowerShell saved it in `C:\Windows\System32` |
| `'irm' is not recognized` | That is Command Prompt. Open **Windows PowerShell** as administrator instead |
| `Could not create SSL/TLS secure channel` | Paste the whole line again (it turns on TLS 1.2), or use the USB way |
| A Mac, or a PC without Windows | Use `pccheck.sh` instead; see [README.md](README.md) |
