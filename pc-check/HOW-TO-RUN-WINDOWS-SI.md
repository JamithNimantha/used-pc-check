# පාවිච්චි කළ Windows PC එකක් පරීක්ෂා කරන හැටි (සිංහල මාර්ගෝපදේශය)

English: [HOW-TO-RUN-WINDOWS.md](HOW-TO-RUN-WINDOWS.md)

මේ පරීක්ෂණයෙන් පාවිච්චි කළ (second-hand) Windows PC එකක හෝ laptop එකක හැංගිලා තියෙන ප්‍රශ්න හොයාගන්න පුළුවන්: නරක් වෙන hard disk එකක්, RAM දෝෂ, ඕනෑවට වඩා රත් වීම, දැන්වීමේ කියපු processor එක නැති වීම, කලින් සිද්ධ වුණු crash.

අන්තිමට සරල තීරණයක් එක්ක report එකක් ලැබෙනවා:

| තීරණය | තේරුම |
|---|---|
| **GO** (කොළ) | කිසිම ප්‍රශ්නයක් හම්බ වුණේ නෑ |
| **CAUTION** (කහ) | පාවිච්චි කරන්න පුළුවන්. ඒත් සල්ලි දෙන්න කලින් කහ පාටින් තියෙන දේවල් කියවන්න |
| **NO-GO** (රතු) | ඇත්ත ප්‍රශ්නයක් තියෙනවා. ගන්න එපා, නැත්නම් ගොඩක් අඩු මිලක් ඉල්ලන්න |

- කාලය: **විනාඩි 20-30 පමණ**.
- PC එකේ කිසිම දෙයක් වෙනස් කරන්නේ, මකන්නේ, අන්තර්ජාලයට යවන්නේ නෑ. තාවකාලික test file එකක් හදලා අන්තිමට මකනවා.
- PC එක තවම ඔයාගේ නැත්නම්, විකුණන කෙනාට මේකෙන් කරන දේ කියලා අවසර ගන්න.

---

## ⚡ කෙටි පියවර (ඉක්මනට කරන්න)

1. PC එක **charger එකට** ගහන්න. අන්තර්ජාලයට සම්බන්ධ කරන්න.
2. පහළ වම් කෙළවරේ **Start** බොත්තම (Windows ලාංඡනය) ඔබන්න. **PowerShell** කියලා type කරන්න.
3. **Windows PowerShell** උඩ **right-click** කරලා **Run as administrator** තෝරන්න. ඊළඟට **Yes** ඔබන්න.
4. නිල් (හෝ කළු) කවුළුවක් ඇරෙනවා. පහළ තියෙන **මුළු පේළියම** copy කරලා ඒ කවුළුව ඇතුළේ **right-click** කරන්න. එතකොට paste වෙනවා. ඊට පස්සේ **Enter** ඔබන්න.

   ```powershell
   cd ([Environment]::GetFolderPath('Desktop')); [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; irm https://raw.githubusercontent.com/JamithNimantha/used-pc-check/main/pc-check/Check-UsedPC.ps1 -OutFile Check-UsedPC.ps1; powershell -ExecutionPolicy Bypass -File .\Check-UsedPC.ps1
   ```

5. **විනාඩි 20-30ක් PC එක අල්ලන්න එපා.** කවුළුව ඇතුළේ click කරන්නත් එපා.
6. **FINISHED** කියලා පෙන්නුවාම report එක **web browser එකේ ඉබේම ඇරෙනවා**. Report files තියෙන්නේ **Desktop** එකේ.
7. උදව් ඕනෙ නම් Desktop එකේ තියෙන **`PC-Report-....txt`** සහ **`PC-Log-....txt`** files දෙක අදාළ කෙනාට යවන්න.

> ⚠️ **Command Prompt (cmd) එකේ මේක වැඩ කරන්නේ නෑ.** කවුළුවේ ඉහළ **Administrator: Windows PowerShell** කියලා තියෙන්න ඕනෙ. වම් පැත්තේ `PS C:\...>` කියලා පෙන්නන්නත් ඕනෙ.

---

## 📖 සවිස්තරාත්මක පියවර

ක්‍රම දෙකක් තියෙනවා. ඕනෑම එකක් පාවිච්චි කරන්න.

- **ක්‍රමය A:** PowerShell එකට command එකක් paste කරන එක. PC එකේ අන්තර්ජාලය තියෙනවා නම් ලේසියි.
- **ක්‍රමය B:** ZIP file එක download කරලා double-click කරන එක. අන්තර්ජාලය නැති PC එකකටත් හරි. USB stick එකකින් අරන් යන්න පුළුවන්.

### පටන් ගන්න කලින් (ක්‍රම දෙකටම)

1. Laptop එකක් නම් **එහිම charger එකට** ගහන්න. එතකොට check එක මැද battery ඉවර වෙන්නේ නෑ. Charger එක වැඩද කියලත් බලාගන්න පුළුවන්.
2. වැඩ කරන අනිත් programs (browser, games ආදිය) වහන්න.
3. Laptop එකේ මූඩිය වහන්න එපා. PC එක sleep වෙන්නත් දෙන්න එපා.
4. ඔයා ලොග් වෙලා ඉන්න account එක **administrator** account එකක් වෙන්න ඕනෙ. සාමාන්‍යයෙන් PC එකේ අයිතිකාරයාගේ account එක ඒකයි. **Yes** ඔබන්න බැරි නම්, අයිතිකාරයාට ලොග් වෙන්න කියන්න.

### ක්‍රමය A: PowerShell command එක (අන්තර්ජාලය ඕනෙ)

**පියවර 1: Administrator PowerShell එක අරින්න**

1. Keyboard එකේ **Windows key** එක ඔබන්න, නැත්නම් screen එකේ පහළ තියෙන **Start** බොත්තම click කරන්න.
2. `powershell` කියලා type කරන්න.
3. ප්‍රතිඵලවල **Windows PowerShell** පෙන්නයි. ඒ උඩ **right-click** කරලා **Run as administrator** click කරන්න.
   - Windows 11 වල දකුණු පැත්තෙත් **Run as administrator** කියලා තියෙනවා.
4. **"Do you want to allow this app to make changes to your device?"** කියලා අහුවොත් **Yes** ඔබන්න.
5. කවුළුවේ ඉහළ **Administrator: Windows PowerShell** කියලා තියෙන්න ඕනෙ. "Administrator" කියන වචනය නැත්නම් මේ පියවර නැවත කරන්න.

> **Windows Terminal** ඇරුනොත්: ඒකෙත් ඉහළ tab එකේ **PowerShell** තියෙනවා නම් කමක් නෑ. **Command Prompt** නම් ඉහළ **˅** ලකුණ click කරලා **Windows PowerShell** තෝරන්න.

**පියවර 2: Command එක paste කරන්න**

1. පහළ කොටුවේ තියෙන **මුළු පේළියම** copy කරන්න. ඒ කියන්නේ `cd` වලින් පටන් අරන් `Check-UsedPC.ps1` වලින් ඉවර වෙන කොටස. එය එක පේළියක්. කොටස් වලට කඩන්න එපා.

   ```powershell
   cd ([Environment]::GetFolderPath('Desktop')); [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072; irm https://raw.githubusercontent.com/JamithNimantha/used-pc-check/main/pc-check/Check-UsedPC.ps1 -OutFile Check-UsedPC.ps1; powershell -ExecutionPolicy Bypass -File .\Check-UsedPC.ps1
   ```

2. PowerShell කවුළුව ඇතුළේ **right-click** කරන්න. Command එක paste වෙනවා. **Ctrl+V** ඔබන්නත් පුළුවන්.
3. **Enter** ඔබන්න.

මේ command එකෙන් කරන්නේ මේ ටිකයි:

- `cd (...Desktop)`: Desktop එකට යනවා. Files හදන්නේ එතන, හොයාගන්න ලේසි වෙන්න.
- `SecurityProtocol ... 3072`: පරණ Windows 10 වලත් GitHub එකෙන් download කරන්න පුළුවන් වෙන්න TLS 1.2 සක්‍රිය කරනවා.
- `irm ... -OutFile Check-UsedPC.ps1`: Script එක GitHub එකෙන් Desktop එකට download කරනවා.
- `powershell -ExecutionPolicy Bypass -File ...`: Script එක run කරනවා. "Bypass" කියන්නේ මේ එක වතාවට විතරයි. PC එකේ settings වෙනස් වෙන්නේ නෑ.

**පියවර 3: බලාගෙන ඉන්න (විනාඩි 20-30)**

1. ඉස්සෙල්ලම `The report will be saved in: C:\Users\...\Desktop` කියලා පෙන්නයි. Report එක යන්නේ ඒ folder එකට.
2. ඊට පස්සේ `== ... ==` කියලා කොටස් එකින් එක පෙන්නයි. ඒ කොටස් තමයි CPU, RAM, disk, battery වගේ පරීක්ෂණ.
3. **කවුළුව ඇතුළේ click කරන්න එපා.** Click කළොත් check එක නතර වෙලා (pause) තියෙනවා. කවුළුවේ නම **"Select"** වලින් පටන් ගන්නවා නම් **Esc** ඔබන්න. එතකොට ආයෙත් පටන් ගන්නවා.
4. විනාඩි කීපයක් හිරවෙලා වගේ පේන්න පුළුවන්. Fan එකත් සද්ද වැඩි වෙන්න පුළුවන්. **ඒක සාමාන්‍යයි.** CPU stress test සහ disk test එක ඒ වෙලාවේ වෙන්නේ.
5. කවුළුව **වහන්න එපා.** වැහුවොත් report එක හැදෙන්නේ නෑ.

**පියවර 4: ප්‍රතිඵලය බලන්න**

1. අන්තිමට `VERDICT: GO` / `CAUTION` / `NO-GO` සහ **FINISHED** කියලා පෙන්නයි.
2. Report එක **Chrome / Edge browser එකේ ඉබේම ඇරෙනවා.**
3. ඇරුනේ නැත්නම් **Desktop** එකට ගිහින් **`PC-Report-....html`** file එක double-click කරන්න.
4. Desktop එකේ files 3ක් හැදෙනවා:
   - `PC-Report-<PC නම>-<දිනය>.html`: browser එකෙන් කියවන්න ලේසි report එක.
   - `PC-Report-<PC නම>-<දිනය>.txt`: ඒ report එකම සාමාන්‍ය text විදියට.
   - `PC-Log-<PC නම>-<දිනය>.txt`: කළු කවුළුවේ පෙන්නපු හැමදෙයක්ම, errors එක්කම. Check එක මැද හිරවුණත් මේක තියෙනවා.

### ක්‍රමය B: ZIP එක download කරලා double-click කරන්න (අන්තර්ජාලය නැති PC වලටත්)

**ගෙදරදීම (කලින්):**

1. https://github.com/JamithNimantha/used-pc-check විවෘත කරන්න.
2. කොළ පාට **Code** බොත්තම click කරන්න. ඊට පස්සේ **Download ZIP** click කරන්න.
3. **Downloads** folder එකට යන්න. `used-pc-check-main.zip` උඩ **right-click** කරලා **Extract All** තෝරන්න. ඊට පස්සේ **Extract** ඔබන්න.
4. Extract කරපු `used-pc-check-main` folder එක **USB stick** එකකට copy කරන්න.

**පරීක්ෂා කරන PC එකේ:**

1. USB stick එක ගහන්න. **File Explorer** එකෙන් ඒක අරින්න.
2. `used-pc-check-main` folder එක අරින්න. ඇතුළේ තව එකක් තිබුණොත් ඒකත් අරින්න. **`pc-check`** folder එක පේනකම් යන්න. ඒක අරින්න.
3. **`Run-Check.bat`** double-click කරන්න.
   - නිල් කොටුවක **"Windows protected your PC"** කියලා ආවොත්: **More info** click කරලා **Run anyway** ඔබන්න.
   - **"Do you want to allow this app to make changes?"** කියලා ආවොත්: **Yes** ඔබන්න.
4. කළු කවුළුවක් ඇරිලා වැඩ පටන් ගන්නවා. **FINISHED** කියනකම් PC එක අල්ලන්න එපා. ඉහත **පියවර 3** බලන්න.
5. ඉවර වුණාම report එක browser එකේ ඇරෙනවා. Files තියෙන්නේ USB stick එකේ `pc-check` folder එකේ.
6. කවුළුව වහන්න ඕනෑම key එකක් ඔබන්න.

---

## 🔍 Report එක කියවන හැටි

- **තීරණය (verdict)** ඉහළින්ම තියෙනවා.
- ඊට පහළ **Component health** කොටසේ හැම කොටසක්ම **Good** (හොඳයි), **Check** (බලන්න), නැත්නම් **BAD** (නරකයි) කියලා තියෙනවා. ඒ හැමකටම කෙටි හේතුවකුත් තියෙනවා.
- **Not tested** කියන්නේ ඒ කොටස මේ PC එකේ මනින්න බැරි වුණා කියන එක විතරයි. **ඒක දෝෂයක් නෙවෙයි.**
- **Could not check / how to fix** කොටසේ තියෙන්නේ බලන්න බැරි වුණු දේවල් සහ ඒවා බලන්න පුළුවන් හැටි.
- Software එකකට බලන්න බැරි දේවල් අතින් බලන්න:
  - screen එක (dead pixels, ඉරි)
  - keyboard එකේ හැම key එකම
  - touchpad එක
  - speakers, webcam, microphone
  - හැම USB port එකක්ම
  - charger එක
  - hinges (මූඩියේ සන්ධි)
  - fan එකේ සද්දය
  - BIOS password: PC එක on වෙද්දී **F2** හෝ **Del** ඔබලා බලන්න.

> 🔒 Report සහ log files වල PC එකේ serial numbers සහ නම තියෙනවා. ඒ නිසා Facebook වගේ තැන්වල public post කරන්න එපා. උදව් කරන කෙනාට විතරක් WhatsApp / email එකෙන් යවන්න.

---

## ❓ ප්‍රශ්න ආවොත්

| පෙන්නන දේ | කරන්න ඕනෙ දේ |
|---|---|
| `'irm' is not recognized` හෝ `'cd' ... The system cannot find the path` | ඔයා **Command Prompt** එකේ ඉන්නේ. **ක්‍රමය A → පියවර 1** අනුව **Windows PowerShell** අරින්න |
| `Could not create SSL/TLS secure channel` හෝ download error එකක් | අන්තර්ජාලය තියෙනවද බලන්න. ඊට පස්සේ command එක **මුළු පේළියම** ආයෙත් paste කරන්න. ඒකේ TLS කොටස තියෙන්න ඕනෙ. නැත්නම් **ක්‍රමය B** පාවිච්චි කරන්න |
| `running scripts is disabled on this system` | Command එකෙන් කොටසක් අතඇරිලා. `-ExecutionPolicy Bypass` එක්කම **මුළු පේළියම** paste කරන්න |
| `Not running as Administrator` කියලා කහ පාටින් පෙන්නනවා | Check එක run වෙනවා, ඒත් disk health වගේ විස්තර අඩු වෙනවා. කවුළුව වහලා **Run as administrator** එකෙන් ආයෙත් කරන්න |
| කවුළුවේ නම **"Select ..."** වලින් පටන් ගන්නවා, කිසිම දෙයක් වෙන්නේ නෑ | කවුළුව ඇතුළේ click වෙලා. **Esc** ඔබන්න |
| රතු අකුරු පෙන්නනවා | සාමාන්‍යයෙන් check එක දිගටම යනවා. Report එකේ "could not check" කොටසේ ඒක සඳහන් වෙනවා. ඒ රතු අකුරු `PC-Log-....txt` එකෙත් save වෙනවා |
| පැයකට වඩා හිරවෙලා වගේ | එක පාරක් **Esc** ඔබන්න. ඊටත් වෙනසක් නැත්නම් කවුළුව වහලා Desktop එකේ (හෝ USB එකේ) තියෙන `PC-Log-....txt` එක යවන්න. ඒකෙන් හිරවුණේ කොතනද කියලා පේනවා |
| **Report එක පෙන්නුවේ නෑ / හොයාගන්න බෑ** | **Desktop** එකේ `PC-Report-` වලින් පටන් ගන්න files බලන්න. කවුළුවේ අන්තිමට `Report saved:` යටතේ ඒ files තියෙන හරියටම තැන පෙන්නනවා. පරණ version එකක් පාවිච්චි කළා නම් `C:\Windows\System32` folder එකේ `PC-Report-` හොයන්න |
| `This Check-UsedPC.ps1 is an old version` (ක්‍රමය B) | පරණ files මිශ්‍ර වෙලා. ZIP එක ආයෙත් download කරලා අලුත් folder එකකට extract කරන්න |
| **Yes** ඔබලත් කිසිම දෙයක් වෙන්නේ නෑ | ඔයාගේ account එක administrator නෙවෙයි. අයිතිකාරයාගේ account එකෙන් ලොග් වෙන්න, නැත්නම් ඔහුගේ admin password එක දෙන්න |
| Mac එකක් හෝ Windows නැති PC එකක් | `pccheck.sh` පාවිච්චි කරන්න. [README.md](README.md) බලන්න |

### උදව් ඉල්ලනකොට යවන්න ඕනෙ දේවල්

1. Desktop එකේ (හෝ USB එකේ `pc-check` folder එකේ) තියෙන **`PC-Log-....txt`** file එක.
2. **`PC-Report-....txt`** file එක, හැදුනා නම්.
3. File එකක් හැදුනේ නැත්නම්: PowerShell කවුළුවේ **screenshot** එකක්. **Windows key + Shift + S** ඔබලා ගන්න පුළුවන්, නැත්නම් phone එකෙන් photo එකක් ගන්න.
