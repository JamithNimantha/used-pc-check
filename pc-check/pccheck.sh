#!/usr/bin/env bash
# pccheck.sh - health check + load test for a used PC / laptop / Mac.
#
# Runs on Linux (incl. an Ubuntu live USB) and macOS using only tools that ship
# with the OS (bash, awk, sed, dd, gzip). Better tools are used when present:
# smartctl, dmidecode, stress-ng, memtester, glmark2, nmcli, bluetoothctl, sensors.
# Windows: use Check-UsedPC.ps1 instead.
#
# Writes pccheck-<host>-<date>.txt and .html with a GO / CAUTION / NO-GO verdict.
# Nothing is sent over the network. Disk tests create (and delete) one temp file;
# raw whole-disk tests (Linux, root) are READ-ONLY.
#
#   sudo bash pccheck.sh                    # Linux live USB: full run
#   bash pccheck.sh --quick                 # macOS: short run
#   sudo bash pccheck.sh --interactive --expect-cpu 8400T --redact
#
# Compatible with bash 3.2 (macOS default).

VERSION="1.0.0"
OS="$(uname -s)"
STRESS_MIN=3; DISK_MB=1024; RAM_MB=0; MIN_RAM_GB=8
OUT=""; REDACT=0; INTERACTIVE=0; EXPECT_CPU=""; DISK_PATH=""
SKIP_STRESS=0; SKIP_DISK=0; SKIP_RAM=0; SKIP_GPU=0; NO_WRITE=0; SKIP_RAW=0
LAPTOP=0; LIVE=0; PIDS=""; INSTALL=auto; PM=""; BREW=""
# facts collected by the checks, used by the suitability rating at the end
CPU_NAME=""; RAM_GBF=0; VIRT=-1; ETH_PRESENT=0; ETH_SPEED=0; SLOT_FREE=-1; BAT_HEALTH=-1; IGPU=0; DGPU=0

usage() {
  cat <<EOF
pccheck.sh $VERSION - health check and load test for used PCs/laptops/Macs
  --quick               short run (30 s CPU, 256 MB disk, 128 MB RAM)
  --stress-minutes N    CPU stress duration (default 3)
  --disk-mb N           disk test size in MB (default 1024; use 8192 to expose SMR)
  --disk-path DIR       directory to write-test (default: auto-detect)
  --ram-mb N            RAM test size in MB (default: 25% of free RAM, max 1024)
  --expect-cpu REGEX    warn if the CPU name does not match (e.g. 8400T)
  --min-ram-gb N        warn below this RAM (default 8)
  --interactive         prompt for manual checks (screen, keyboard, ports...)
  --redact              strip serials, MAC addresses and hostname from reports
  --no-write            never write test files
  --install | --yes     install missing helper tools without asking (apt on Linux, Homebrew on macOS)
  --no-install          never install anything
                        (default: auto-install on a live USB, ask first on an installed system)
  --skip-stress | --skip-disk | --skip-ram | --skip-gpu | --skip-raw
  --out DIR             report folder (default: next to the script, else \$HOME)
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --quick) STRESS_MIN="0.5"; DISK_MB=256; RAM_MB=128 ;;
    --stress-minutes) STRESS_MIN="$2"; shift ;;
    --disk-mb) DISK_MB="$2"; shift ;;
    --disk-path) DISK_PATH="$2"; shift ;;
    --ram-mb) RAM_MB="$2"; shift ;;
    --expect-cpu) EXPECT_CPU="$2"; shift ;;
    --min-ram-gb) MIN_RAM_GB="$2"; shift ;;
    --interactive) INTERACTIVE=1 ;;
    --redact) REDACT=1 ;;
    --no-write) NO_WRITE=1 ;;
    --install|--yes) INSTALL=yes ;;
    --no-install) INSTALL=no ;;
    --skip-stress) SKIP_STRESS=1 ;;
    --skip-disk) SKIP_DISK=1 ;;
    --skip-ram) SKIP_RAM=1 ;;
    --skip-gpu) SKIP_GPU=1 ;;
    --skip-raw) SKIP_RAW=1 ;;
    --out) OUT="$2"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1"; usage; exit 2 ;;
  esac
  shift
done

case "$OS" in Linux|Darwin) ;; *) echo "Unsupported OS: $OS (use Check-UsedPC.ps1 on Windows)"; exit 2 ;; esac

WORK="$(mktemp -d 2>/dev/null || mktemp -d -t pccheck)"
FINDINGS="$WORK/findings"; SECTIONS="$WORK/sections"; SECRETS="$WORK/secrets"
TOOLS="$WORK/tools"; GAPS="$WORK/gaps"; INV="$WORK/inventory"; INV_STO="$WORK/inv_storage"
: > "$FINDINGS"; : > "$SECTIONS"; : > "$SECRETS"; : > "$TOOLS"; : > "$GAPS"; : > "$INV"; : > "$INV_STO"

cleanup() {
  [ -n "$PIDS" ] && kill $PIDS 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'echo; echo "interrupted"; exit 130' INT TERM

# ---------------------------------------------------------------- helpers
have() { command -v "$1" >/dev/null 2>&1; }
is_root() { [ "$(id -u)" = "0" ]; }
rd() { [ -r "$1" ] && tr -d '\n' < "$1" 2>/dev/null; }
now() { perl -MTime::HiRes=time -e 'printf "%.3f", time' 2>/dev/null || date +%s; }
gt0() { [ -n "$1" ] && [ "$1" -gt 0 ] 2>/dev/null; }
mbfree() { df -Pk "$1" 2>/dev/null | awk 'NR==2{print int($4/1024)}'; }

add() { # add STATUS AREA TEXT...
  local s="$1" a="$2"; shift 2
  printf '%s|%s|%s\n' "$s" "$a" "$*" >> "$FINDINGS"
  local col=""
  case "$s" in FAIL) col=31 ;; WARN) col=33 ;; OK) col=32 ;; INFO) col=36 ;; esac
  if [ -t 1 ]; then printf '\033[%sm[%s]\033[0m %s: %s\n' "$col" "$s" "$a" "$*"
  else printf '[%s] %s: %s\n' "$s" "$a" "$*"; fi
}
section() { { printf '=== %s ===\n' "$1"; cat; printf '\n'; } >> "$SECTIONS"; }
secret() { [ -n "$1" ] && [ "${#1}" -ge 4 ] && printf '%s\n' "$1" >> "$SECRETS"; }
step() { printf '\n== %s ==\n' "$1"; }
# gap WHAT REMEDY: something that could not be read/run, with how to fix it (listed in the report)
gap() { printf '%s\t%s\n' "$1" "$2" >> "$GAPS"; }
# inv GROUP KEY VALUE: one line of the hardware inventory (empty values are skipped)
inv() { [ -n "${3//[ |\/,:-]/}" ] || return 0; printf '%s\t%s\t%s\n' "$1" "$2" "$(printf '%s' "$3" | tr '\t\n' '  ')" >> "$INV"; }

# ---------------------------------------------------------------- helper tool management
detect_live() {
  if [ "$OS" = Linux ] && { [ -d /cdrom ] || grep -q 'boot=casper' /proc/cmdline 2>/dev/null; }; then LIVE=1; fi
}
detect_pm() {
  local b
  if [ "$OS" = Darwin ]; then
    BREW=$(command -v brew 2>/dev/null)
    if [ -z "$BREW" ]; then for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x "$b" ] && { BREW="$b"; break; }; done; fi
    if [ -n "$BREW" ]; then PATH="$(dirname "$BREW"):$PATH"; export PATH; PM=brew; fi
  elif have apt-get; then PM=apt
  elif have dnf; then PM=dnf
  elif have pacman; then PM=pacman
  fi
}
pkg_for() { # tool name -> package name for this package manager
  case "$1" in
    smartctl) echo smartmontools ;;
    lspci) echo pciutils ;;
    lsusb) echo usbutils ;;
    bluetoothctl) [ "$PM" = pacman ] && echo bluez-utils || echo bluez ;;
    nmcli) [ "$PM" = apt ] && echo network-manager || echo NetworkManager ;;
    rfkill) [ "$PM" = apt ] && echo rfkill || echo util-linux ;;
    *) echo "$1" ;;
  esac
}
combined_hint() { # tools... -> one install command a human can paste
  local pk="" t
  for t in $1; do pk="$pk $(pkg_for "$t")"; done
  case "$OS:$PM" in
    Darwin:*) echo "brew install$pk   (Homebrew: https://brew.sh)" ;;
    Linux:apt) echo "sudo apt update && sudo apt install -y$pk" ;;
    Linux:dnf) echo "sudo dnf install -y$pk" ;;
    Linux:pacman) echo "sudo pacman -S --noconfirm$pk" ;;
    *) echo "install these packages with your package manager:$pk" ;;
  esac
}
tool_why() {
  case "$1" in
    smartctl) echo "full SMART disk health (bad sectors, wear, hours)" ;;
    dmidecode) echo "RAM slots, type, speed and part numbers" ;;
    stress-ng) echo "stronger RAM/CPU stress tests" ;;
    memtester) echo "RAM test" ;;
    glmark2) echo "GPU load test" ;;
    lspci) echo "GPU and PCI device names" ;;
    lsusb) echo "USB device names" ;;
    bluetoothctl) echo "Bluetooth scan test" ;;
    rfkill) echo "detect blocked Wi-Fi/Bluetooth radios" ;;
    nmcli) echo "Wi-Fi scan test" ;;
    mokutil) echo "Secure Boot state" ;;
    *) echo "$1" ;;
  esac
}
install_tools() { # tools...  (best effort; failures are reported, never fatal)
  local log="$WORK/install.log" t p SUDO=""
  : > "$log"
  case "$OS" in
    Linux)
      if [ "$PM" != apt ]; then
        add WARN Tools "Automatic install only supports apt (Ubuntu/Debian). On this system run: $(combined_hint "$1")"; return 1
      fi
      if ! is_root; then
        if have sudo; then SUDO=sudo; else add WARN Tools "Installing needs root: re-run with sudo."; return 1; fi
      fi
      echo "  updating package lists (needs internet)..."
      if ! $SUDO env DEBIAN_FRONTEND=noninteractive apt-get update -qq >>"$log" 2>&1; then
        add WARN Tools "apt-get update failed (no internet, or the repository is unreachable): tools were NOT installed. Connect to the network and re-run, or install by hand."
        tail -5 "$log" | section "Tool install log"; return 1
      fi
      for t in $1; do
        p=$(pkg_for "$t"); echo "  installing $p ..."
        if ! $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$p" >>"$log" 2>&1; then
          if grep -qiE 'could not resolve|failed to fetch|temporary failure|unable to locate|network is unreachable|no route' "$log"; then
            add WARN Tools "No internet (or the package repository is unreachable), so tools could not be installed. Connect to the network and re-run, or install by hand: $(combined_hint "$1")"
            break
          fi
          add INFO Tools "could not install package '$p' (see the install log in the report)."
        fi
      done ;;
    Darwin)
      if [ -z "$BREW" ]; then
        add WARN Tools "Homebrew is not installed, so tools cannot be added automatically. Install Homebrew from https://brew.sh (this script never runs remote installers for you), then re-run."; return 1
      fi
      for t in $1; do
        p=$(pkg_for "$t"); echo "  brew install $p ..."
        if is_root; then
          if [ -n "${SUDO_USER:-}" ]; then
            sudo -u "$SUDO_USER" env HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 "$BREW" install "$p" >>"$log" 2>&1 || add INFO Tools "brew could not install '$p' (see the install log in the report)."
          else
            add WARN Tools "Homebrew refuses to run as root. Re-run as your normal user (without sudo), or run: $(combined_hint "$1")"; return 1
          fi
        else
          env HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 "$BREW" install "$p" >>"$log" 2>&1 || add INFO Tools "brew could not install '$p' (see the install log in the report)."
        fi
      done ;;
  esac
  [ -s "$log" ] && tail -8 "$log" | section "Tool install log (last lines)"
  return 0
}
ensure_tools() {
  local want missing="" still="" t a do=0
  detect_live; detect_pm
  if [ "$OS" = Linux ]; then want="smartctl dmidecode stress-ng memtester glmark2 lspci lsusb bluetoothctl rfkill nmcli mokutil"
  else want="smartctl stress-ng memtester"; fi
  for t in $want; do
    if have "$t"; then printf '%s\tpresent\t%s\t\n' "$t" "$(tool_why "$t")" >> "$TOOLS"; else missing="$missing $t"; fi
  done
  if [ -z "$missing" ]; then add OK Tools "All helper tools are available."; return 0; fi
  echo "  missing:$missing"
  case "$INSTALL" in
    yes) do=1 ;;
    no) do=0 ;;
    *) if [ "$LIVE" = 1 ]; then do=1
       elif [ -t 0 ] && [ -t 1 ]; then
         printf '  Install the missing tools now? This runs: %s\n  [y/N] ' "$(combined_hint "$missing")"; read -r a
         case "$a" in y*|Y*) do=1 ;; esac
       fi ;;
  esac
  if [ "$do" = 1 ]; then install_tools "$missing"
  elif [ "$INSTALL" = no ]; then echo "  (--no-install: not installing anything)"
  else echo "  (not installing: re-run with --install to install them automatically)"; fi
  for t in $missing; do
    if have "$t"; then
      printf '%s\tinstalled now\t%s\t\n' "$t" "$(tool_why "$t")" >> "$TOOLS"
    else
      still="$still $t"
      printf '%s\tNOT AVAILABLE\t%s\t%s\n' "$t" "$(tool_why "$t")" "$(combined_hint "$t")" >> "$TOOLS"
    fi
  done
  if [ -n "$still" ]; then
    add INFO Tools "Not available:$still. These checks are skipped or reduced: $(for t in $still; do printf '%s; ' "$(tool_why "$t")"; done)"
    add INFO Tools "To enable them: $(combined_hint "$still")"
    gap "helper tools:$still" "$(combined_hint "$still")"
  fi
  return 0
}

SMR_RE='WD10SPZX|WD20SPZX|WD20EFAX|WD40EFAX|WD60EFAX|WD20EZAZ|WD40EZAZ|WD60EZAZ|ST1000LM048|ST2000LM015|ST3000LM024|ST4000LM024|ST5000LM000|ST2000DM008|ST4000DM004|ST8000DM004'

# ---------------------------------------------------------------- checks
check_system() {
  local vendor product serial bios chassis label
  if [ "$OS" = Linux ]; then
    vendor=$(rd /sys/class/dmi/id/sys_vendor); product=$(rd /sys/class/dmi/id/product_name)
    serial=$(rd /sys/class/dmi/id/product_serial); secret "$serial"
    bios="$(rd /sys/class/dmi/id/bios_vendor) $(rd /sys/class/dmi/id/bios_version) $(rd /sys/class/dmi/id/bios_date)"
    chassis=$(rd /sys/class/dmi/id/chassis_type)
    case "$chassis" in 8|9|10|11|14|30|31|32) LAPTOP=1 ;; esac
    if [ -d /cdrom ] || grep -q 'boot=casper' /proc/cmdline 2>/dev/null; then LIVE=1; fi
    label="$vendor $product"
    { echo "Vendor    : $vendor"; echo "Product   : $product"; echo "Serial    : $serial"
      echo "BIOS      : $bios"; echo "Chassis   : $chassis"; echo "Kernel    : $(uname -r)"
      [ -d /sys/firmware/efi ] && echo "Boot mode : UEFI" || echo "Boot mode : Legacy BIOS"; } | section "System"
  else
    HW="$(system_profiler SPHardwareDataType 2>/dev/null)"
    local f; f() { printf '%s\n' "$HW" | sed -n "s/^ *$1: *//p" | head -1; }
    product="$(f 'Model Name') ($(f 'Model Identifier'))"
    serial="$(f 'Serial Number (system)')"; secret "$serial"
    MAC_ACT="$(f 'Activation Lock Status')"
    case "$product" in *Book*) LAPTOP=1 ;; esac
    label="Apple $product"
    printf '%s\n' "$HW" | grep -viE 'UUID|UDID' | section "System"
  fi
  [ -z "${label// /}" ] && label="Unknown machine, no DMI data ($(uname -m))"
  [ "$LAPTOP" = 1 ] && label="$label (laptop)"
  add INFO System "$label"
  MACHINE="$label"
  [ "$LIVE" = 1 ] && add OK System "Running from a live USB: the internal disk is not in use, so tests are safe."
  if [ "$(id -u)" != 0 ]; then
    add INFO System "Not root: SMART, RAM slot details, raw disk reads and kernel logs need 'sudo'."
  fi
}

check_locks() {
  if [ "$OS" = Darwin ]; then
    case "$(printf '%s' "$MAC_ACT" | tr 'A-Z' 'a-z')" in
      *enabled*) add FAIL Locks "Activation Lock is ENABLED. The seller must sign out of iCloud. Do not buy." ;;
      *disabled*) add OK Locks "Activation Lock is not enabled." ;;
    esac
    if profiles status -type enrollment 2>/dev/null | grep -Eq '(MDM enrollment|Enrolled via DEP): Yes'; then
      add FAIL Locks "Mac is enrolled in MDM/DEP (company-managed): it can be remotely locked."
    fi
  else
    local enc
    enc=$(lsblk -ndo NAME,FSTYPE 2>/dev/null | grep -E 'BitLocker|crypto_LUKS' | awk '{print $1}' | tr '\n' ' ')
    if [ -n "$enc" ]; then add WARN Locks "Encrypted volume(s): $enc. Ask the seller to decrypt or wipe the drive."
    else add OK Locks "No BitLocker/LUKS volumes seen."; fi
  fi
  add INFO Locks "Also check by hand: BIOS/UEFI password, Windows account lock, Apple ID sign-out."
}

check_cpu() {
  local name cores threads virt flags
  if [ "$OS" = Linux ]; then
    name=$(grep -m1 'model name' /proc/cpuinfo | sed 's/.*: *//')
    [ -z "$name" ] && name=$(lscpu 2>/dev/null | sed -n 's/^Model name: *//p' | head -1)
    case "$name" in ""|"-") name="unknown CPU ($(uname -m))" ;; esac
    threads=$(grep -c '^processor' /proc/cpuinfo)
    [ "$threads" -gt 0 ] 2>/dev/null || threads=$(nproc 2>/dev/null || echo 1)
    cores=$(lscpu 2>/dev/null | awk -F: '/^Core\(s\) per socket/{c=$2+0} /^Socket\(s\)/{s=$2+0} END{if(c&&s)print c*s}')
    [ -z "$cores" ] && cores=$threads
    flags=$(grep -m1 '^flags' /proc/cpuinfo)
    if echo "$flags" | grep -qwE 'vmx|svm'; then virt=1; else virt=0; fi
    if echo "$flags" | grep -qw hypervisor; then add INFO CPU "Running inside a VM: results do not reflect the hardware."; fi
  else
    name=$(sysctl -n machdep.cpu.brand_string 2>/dev/null)
    cores=$(sysctl -n hw.physicalcpu); threads=$(sysctl -n hw.logicalcpu)
    [ "$(sysctl -n kern.hv_support 2>/dev/null)" = 1 ] && virt=1 || virt=0
  fi
  NTHREADS="$threads"; CPU_NAME="$name"; VIRT="$virt"
  printf 'Name    : %s\nCores   : %s\nThreads : %s\nVirt    : %s\n' "$name" "$cores" "$threads" "$virt" | section "CPU"
  add INFO CPU "$name, $cores cores / $threads threads"
  if [ -n "$EXPECT_CPU" ]; then
    if echo "$name" | grep -Eiq "$EXPECT_CPU"; then add OK CPU "Matches the advertised CPU ($EXPECT_CPU)."
    else add WARN CPU "CPU is '$name', which does not match the advertised '$EXPECT_CPU'."; fi
  fi
  case "$(uname -m)" in
    x86_64|i?86|amd64)
      if [ "$virt" = 1 ]; then add OK CPU "Hardware virtualization (VT-x/AMD-V) is available."
      else add INFO CPU "Virtualization reported OFF. Only matters if you want VMs/Docker/emulators; usually a BIOS toggle."; fi ;;
    *) [ "$OS" = Darwin ] || add INFO CPU "Non-x86 CPU ($(uname -m)): virtualization flags not checked." ;;
  esac
}

check_memory() {
  local total_gb rows slots used max
  if [ "$OS" = Linux ]; then
    total_gb=$(awk '/MemTotal/{printf "%.1f", $2/1024/1024}' /proc/meminfo)
    if is_root && have dmidecode; then
      rows=$(dmidecode -t memory 2>/dev/null | awk '
        /^Physical Memory Array/ {arr=1}
        arr && /Maximum Capacity:/ {sub(/.*: */,""); max=$0}
        arr && /Number Of Devices:/ {sub(/.*: */,""); slots=$0}
        /^Memory Device$/ {arr=0; dev=1; size=loc=typ=form=spd=part=""}
        dev && /^[ \t]+Size:/ {sub(/.*Size: */,""); size=$0}
        dev && /^[ \t]+Locator:/ {sub(/.*Locator: */,""); loc=$0}
        dev && /^[ \t]+Type:/ {sub(/.*Type: */,""); typ=$0}
        dev && /^[ \t]+Form Factor:/ {sub(/.*Form Factor: */,""); form=$0}
        dev && /^[ \t]+Configured (Memory|Clock) Speed:/ {sub(/.*Speed: */,""); spd=$0}
        dev && /^[ \t]+Part Number:/ {sub(/.*Part Number: */,""); part=$0}
        dev && /^$/ { if (size != "" && size !~ /No Module/) print "ROW|" loc "|" size "|" typ "|" form "|" spd "|" part; dev=0 }
        END {print "ARR|" slots "|" max}')
      printf '%s\n' "$rows" | grep '^ROW' | tr '|' '\t' | section "Memory modules"
      used=$(printf '%s\n' "$rows" | grep -c '^ROW')
      slots=$(printf '%s\n' "$rows" | grep '^ARR' | cut -d'|' -f2)
      max=$(printf '%s\n' "$rows" | grep '^ARR' | cut -d'|' -f3)
    else
      add INFO Memory "Run as root with dmidecode installed to see slots, DDR type and speed."
    fi
  else
    total_gb=$(sysctl -n hw.memsize | awk '{printf "%.1f", $1/1024/1024/1024}')
    add INFO Memory "Mac RAM is not upgradeable after purchase."
  fi
  add INFO Memory "${total_gb} GB installed"
  RAM_GBF="${total_gb:-0}"
  if awk -v t="$total_gb" -v m="$MIN_RAM_GB" 'BEGIN{exit !(t+0 < m+0)}'; then
    add WARN Memory "Only ${total_gb} GB RAM (target at least ${MIN_RAM_GB} GB)."
  fi
  if [ -n "$slots" ] && [ "$slots" -gt 0 ] 2>/dev/null; then
    add INFO Memory "$used of $slots slots used, platform max $max."
    if [ "$used" -lt "$slots" ]; then SLOT_FREE=1; add OK Memory "Free RAM slot: easy upgrade."
    else SLOT_FREE=0; add WARN Memory "All RAM slots used: upgrading means replacing sticks."; fi
  fi
}

smart_one() { # smart_one DEV [smartctl args]
  local dev="$1"; shift
  local out model serial rot attr realloc pending offunc crc hours pct media crit nh
  out=$(smartctl -a "$@" "$dev" 2>/dev/null)
  if [ -z "$out" ] || ! echo "$out" | grep -qi 'smart\|model\|product'; then
    add WARN "Disk $dev" "smartctl returned no data (run as root?)."; return
  fi
  model=$(echo "$out" | sed -n -e 's/^Device Model: *//p' -e 's/^Model Number: *//p' -e 's/^Product: *//p' | head -1)
  serial=$(echo "$out" | sed -n 's/^Serial Number: *//p' | head -1); secret "$serial"
  rot=$(echo "$out" | sed -n 's/^Rotation Rate: *//p' | head -1)
  if [ -z "$model" ]; then
    add INFO "Disk" "$(printf '%s' "$dev" | cut -c1-40): no SMART data (USB bridge or device not supported by smartctl)."; return
  fi
  local a="Disk ${model:-$dev}"
  if echo "$out" | grep -q 'test result: PASSED\|SMART Health Status: OK'; then add OK "$a" "SMART health PASSED."
  elif echo "$out" | grep -q 'test result: FAILED'; then add FAIL "$a" "SMART overall health is FAILING."; fi
  attr() { echo "$out" | awk -v id="$1" '$1==id {print $10; exit}'; }
  realloc=$(attr 5); pending=$(attr 197); offunc=$(attr 198); crc=$(attr 199)
  hours=$(echo "$out" | awk '$2=="Power_On_Hours" {print $10; exit}')
  gt0 "$realloc" && add FAIL "$a" "Reallocated sectors = $realloc: the drive is failing or damaged."
  gt0 "$pending" && add FAIL "$a" "Current pending sectors = $pending: the drive is failing."
  gt0 "$offunc" && add FAIL "$a" "Offline uncorrectable sectors = $offunc: the drive is failing."
  gt0 "$crc" && add WARN "$a" "UDMA CRC errors = $crc (usually a bad SATA cable/port)."
  pct=$(echo "$out" | sed -n 's/^Percentage Used: *\([0-9]*\)%.*/\1/p' | head -1)
  media=$(echo "$out" | sed -n 's/^Media and Data Integrity Errors: *\([0-9]*\).*/\1/p' | head -1)
  crit=$(echo "$out" | sed -n 's/^Critical Warning: *0x\([0-9a-fA-F]*\).*/\1/p' | head -1)
  nh=$(echo "$out" | sed -n 's/^Power On Hours: *\([0-9,]*\).*/\1/p' | head -1 | tr -d ,)
  [ -n "$nh" ] && hours="$nh"
  gt0 "$media" && add FAIL "$a" "NVMe media errors = $media."
  [ -n "$crit" ] && [ "$crit" != 00 ] && [ "$crit" != 0 ] && add FAIL "$a" "NVMe critical warning flag = 0x$crit."
  if [ -n "$pct" ]; then
    if [ "$pct" -ge 80 ]; then add WARN "$a" "SSD wear: $pct% of rated life used."; else add INFO "$a" "SSD wear: $pct% used."; fi
  fi
  if [ -n "$hours" ]; then
    if [ "$hours" -gt 35000 ] 2>/dev/null; then add WARN "$a" "$hours power-on hours (heavily used drive)."
    else add INFO "$a" "$hours power-on hours."; fi
  fi
  if echo "$model" | grep -Eiq "$SMR_RE"; then add WARN "$a" "Model is commonly reported as SMR: slow on long writes, poor for backups/ZFS."
  elif echo "$rot" | grep -qi 'rpm'; then add INFO "$a" "Spinning disk ($rot): look up the exact model for SMR recording."; fi
  local dtype="SSD" cap gbv=0 smr=0
  echo "$rot" | grep -qi 'rpm' && dtype=HDD
  cap=$(echo "$out" | sed -n -e 's/^User Capacity: *\([0-9,]*\) bytes.*/\1/p' -e 's/^Total NVM Capacity: *\([0-9,]*\).*/\1/p' | head -1 | tr -d ,)
  [ -n "$cap" ] && gbv=$((cap / 1000000000))
  echo "$model" | grep -Eiq "$SMR_RE" && smr=1
  echo "$dtype|$gbv|$smr" >> "$WORK/diskfacts"
  printf '%-32s %-10s hours=%s wear=%s  (%s)\n' "${model:-?}" "${rot:-SSD/NVMe}" "${hours:-?}" "${pct:-n/a}" "$(printf '%s' "$dev" | cut -c1-24)" >> "$WORK/disklist"
}

check_disks() {
  : > "$WORK/disklist"
  local scanned=0
  if have smartctl; then
    # scan lines look like "<device> -d <type> # comment"; macOS device names contain spaces
    local line dev dtype
    while IFS= read -r line; do
      line="${line%%#*}"; [ -z "${line// /}" ] && continue
      case "$line" in
        *" -d "*) dev="${line%% -d *}"; dtype="${line##* -d }"; dtype="${dtype%% *}"; scanned=1; smart_one "$dev" -d "$dtype" ;;
        *) dev="${line%% *}"; scanned=1; smart_one "$dev" ;;
      esac
    done <<EOF
$(smartctl --scan 2>/dev/null)
EOF
  fi
  if [ "$scanned" = 0 ] || ! [ -s "$WORK/disklist" ]; then
    if [ "$OS" = Darwin ]; then
      diskutil info -all 2>/dev/null | awk '
        /Device \/ Media Name:/ {sub(/.*: */,""); name=$0}
        /SMART Status:/ {sub(/.*: */,""); print name "|" $0}' | while IFS='|' read -r n st; do
          case "$st" in
            Verified*) add OK "Disk $n" "SMART status: Verified." ;;
            *ail*) add FAIL "Disk $n" "SMART status: $st." ;;
            *) add INFO "Disk $n" "SMART status: $st." ;;
          esac
          echo "$n  SMART=$st" >> "$WORK/disklist"
        done
    fi
    if [ "$OS" = Linux ] && ! [ -s "$WORK/disklist" ]; then
      # no smartctl: at least list the disks so the report is not empty
      lsblk -dnb -o NAME,TYPE,SIZE,ROTA,TRAN,MODEL 2>/dev/null | awk '$2=="disk" && $1 !~ /^(loop|sr|ram|zram)/' | while read -r n ty sz ro tr md; do
        add INFO "Disk $n" "$((sz / 1000000000)) GB $([ "$ro" = 1 ] && echo HDD || echo SSD/NVMe) ${tr:+via $tr }${md}: no SMART data without smartctl."
        echo "/dev/$n  $((sz / 1000000000)) GB  $md" >> "$WORK/disklist"
        echo "$([ "$ro" = 1 ] && echo HDD || echo SSD)|$((sz / 1000000000))|$(echo "$md" | grep -Eiq "$SMR_RE" && echo 1 || echo 0)" >> "$WORK/diskfacts"
      done
    fi
    add INFO SMART "For full SMART install smartmontools (Linux: sudo apt install smartmontools, or open the Disks app and view SMART Data; macOS: brew install smartmontools)."
  fi
  if [ "$OS" = Linux ]; then lsblk -o NAME,MODEL,SIZE,ROTA,TRAN,TYPE,FSTYPE,MOUNTPOINT 2>/dev/null | section "Block devices"; fi
  section "Disks" < "$WORK/disklist"
  [ -s "$WORK/disklist" ] || add WARN Disks "No disks detected."
}

check_network() {
  # Ethernet
  local eth=0 p n st sp
  if [ "$OS" = Linux ]; then
    for p in /sys/class/net/*; do
      n=$(basename "$p")
      [ "$n" = lo ] && continue; [ -d "$p/wireless" ] && continue; [ -e "$p/device" ] || continue
      eth=1; ETH_PRESENT=1; st=$(rd "$p/operstate"); sp=$(rd "$p/speed"); secret "$(rd "$p/address")"
      if [ "$st" = up ] && [ "$sp" -gt "$ETH_SPEED" ] 2>/dev/null; then ETH_SPEED=$sp; fi
      add OK Ethernet "Wired adapter $n present (link $st)."
      if [ "$st" = up ] && [ -n "$sp" ] && [ "$sp" -gt 0 ] 2>/dev/null; then
        if [ "$sp" -lt 1000 ]; then add WARN Ethernet "$n linked at only ${sp} Mb/s: bad cable/port or 100 Mb NIC."
        else add OK Ethernet "$n linked at ${sp} Mb/s."; fi
      else add INFO Ethernet "$n has no link (no cable?): speed not tested."; fi
    done
  else
    local ports
    ports=$(networksetup -listallhardwareports 2>/dev/null | awk -F': ' '/Hardware Port/{p=$2} /^Device/{if (p !~ /Wi-?Fi|Bluetooth|Thunderbolt|iPhone|iPad/) print p " (" $2 ")"}' | tr '\n' ';')
    if [ -n "$ports" ]; then ETH_PRESENT=1; add INFO Ethernet "Wired adapters: $ports"
    else add INFO Ethernet "No Ethernet port or USB Ethernet adapter attached (Thunderbolt/USB-C only)."; fi
  fi
  [ "$eth" = 0 ] && [ "$OS" = Linux ] && add INFO Ethernet "No wired Ethernet adapter found."

  # Wi-Fi + Bluetooth
  if [ "$OS" = Linux ]; then
    local wl cnt
    wl=$(ls -d /sys/class/net/*/wireless 2>/dev/null | head -1 | cut -d/ -f5)
    if [ -z "$wl" ]; then
      [ "$LAPTOP" = 1 ] && add WARN Wi-Fi "No Wi-Fi adapter detected." || add INFO Wi-Fi "No Wi-Fi adapter detected."
    else
      add OK Wi-Fi "Adapter found: $wl"
      if have nmcli; then
        cnt=$(nmcli -t -f SSID dev wifi list --rescan yes 2>/dev/null | grep -c .)
      elif have iw && is_root; then
        cnt=$(iw dev "$wl" scan 2>/dev/null | grep -c '^BSS ')
      else cnt=""; fi
      if [ -z "$cnt" ]; then add INFO Wi-Fi "Could not scan (no nmcli/iw): connect to a network by hand to prove the radio works."
      elif [ "$cnt" -gt 0 ]; then add OK Wi-Fi "Scan works: $cnt networks visible."
      else add WARN Wi-Fi "Scan found 0 networks (antenna disconnected, radio blocked, or none in range)."; fi
    fi
    if have rfkill && rfkill list 2>/dev/null | grep -q 'blocked: yes'; then
      add WARN Radios "A radio is soft/hard blocked (rfkill): check the Wi-Fi/airplane key or BIOS."
    fi
    if ls /sys/class/bluetooth/hci* >/dev/null 2>&1; then
      add OK Bluetooth "Adapter found."
      if have bluetoothctl; then
        have rfkill && rfkill unblock bluetooth 2>/dev/null
        cnt=$(bluetoothctl --timeout 8 scan on 2>/dev/null | grep -c '\[NEW\] Device')
        if [ "$cnt" -gt 0 ]; then add OK Bluetooth "Scan saw $cnt device(s)."
        else add INFO Bluetooth "Scan saw no devices (none nearby, or radio off)."; fi
      fi
    else
      [ "$LAPTOP" = 1 ] && add WARN Bluetooth "No Bluetooth adapter detected." || add INFO Bluetooth "No Bluetooth adapter detected."
    fi
  else
    if system_profiler SPAirPortDataType 2>/dev/null | grep -q 'Card Type\|Interfaces:'; then add OK Wi-Fi "Wi-Fi adapter found."
    else add WARN Wi-Fi "No Wi-Fi interface reported."; fi
    if system_profiler SPBluetoothDataType 2>/dev/null | grep -Eq 'Chipset:|Address:|State:'; then add OK Bluetooth "Bluetooth controller found."
    else add WARN Bluetooth "No Bluetooth controller reported."; fi
  fi
}

check_gpu() {
  local list
  if [ "$OS" = Linux ]; then
    list=$(lspci -nnk 2>/dev/null | awk '/VGA|3D controller|Display controller/{print; getline; while ($0 ~ /^\t/) {if ($0 ~ /Kernel driver in use/) print; if (!getline) break}}')
    have nvidia-smi && nvidia-smi --query-gpu=name,driver_version,temperature.gpu,memory.total --format=csv,noheader 2>/dev/null | while read -r l; do add OK GPU "nvidia-smi: $l"; done
  else
    list=$(system_profiler SPDisplaysDataType 2>/dev/null | sed -n 's/^ *Chipset Model: *//p')
  fi
  printf '%s\n' "$list" | section "GPU"
  if [ -z "$list" ]; then add WARN GPU "No GPU detected."; return; fi
  if echo "$list" | grep -qi 'intel'; then IGPU=1; fi
  if echo "$list" | grep -qiE 'nvidia|radeon|amd'; then DGPU=1; fi
  printf '%s\n' "$list" | grep -v '^ *Kernel driver' | while read -r l; do [ -n "$l" ] && add INFO GPU "$l"; done
  if [ "$OS" = Linux ] && ! echo "$list" | grep -q 'Kernel driver in use'; then
    add WARN GPU "No kernel driver loaded for the GPU."
  fi
}

check_battery() {
  local b full design cyc health
  if [ "$OS" = Linux ]; then
    local found=0
    for b in /sys/class/power_supply/BAT*; do
      [ -d "$b" ] || continue; found=1
      full=$(rd "$b/energy_full"); [ -z "$full" ] && full=$(rd "$b/charge_full")
      design=$(rd "$b/energy_full_design"); [ -z "$design" ] && design=$(rd "$b/charge_full_design")
      cyc=$(rd "$b/cycle_count")
      if [ -n "$full" ] && [ -n "$design" ] && [ "$design" -gt 0 ] 2>/dev/null; then
        health=$((100 * full / design)); BAT_HEALTH=$health
        if [ "$health" -lt 70 ]; then add WARN Battery "$(basename "$b"): $health% of design capacity, ${cyc:-?} cycles, $(rd "$b/status")."
        else add OK Battery "$(basename "$b"): $health% of design capacity, ${cyc:-?} cycles, $(rd "$b/status")."; fi
      else add INFO Battery "$(basename "$b") present, capacity not reported."; fi
    done
    [ "$found" = 0 ] && add INFO Battery "No battery (desktop or removed)."
  else
    local pw; pw=$(system_profiler SPPowerDataType 2>/dev/null)
    cyc=$(echo "$pw" | sed -n 's/.*Cycle Count: *//p' | head -1)
    if [ -z "$cyc" ]; then add INFO Battery "No battery (desktop Mac)."; return; fi
    health=$(echo "$pw" | sed -n 's/.*Maximum Capacity: *\([0-9]*\)%.*/\1/p' | head -1)
    local cond; cond=$(echo "$pw" | sed -n 's/.*Condition: *//p' | head -1)
    [ -n "$health" ] && BAT_HEALTH=$health
    if { [ -n "$health" ] && [ "$health" -lt 80 ]; } || { [ -n "$cond" ] && [ "$cond" != Normal ]; }; then
      add WARN Battery "Health ${health:-?}%, $cyc cycles, condition ${cond:-?}."
    else add OK Battery "Health ${health:-?}%, $cyc cycles, condition ${cond:-?}."; fi
  fi
}

check_peripherals() {
  if [ "$OS" = Linux ]; then
    if ls /dev/video* >/dev/null 2>&1; then add OK Webcam "Video device found."
    else [ "$LAPTOP" = 1 ] && add WARN Webcam "No webcam device." || add INFO Webcam "No webcam device."; fi
    if have aplay && aplay -l 2>/dev/null | grep -q '^card'; then add OK Audio "Sound card detected."
    else add WARN Audio "No sound card listed."; fi
    if [ "$LAPTOP" = 1 ]; then
      grep -qiE 'touchpad|trackpad' /proc/bus/input/devices 2>/dev/null && add OK Touchpad "Touchpad device present." || add WARN Touchpad "No touchpad device seen."
    fi
    have lsusb && add INFO USB "$(lsusb 2>/dev/null | wc -l | tr -d ' ') USB device(s)/hubs listed."
  else
    system_profiler SPCameraDataType 2>/dev/null | grep -q 'Model ID' && add OK Webcam "Camera detected." || add WARN Webcam "No camera detected."
    system_profiler SPAudioDataType 2>/dev/null | grep -q 'Output\|Input' && add OK Audio "Audio devices detected." || add WARN Audio "No audio devices."
  fi
}

check_logs() {
  if [ "$OS" = Linux ]; then
    local log n
    log=$( (is_root && dmesg 2>/dev/null) || journalctl -k -b --no-pager 2>/dev/null )
    if [ -z "$log" ]; then add INFO Logs "Kernel log not readable (needs root, or dmesg is restricted on this system)."; return; fi
    local bad=0
    n=$(echo "$log" | grep -ciE 'I/O error|ata[0-9]+(\.[0-9]+)?: .*(failed|error)|blk_update_request|nvme[0-9]+.*(timeout|reset)')
    gt0 "$n" && { add FAIL Logs "$n kernel message(s): disk I/O errors."; bad=1; }
    n=$(echo "$log" | grep -ciE 'Machine check|mce:|EDAC .*(error|CE|UE)')
    gt0 "$n" && { add FAIL Logs "$n kernel message(s): CPU/memory machine checks."; bad=1; }
    n=$(echo "$log" | grep -ciE 'thermal throttl|temperature above threshold')
    gt0 "$n" && { add WARN Logs "$n kernel message(s): thermal throttling."; bad=1; }
    n=$(echo "$log" | grep -ciE 'GPU HANG|amdgpu.*(error|fault|timeout)|nouveau.*(error|fault)|NVRM: Xid')
    gt0 "$n" && { add WARN Logs "$n kernel message(s): GPU faults."; bad=1; }
    [ "$bad" = 0 ] && add OK Logs "No disk, CPU, GPU or thermal errors in the kernel log this boot."
  else
    local n
    n=$(find /Library/Logs/DiagnosticReports -maxdepth 1 \( -name '*.panic' -o -name 'Kernel*' \) -mtime -90 2>/dev/null | wc -l | tr -d ' ')
    if gt0 "$n"; then add WARN Logs "$n kernel panic report(s) in the last 90 days."
    else add OK Logs "No kernel panics in the last 90 days."; fi
  fi
}

# ---------------------------------------------------------------- load tests
test_ram() {
  [ "$SKIP_RAM" = 1 ] && return
  local mb="$RAM_MB" avail
  if [ "$mb" -eq 0 ] 2>/dev/null; then
    if [ "$OS" = Linux ]; then avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
    else avail=$(( $(sysctl -n hw.memsize) / 1048576 / 2 )); fi
    mb=$((avail / 4)); [ "$mb" -gt 1024 ] && mb=1024; [ "$mb" -lt 64 ] && mb=64
  fi
  if have memtester && is_root; then
    echo "  memtester ${mb}M, 1 pass..."
    if memtester "${mb}M" 1 >"$WORK/memtester.log" 2>&1; then add OK "RAM test" "memtester: ${mb} MB passed."
    else add FAIL "RAM test" "memtester reported errors: faulty RAM. Run memtest86+ to confirm."; fi
  elif have stress-ng; then
    echo "  stress-ng --vm for 60 s..."
    if stress-ng --vm 2 --vm-bytes "${mb}M" --vm-method all --verify -t 60s >"$WORK/stress-ng.log" 2>&1; then add OK "RAM test" "stress-ng VM test passed (${mb} MB x2, verified)."
    else add FAIL "RAM test" "stress-ng RAM verify failed: faulty RAM. Run memtest86+ to confirm."; fi
  elif [ "$OS" = Linux ] && [ -d /dev/shm ]; then
    local sz=$((mb / 2)) shmfree
    shmfree=$(mbfree /dev/shm)
    if [ -n "$shmfree" ] && [ "$sz" -gt $((shmfree / 3)) ]; then sz=$((shmfree / 3)); fi
    if [ "$sz" -lt 8 ]; then
      add INFO "RAM test" "Not enough free /dev/shm for the basic test. Install memtester or stress-ng, or boot memtest86+."
    else
      echo "  basic RAM copy test (${sz} MB)..."
      if ! dd if=/dev/urandom of=/dev/shm/pccheck.a bs=1048576 count="$sz" 2>/dev/null \
         || ! cp /dev/shm/pccheck.a /dev/shm/pccheck.b 2>/dev/null; then
        add INFO "RAM test" "Basic test could not run (copy failed, probably out of space in /dev/shm). This is not a RAM fault."
      elif cmp -s /dev/shm/pccheck.a /dev/shm/pccheck.b; then
        add OK "RAM test" "Basic copy/compare of ${sz} MB passed. Weak test: install memtester/stress-ng or boot memtest86+."
      else
        add FAIL "RAM test" "Copy/compare mismatch: faulty RAM. Run memtest86+ to confirm."
      fi
      rm -f /dev/shm/pccheck.a /dev/shm/pccheck.b
    fi
  else
    add INFO "RAM test" "No RAM tester available. Install stress-ng or memtester, or boot memtest86+ from the USB stick."
  fi
}

disk_test_dir() { # DIR
  local dir="$1" f="$1/.pccheck_$$.tmp" src="$WORK/src.bin" n i t0 t1
  n=$((DISK_MB / 64)); [ "$n" -lt 1 ] && n=1
  [ -f "$src" ] || dd if=/dev/urandom of="$src" bs=1048576 count=64 2>/dev/null
  : > "$WORK/wspeeds"
  echo "  write test on $dir ($((n * 64)) MB)..."
  i=0
  while [ "$i" -lt "$n" ]; do
    t0=$(now)
    if [ "$OS" = Linux ]; then
      dd if="$src" of="$f" bs=1048576 count=64 seek=$((i * 64)) conv=notrunc,fsync 2>/dev/null || { rm -f "$f"; add WARN "Disk test" "$dir: write failed."; return; }
    else
      dd if="$src" of="$f" bs=1048576 count=64 seek=$((i * 64)) conv=notrunc 2>/dev/null || { rm -f "$f"; add WARN "Disk test" "$dir: write failed."; return; }
      sync
    fi
    t1=$(now)
    awk -v a="$t0" -v b="$t1" 'BEGIN{d=b-a; if(d<0.001)d=0.001; printf "%d\n", 64/d}' >> "$WORK/wspeeds"
    i=$((i + 1))
  done
  local stats avg min max rtxt=""
  stats=$(awk '{s+=$1; if(min==""||$1<min)min=$1; if($1>max)max=$1} END{printf "%d %d %d", s/NR, min, max}' "$WORK/wspeeds")
  set -- $stats; avg=$1; min=$2; max=$3
  # read test only when we can drop the page cache
  if is_root; then
    if [ "$OS" = Linux ]; then sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null; else purge 2>/dev/null; fi
    t0=$(now); dd if="$f" of=/dev/null bs=1048576 2>/dev/null; t1=$(now)
    rtxt=", read $(awk -v a="$t0" -v b="$t1" -v m=$((n * 64)) 'BEGIN{d=b-a; if(d<0.001)d=0.001; printf "%d", m/d}') MB/s"
  else
    rtxt=", read not tested (needs root to drop the cache)"
  fi
  rm -f "$f"
  if [ "$avg" -lt 60 ]; then add WARN "Disk test $dir" "write avg ${avg} MB/s (slowest ${min})${rtxt}."
  else add OK "Disk test $dir" "write avg ${avg} MB/s (slowest ${min})${rtxt}."; fi
  if [ "$n" -ge 4 ] && [ "$min" -lt $((max / 4)) ]; then
    add WARN "Disk test $dir" "Write speed collapsed mid-test (min ${min} vs max ${max} MB/s): SMR drive, full cache or overheating. Re-run with --disk-mb 8192."
  fi
  echo "$dir  write_avg=${avg}MB/s slowest=${min} fastest=${max}${rtxt}" >> "$WORK/speedlist"
}

raw_read_test() { # DEV
  local dev="$1" size mb=256 pos out sp errs=0 list=""
  size=$(blockdev --getsize64 "$dev" 2>/dev/null); [ -z "$size" ] && return
  local total_mb=$((size / 1048576))
  [ "$total_mb" -lt $((mb * 3)) ] && mb=$((total_mb / 3))
  [ "$mb" -lt 8 ] && return
  for pos in 0 $((total_mb / 2)) $((total_mb - mb)); do
    out=$(dd if="$dev" of=/dev/null bs=1048576 count="$mb" skip="$pos" iflag=direct 2>&1)
    if [ $? -ne 0 ]; then errs=$((errs + 1)); fi
    sp=$(echo "$out" | tail -1 | sed -n 's/.*, \([0-9.]*\) \([MG]\)B\/s.*/\1 \2/p' | awk '{printf "%d", ($2=="G") ? $1*1000 : $1}')
    list="$list${sp:-?} "
  done
  if [ "$errs" -gt 0 ]; then add FAIL "Raw read $dev" "$errs read error(s): bad sectors. Do not buy this disk."
  else add OK "Raw read $dev" "read-only test at start/middle/end: ${list}MB/s, no errors."; fi
  echo "$dev  raw_read(start/mid/end)=${list}MB/s errors=$errs" >> "$WORK/speedlist"
}

test_disks() {
  [ "$SKIP_DISK" = 1 ] && return
  : > "$WORK/speedlist"
  local targets="" t
  if [ -n "$DISK_PATH" ]; then targets="$DISK_PATH"
  elif [ "$OS" = Linux ]; then
    targets=$(awk '$1 ~ /^\/dev\// && $1 !~ /loop/ && $3 ~ /^(ext[234]|xfs|btrfs|ntfs3?|fuseblk|vfat|exfat|f2fs)$/ && $4 !~ /(^|,)ro(,|$)/ && $2 !~ /^\/(snap|cdrom|boot)/ && !seen[$1]++ {print $2}' /proc/mounts)
  else targets="${TMPDIR:-/tmp}"; fi
  if [ "$NO_WRITE" = 1 ]; then
    add INFO "Disk test" "Write test skipped (--no-write)."
  elif [ -z "$targets" ]; then
    add INFO "Disk test" "No writable internal filesystem is mounted. Mount the disk (Files app) or use --disk-path to run the write test."
  else
    for t in $targets; do
      [ -d "$t" ] || continue
      if [ "$(mbfree "$t")" -lt $((DISK_MB * 2)) ] 2>/dev/null; then add INFO "Disk test" "$t: not enough free space."; continue; fi
      disk_test_dir "$t"
    done
  fi
  if [ "$OS" = Linux ] && is_root && [ "$SKIP_RAW" = 0 ]; then
    local d
    for d in $(lsblk -dno NAME,TYPE 2>/dev/null | awk '$2=="disk" && $1 !~ /^(loop|sr|ram|zram)/ {print $1}'); do
      if lsblk -no MOUNTPOINT "/dev/$d" 2>/dev/null | grep -qE '^/(cdrom|isodevice)'; then continue; fi
      raw_read_test "/dev/$d"
    done
  fi
  section "Disk speed" < "$WORK/speedlist"
}

cpu_temp() {
  [ "$OS" = Linux ] || return
  local best="" h n t v
  for h in /sys/class/hwmon/hwmon*; do
    n=$(rd "$h/name")
    case "$n" in coretemp|k10temp|cpu_thermal|zenpower|acpitz)
      for t in "$h"/temp*_input; do
        v=$(rd "$t"); [ -z "$v" ] && continue; v=$((v / 1000))
        if [ -z "$best" ] || [ "$v" -gt "$best" ]; then best=$v; fi
      done ;;
    esac
  done
  [ -n "$best" ] && echo "$best"
}

cpu_worker() { # ID EXPECTED
  local id="$1" exp="$2" got
  while :; do
    got=$(yes pccheck | head -c 33554432 | gzip -cn | cksum)
    [ "$got" = "$exp" ] || echo x >> "$WORK/err.$id"
    echo x >> "$WORK/ctr.$id"
  done
}

test_cpu() {
  [ "$SKIP_STRESS" = 1 ] && return
  local n="${NTHREADS:-1}" exp i secs t_end total prev=0 tick=0 rate temp
  exp=$(yes pccheck | head -c 33554432 | gzip -cn | cksum)
  secs=$(awk -v m="$STRESS_MIN" 'BEGIN{printf "%d", m*60}')
  echo "  stressing $n threads for ${secs}s (sample every 10 s)..."
  i=0; while [ "$i" -lt "$n" ]; do cpu_worker "$i" "$exp" & PIDS="$PIDS $!"; i=$((i + 1)); done
  : > "$WORK/rates"; : > "$WORK/temps"
  t_end=$(( $(date +%s) + secs ))
  while [ "$(date +%s)" -lt "$t_end" ]; do
    sleep 10
    total=$(cat "$WORK"/ctr.* 2>/dev/null | wc -l | tr -d ' ')
    rate=$((total - prev)); prev=$total; tick=$((tick + 1))
    temp=$(cpu_temp)
    echo "$rate" >> "$WORK/rates"; [ -n "$temp" ] && echo "$temp" >> "$WORK/temps"
    printf '   %4ds  work %-5s temp %s\n' $((tick * 10)) "$rate" "${temp:-n/a}"
  done
  kill $PIDS 2>/dev/null; wait 2>/dev/null; PIDS=""
  { echo "work units per 10 s:"; cat "$WORK/rates"; echo "cpu temp C:"; cat "$WORK/temps"; } | section "CPU stress samples"
  local errs; errs=$(cat "$WORK"/err.* 2>/dev/null | wc -l | tr -d ' ')
  if gt0 "$errs"; then add FAIL "CPU test" "$errs computation mismatch(es): CPU or RAM is unstable."
  else add OK "CPU test" "All threads computed correct results under full load."; fi
  local cnt; cnt=$(grep -c . "$WORK/rates")
  if [ "$cnt" -ge 6 ]; then
    local k=$((cnt / 3)) first last drop
    first=$(sed -n "2,$((k + 1))p" "$WORK/rates" | awk '{s+=$1} END{print s/NR}')
    last=$(tail -n "$k" "$WORK/rates" | awk '{s+=$1} END{print s/NR}')
    drop=$(awk -v a="$first" -v b="$last" 'BEGIN{if(a>0) printf "%d", 100*(1-b/a); else print 0}')
    if [ "$drop" -gt 15 ]; then add WARN "CPU test" "Throughput fell ${drop}% during the test: thermal throttling (dust, dried paste, weak fan)."
    else add OK "CPU test" "Throughput steady (${drop}% drop): no throttling seen."; fi
  fi
  if [ -s "$WORK/temps" ]; then
    local tmax; tmax=$(sort -n "$WORK/temps" | tail -1)
    if [ "$tmax" -ge 95 ]; then add FAIL "CPU test" "Peak temperature ${tmax} C under load."
    elif [ "$tmax" -ge 85 ]; then add WARN "CPU test" "Peak temperature ${tmax} C under load."
    else add OK "CPU test" "Peak temperature ${tmax} C under load."; fi
  else
    add INFO "CPU test" "No CPU temperature sensor readable (Linux: install lm-sensors; macOS needs sudo powermetrics). Feel the case and vents."
  fi
  if [ "$OS" = Darwin ]; then
    local lim; lim=$(pmset -g therm 2>/dev/null | sed -n 's/.*CPU_Speed_Limit *= *\([0-9]*\).*/\1/p')
    [ -n "$lim" ] && [ "$lim" -lt 100 ] && add WARN "CPU test" "macOS reports CPU speed limit ${lim}%: thermal throttling."
  fi
}

test_gpu() {
  [ "$SKIP_GPU" = 1 ] && return
  if [ "$OS" = Linux ] && have glmark2 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    echo "  running glmark2 (about 1-3 min)..."
    local out score rend
    out=$(glmark2 --off-screen 2>&1)
    score=$(echo "$out" | sed -n 's/.*glmark2 Score: *\([0-9]*\).*/\1/p')
    rend=$(echo "$out" | sed -n 's/.*GL_RENDERER: *//p' | head -1)
    if echo "$rend" | grep -Eiq 'llvmpipe|softpipe'; then add WARN "GPU test" "Software rendering ($rend): the GPU/driver is not in use."
    elif [ -n "$score" ]; then add OK "GPU test" "glmark2 score $score on $rend. Watch the screen for glitches."
    else add WARN "GPU test" "glmark2 produced no score."; fi
  elif [ "$OS" = Linux ]; then
    add INFO "GPU test" "Install glmark2 and run in a graphical session for a GPU load test (sudo apt install glmark2)."
  else
    add INFO "GPU test" "No built-in GPU load test on macOS: run GFXBench or Unigine Heaven and watch for artifacts."
  fi
}

manual_checklist() {
  local items="screen|Screen: no dead pixels, cracks, yellow spots or flicker
keyboard|Keyboard: every key types
trackpad|Trackpad/mouse: moves, clicks, two-finger scroll work
speakers|Speakers and microphone work
ports|All USB/HDMI/audio/SD ports work (plug something into each)
camera|Webcam shows a picture
case|No cracked case/hinges, no loose screws, no liquid damage
fan|Fan spins quietly, vents clean, no grinding
power|Boots and charges on the seller's own charger/power adapter
bios|BIOS: boot from USB works, no BIOS password, virtualization on, power-on after AC loss set"
  if [ "$INTERACTIVE" = 0 ] || [ ! -t 0 ]; then
    add INFO Manual "Not checked by script: screen, keyboard, trackpad, speakers, ports, camera, case, fan, power adapter, BIOS. Re-run with --interactive to be prompted."
    return
  fi
  echo "Answer y (ok), n (problem) or s (skip):"
  local key text a note
  echo "$items" | while IFS='|' read -r key text; do
    printf '  %s? [y/n/s] ' "$text"; read -r a < /dev/tty
    case "$a" in
      y*|Y*) add OK "Manual $key" "Checked by hand: OK." ;;
      n*|N*) printf '    what is wrong? '; read -r note < /dev/tty; add WARN "Manual $key" "Problem reported: ${note:-unspecified}" ;;
      *) add INFO "Manual $key" "Skipped." ;;
    esac
  done
}

# ---------------------------------------------------------------- suitability
# Rough 0-5 guide per role, from what was measured. It is a screen, not a promise.
P_SCORE=0; P_WHY=""
padj() { P_SCORE=$((P_SCORE + $1)); [ -n "$2" ] && P_WHY="${P_WHY:+$P_WHY; }$2"; return 0; }
pnote() { P_WHY="${P_WHY:+$P_WHY; }$1"; return 0; }
ge() { awk -v a="$1" -v b="$2" 'BEGIN{exit !(a+0 >= b+0)}'; }
pfinish() { # pfinish "Role name"
  local s="$P_SCORE" label bar
  [ "$s" -gt 5 ] && s=5; [ "$s" -lt 0 ] && s=0
  if [ "$HEALTH_FAILS" -gt 0 ] && [ "$s" -gt 1 ]; then s=1; pnote "capped: the health checks above have FAIL(s)"; fi
  case "$s" in 5) label=Excellent ;; 4) label=Good ;; 3) label=OK ;; 2) label=Weak ;; 1) label=Poor ;; *) label=No ;; esac
  bar="$(printf '%*s' "$s" '' | tr ' ' '#')$(printf '%*s' $((5 - s)) '' | tr ' ' '-')"
  printf '%s|%s|%s|%s\n' "$1" "$bar" "$label" "$P_WHY" >> "$WORK/suit"
}

suitability() {
  : > "$WORK/suit"; : >> "$WORK/diskfacts"
  local X86=0 THR="${NTHREADS:-1}" DISK_N HAS_SSD HAS_HDD BIG_GB TOT_GB SMR_N PW="typical" APPLE=0
  HEALTH_FAILS=$(grep -c '^FAIL|' "$FINDINGS")
  case "$(uname -m)" in x86_64|i?86|amd64) X86=1 ;; esac
  [ "$OS" = Darwin ] && [ "$(uname -m)" = arm64 ] && APPLE=1
  DISK_N=$(grep -c . "$WORK/diskfacts"); HAS_SSD=$(grep -c '^SSD|' "$WORK/diskfacts"); HAS_HDD=$(grep -c '^HDD|' "$WORK/diskfacts")
  BIG_GB=$(awk -F'|' '{if ($2+0>m) m=$2+0} END{print m+0}' "$WORK/diskfacts")
  TOT_GB=$(awk -F'|' '{s+=$2} END{print s+0}' "$WORK/diskfacts")
  SMR_N=$(grep -c '|1$' "$WORK/diskfacts")
  case "$CPU_NAME" in
    *[0-9]T\ *|*[0-9]T|*[0-9]U*|*Celeron*|*Pentium*|*" N"[0-9][0-9]*|*Atom*|*Apple*) PW=low ;;
    *Xeon*|*[0-9]K\ *|*[0-9]KF*|*Threadripper*|*" HX"*) PW=high ;;
  esac

  # --- Proxmox / VM host
  P_SCORE=3; P_WHY=""
  if [ "$OS" = Darwin ]; then P_SCORE=0; pnote "Macs do not run Proxmox (Apple silicon: not at all)"
  elif [ "$X86" = 0 ]; then P_SCORE=0; pnote "Proxmox VE needs an x86-64 CPU"
  else
    [ "$VIRT" = 0 ] && padj -2 "virtualization is OFF (try enabling it in the BIOS)"
    if [ "$THR" -ge 6 ]; then padj 1 "$THR threads"; elif [ "$THR" -lt 4 ]; then padj -2 "only $THR threads"; else pnote "$THR threads"; fi
    if ge "$RAM_GBF" 15; then padj 1 "$RAM_GBF GB RAM"; elif ! ge "$RAM_GBF" 7; then padj -2 "only $RAM_GBF GB RAM"; else pnote "$RAM_GBF GB RAM (16+ is comfortable)"; fi
    [ "$ETH_PRESENT" = 0 ] && padj -2 "no wired NIC"
    [ "$DISK_N" -gt 0 ] && [ "$HAS_SSD" -eq 0 ] && padj -1 "no SSD seen: VMs are slow on a spinning disk"
    [ "$SLOT_FREE" = 1 ] && pnote "free RAM slot: easy to upgrade"
    [ "$PW" = low ] && pnote "low-power CPU: cheap to run 24/7"
  fi
  pfinish "Proxmox / VM host"

  # --- Backup server (Proxmox Backup Server, restic, Borg...)
  P_SCORE=3; P_WHY=""
  if [ "$OS" = Darwin ]; then P_SCORE=2; pnote "can be a restic/Time Machine target, but PBS does not run on Macs"
  else
    if ! ge "$RAM_GBF" 3.5; then padj -2 "under 4 GB RAM"; elif ! ge "$RAM_GBF" 7; then padj -1 "under 8 GB RAM"; elif ge "$RAM_GBF" 15; then padj 1 "$RAM_GBF GB RAM"; fi
    [ "$ETH_PRESENT" = 0 ] && padj -2 "no wired NIC"
    if [ "$BIG_GB" -ge 1000 ]; then padj 1 "${BIG_GB} GB disk for the datastore"; elif [ "$BIG_GB" -gt 0 ] && [ "$BIG_GB" -lt 500 ]; then padj -2 "largest disk is only ${BIG_GB} GB"; elif [ "$BIG_GB" -eq 0 ]; then pnote "disk size unknown (needs smartctl/root)"; fi
    [ "$SMR_N" -gt 0 ] && padj -2 "SMR disk(s): backups and verify jobs crawl"
    [ "$THR" -lt 2 ] && padj -1 "single-thread CPU"
    [ "$HAS_SSD" -gt 0 ] && pnote "SSD present for the OS"
    [ "$PW" = low ] && pnote "low-power CPU: cheap to run 24/7"
  fi
  pfinish "Backup server"

  # --- NAS / file server
  P_SCORE=3; P_WHY=""
  if [ "$OS" = Darwin ]; then P_SCORE=2; pnote "works as an SMB/Time Machine share, but not a NAS appliance"
  else
    [ "$ETH_PRESENT" = 0 ] && padj -2 "no wired NIC"
    ge "$RAM_GBF" 3.5 || padj -2 "under 4 GB RAM"
    [ "$DISK_N" -ge 2 ] && padj 1 "$DISK_N disks already"
    if [ "$TOT_GB" -ge 2000 ]; then padj 1 "${TOT_GB} GB total storage"; elif [ "$TOT_GB" -gt 0 ] && [ "$TOT_GB" -lt 500 ]; then padj -2 "only ${TOT_GB} GB storage"; fi
    [ "$SMR_N" -gt 0 ] && padj -1 "SMR disk(s): bad for RAID/ZFS and big copies"
    pnote "spare drive bays/SATA ports cannot be detected: check the chassis"
  fi
  pfinish "NAS / file server"

  # --- Docker / home services (Home Assistant, Pi-hole, *arr, small web apps)
  P_SCORE=3; P_WHY=""
  if [ "$THR" -ge 4 ]; then padj 1 "$THR threads"; elif [ "$THR" -lt 2 ]; then padj -2 "single-thread CPU"; fi
  if ge "$RAM_GBF" 7; then padj 1 "$RAM_GBF GB RAM"; elif ! ge "$RAM_GBF" 3.5; then padj -2 "under 4 GB RAM"; fi
  [ "$DISK_N" -gt 0 ] && [ "$HAS_SSD" -eq 0 ] && padj -1 "no SSD seen"
  [ "$ETH_PRESENT" = 0 ] && padj -1 "no wired NIC (Wi-Fi works but is less reliable)"
  [ "$OS" = Darwin ] && pnote "runs Docker Desktop: fine, but not a dedicated server OS"
  [ "$PW" = low ] && pnote "low-power CPU: cheap to run 24/7"
  pfinish "Docker / home services"

  # --- Media server (Jellyfin/Plex with transcoding)
  P_SCORE=2; P_WHY=""
  if [ "$APPLE" = 1 ]; then padj 2 "Apple silicon has hardware video encode"
  elif [ "$IGPU" = 1 ]; then padj 2 "Intel iGPU (Quick Sync) can transcode cheaply"
  elif [ "$DGPU" = 1 ]; then padj 2 "dedicated GPU can transcode"
  else pnote "no GPU found for hardware transcoding"; fi
  [ "$THR" -ge 6 ] && padj 1 "$THR threads"
  [ "$ETH_PRESENT" = 0 ] && padj -1 "no wired NIC"
  ge "$RAM_GBF" 3.5 || padj -1 "under 4 GB RAM"
  pfinish "Media server"

  # --- Everyday desktop / laptop
  P_SCORE=3; P_WHY=""
  if ge "$RAM_GBF" 15; then padj 1 "$RAM_GBF GB RAM"; elif ge "$RAM_GBF" 7; then pnote "$RAM_GBF GB RAM"; elif ge "$RAM_GBF" 3.5; then padj -1 "only $RAM_GBF GB RAM"; else padj -2 "under 4 GB RAM"; fi
  if [ "$DISK_N" -gt 0 ]; then if [ "$HAS_SSD" -gt 0 ]; then padj 1 "SSD present"; else padj -2 "no SSD: slow to boot and use"; fi; fi
  [ "$THR" -lt 4 ] && padj -1 "only $THR threads"
  if [ "$LAPTOP" = 1 ] && [ "$BAT_HEALTH" -ge 0 ] && [ "$BAT_HEALTH" -lt 70 ]; then padj -1 "battery down to ${BAT_HEALTH}%"; fi
  pfinish "Everyday desktop / laptop"

  local pwtext
  case "$PW" in low) pwtext="low (cheap to run 24/7)" ;; high) pwtext="high (expect 65-125 W+ under load)" ;; *) pwtext="typical" ;; esac
  echo "24/7 power cost|||estimated $pwtext from the CPU model name" >> "$WORK/suit"
  step_print_suit
}

step_print_suit() {
  echo
  echo "Role                        Rating       Why   (0-5 guide; health FAILs cap everything at 1)"
  awk -F'|' '$2=="" {printf "%-26s  %s\n", $1, $4; next} {printf "%-26s  [%s] %-9s %s\n", $1, $2, $3, $4}' "$WORK/suit"
}

# ---------------------------------------------------------------- reports
inv_text() {
  [ -s "$INV" ] || { echo "  (nothing could be read)"; return; }
  awk -F'\t' '{ if ($1!=g) { printf "\n  [%s]\n", $1; g=$1 } printf "    %-26s %s\n", $2, $3 }' "$INV"
}
tools_text() {
  [ -s "$TOOLS" ] || { echo "  (none checked)"; return; }
  awk -F'\t' '{ printf "  %-14s %-14s %s%s\n", $1, $2, $3, ($4!="" ? "\n  "sprintf("%-14s","")"   fix: "$4 : "") }' "$TOOLS"
}
gaps_text() {
  [ -s "$GAPS" ] || { echo "  Nothing: every check could run."; return; }
  awk -F'\t' '{ printf "  - %s\n      fix: %s\n", $1, $2 }' "$GAPS"
}

write_reports() {
  local outdir="$OUT" host stamp base v nf nw no s color
  [ -z "$outdir" ] && outdir="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
  [ -w "$outdir" ] || outdir="$HOME"
  mkdir -p "$outdir"
  if [ "$REDACT" = 1 ]; then host=host; else host=$(hostname | tr -c 'A-Za-z0-9_.\n-' '_'); fi
  stamp=$(date '+%Y%m%d-%H%M'); base="$outdir/pccheck-$host-$stamp"
  nf=$(grep -c '^FAIL|' "$FINDINGS"); nw=$(grep -c '^WARN|' "$FINDINGS"); no=$(grep -c '^OK|' "$FINDINGS")
  if [ "$nf" -gt 0 ]; then v="NO-GO"; elif [ "$nw" -gt 0 ]; then v="CAUTION"; else v="GO"; fi
  VERDICT="$v"; NF=$nf; NW=$nw; NO=$no; BASE="$base"

  : > "$WORK/scrub.sed"
  if [ "$REDACT" = 1 ]; then
    while read -r s; do
      [ -n "$s" ] && printf 's/%s/<redacted>/g\n' "$(printf '%s' "$s" | sed 's/[][\.*^$/]/\\&/g')" >> "$WORK/scrub.sed"
    done < "$SECRETS"
    echo 's/[0-9A-Fa-f][0-9A-Fa-f]\(:[0-9A-Fa-f][0-9A-Fa-f]\)\{5\}/<mac>/g' >> "$WORK/scrub.sed"
  fi
  echo 's/$//' >> "$WORK/scrub.sed"

  {
    echo "PCCHECK $VERSION REPORT  $(date '+%Y-%m-%d %H:%M')"
    echo "Machine: $MACHINE"
    echo "VERDICT: $v  ($nf fail, $nw warn, $no ok)"
    echo; echo "HARDWARE INVENTORY"; inv_text
    echo; echo "FINDINGS"
    for s in FAIL WARN OK INFO; do grep "^$s|" "$FINDINGS" | awk -F'|' '{t=$3; for(i=4;i<=NF;i++) t=t"|"$i; printf "  [%s] %s: %s\n", $1, $2, t}'; done
    echo; echo "SUITABILITY BY ROLE (0-5 guide from what was measured; health FAILs cap everything at 1)"
    awk -F'|' '$2=="" {printf "  %-26s %s\n", $1, $4; next} {printf "  %-26s [%s] %-9s %s\n", $1, $2, $3, $4}' "$WORK/suit"
    echo; echo "HELPER TOOLS"; tools_text
    echo; echo "COULD NOT CHECK / HOW TO FIX"; gaps_text
    echo; cat "$SECTIONS"
  } | sed -f "$WORK/scrub.sed" > "$base.txt"

  case "$v" in GO) color="#1a7f37" ;; CAUTION) color="#b08800" ;; *) color="#cf222e" ;; esac
  {
    echo "<!DOCTYPE html><html><head><meta charset='utf-8'><title>pccheck report</title><style>body{font:14px system-ui,sans-serif;max-width:980px;margin:24px auto;padding:0 16px;color:#1f2328}pre{background:#f6f8fa;padding:12px;overflow:auto;border-radius:6px}td{padding:4px 10px;vertical-align:top}.b{color:#fff;padding:2px 8px;border-radius:4px;font-weight:600}</style></head><body>"
    echo "<h1>pccheck <span class='b' style='background:$color'>$v</span></h1><p>$MACHINE &middot; $(date '+%Y-%m-%d %H:%M') &middot; $nf fail, $nw warn, $no ok</p><table>"
    for s in FAIL WARN OK INFO; do
      case "$s" in FAIL) color="#cf222e" ;; WARN) color="#b08800" ;; OK) color="#1a7f37" ;; *) color="#57606a" ;; esac
      grep "^$s|" "$FINDINGS" | awk -F'|' -v c="$color" '{t=$3; for(i=4;i<=NF;i++) t=t"|"$i; printf "<tr><td><span class=\"b\" style=\"background:%s\">%s</span></td><td>%s</td><td>%s</td></tr>\n", c, $1, $2, t}'
    done
    echo "</table><h2>Suitability by role</h2><p>0-5 guide from what was measured; health FAILs cap everything at 1. Not a promise.</p><table>"
    awk -F'|' '$2=="" {printf "<tr><td>%s</td><td></td><td>%s</td></tr>\n", $1, $4; next} {printf "<tr><td><b>%s</b></td><td><code>[%s]</code> %s</td><td>%s</td></tr>\n", $1, $2, $3, $4}' "$WORK/suit"
    echo "</table><h2>Hardware inventory</h2><pre>"; inv_text | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
    echo "</pre><h2>Helper tools</h2><pre>"; tools_text | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
    echo "</pre><h2>Could not check / how to fix</h2><pre>"; gaps_text | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
    echo "</pre><pre>"; cat "$SECTIONS" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; echo "</pre></body></html>"
  } | sed -f "$WORK/scrub.sed" > "$base.html"
}

# ---------------------------------------------------------------- hardware inventory
# Everything below is read-only. Each source that is missing becomes a "gap" (what + how to fix).
dmi() { rd "/sys/class/dmi/id/$1"; }
dmi_t() { # dmi_t TYPE: dmidecode text for a table type, empty if unavailable
  have dmidecode && is_root && dmidecode -t "$1" 2>/dev/null
}
inventory_linux() {
  local v p sku fam bv bn bver chassis sb tpm tpmv n m s l
  inv System Manufacturer "$(dmi sys_vendor)"; inv System Model "$(dmi product_name)"
  inv System "Model version" "$(dmi product_version)"; inv System "SKU / part number" "$(dmi product_sku)"
  inv System Family "$(dmi product_family)"
  s=$(dmi product_serial); secret "$s"; inv System "Serial number" "$s"
  inv System "Asset tag" "$(dmi chassis_asset_tag)"
  inv Board "Board" "$(dmi board_vendor) $(dmi board_name) $(dmi board_version)"
  s=$(dmi board_serial); secret "$s"; inv Board "Board serial" "$s"
  chassis=$(dmi chassis_type)
  case "$chassis" in 3) chassis="3 (desktop)" ;; 4) chassis="4 (low-profile desktop)" ;; 6) chassis="6 (mini tower)" ;; 7) chassis="7 (tower)" ;;
    8) chassis="8 (portable)" ;; 9) chassis="9 (laptop)" ;; 10) chassis="10 (notebook)" ;; 13) chassis="13 (all-in-one)" ;;
    15) chassis="15 (space-saving)" ;; 23) chassis="23 (rack server)" ;; 31) chassis="31 (convertible)" ;; 35) chassis="35 (mini PC)" ;; 36) chassis="36 (stick PC)" ;; esac
  inv System "Chassis type" "$chassis"
  inv BIOS Vendor "$(dmi bios_vendor)"; inv BIOS Version "$(dmi bios_version)"; inv BIOS Date "$(dmi bios_date)"
  inv BIOS "Boot mode" "$([ -d /sys/firmware/efi ] && echo UEFI || echo 'Legacy BIOS (CSM)')"
  # Secure Boot
  sb=""
  if have mokutil; then sb=$(mokutil --sb-state 2>/dev/null | head -1); fi
  if [ -z "$sb" ] && [ -d /sys/firmware/efi/efivars ]; then
    for f in /sys/firmware/efi/efivars/SecureBoot-*; do
      [ -r "$f" ] && { [ "$(od -An -tu1 -j4 -N1 "$f" 2>/dev/null | tr -d ' ')" = 1 ] && sb="SecureBoot enabled" || sb="SecureBoot disabled"; }
    done
  fi
  [ -z "$sb" ] && [ ! -d /sys/firmware/efi ] && sb="not applicable (legacy BIOS boot)"
  inv "BIOS / lock" "Secure Boot" "${sb:-unknown}"
  if [ -d /sys/class/tpm/tpm0 ]; then
    tpmv=$(rd /sys/class/tpm/tpm0/tpm_version_major); inv "BIOS / lock" TPM "present${tpmv:+ (version $tpmv.x)}"
  else inv "BIOS / lock" TPM "not detected (disabled in BIOS or absent)"; fi
  inv "BIOS / lock" "BIOS/UEFI setup password" "CANNOT be read by software. Check by hand: press F2/Del/F10 at power-on. If it asks for a password, ask the seller to remove it."
  inv "BIOS / lock" "Boot menu / USB boot" "check by hand: can you boot a USB stick (F12/Esc)? A locked boot order blocks installing Proxmox or Linux."
  if have dmidecode && is_root; then
    n=$(dmidecode -t 11 2>/dev/null | grep -c 'String') ; [ "$n" -gt 0 ] && inv "BIOS / lock" "OEM strings" "$(dmidecode -t 11 2>/dev/null | grep 'String' | head -3 | tr '\n' ' ')"
  fi
  # vendor-lock hints readable from DMI
  case "$(dmi sys_vendor)" in
    *Dell*|*HP*|*Hewlett*|*Lenovo*) inv "BIOS / lock" "Business-class vendor" "Dell/HP/Lenovo: may carry a company asset tag, BIOS supervisor password or remote-management (vPro/AMT). Check the BIOS Security tab and the asset tag above." ;;
  esac
  grep -q 'vmx\|svm' /proc/cpuinfo 2>/dev/null && inv "BIOS / lock" "CPU virtualization" "enabled in firmware (vmx/svm visible)" || inv "BIOS / lock" "CPU virtualization" "not visible: off in BIOS, or CPU lacks it"
  # CPU
  inv CPU Model "$(grep -m1 'model name' /proc/cpuinfo | sed 's/.*: *//')"
  if have lscpu; then
    inv CPU "Sockets / cores / threads" "$(lscpu | awk -F: '/^Socket\(s\)/{s=$2} /^Core\(s\) per socket/{c=$2} /^CPU\(s\):/{t=$2} END{gsub(/ /,"",s);gsub(/ /,"",c);gsub(/ /,"",t);if (s ~ /^[0-9]+$/) print s" / "c" per socket / "t" threads"}')"
    inv CPU "Max / min MHz" "$(lscpu | awk -F: '/CPU max MHz/{a=$2} /CPU min MHz/{b=$2} END{gsub(/ /,"",a);gsub(/ /,"",b); if(a!="")print a" / "b}')"
    inv CPU Cache "$(lscpu | awk -F: '/L2 cache|L3 cache/{gsub(/^ +/,"",$2); printf "%s=%s  ", $1, $2} END{print ""}')"
  fi
  # Memory
  inv Memory Total "$(awk '/MemTotal/{printf "%.1f GB usable", $2/1048576}' /proc/meminfo)"
  if have dmidecode && is_root; then
    dmidecode -t memory 2>/dev/null | awk -F': ' '
      /^Memory Device/{if(sz!="" && sz!~/No Module/) printf "%s | %s | %s %s | %s | %s | PN %s\n", loc, sz, ty, sp, mf, form, pn; loc="";sz="";ty="";sp="";mf="";pn="";form=""}
      /^\tLocator:/{loc=$2} /^\tSize:/{sz=$2} /^\tType:/{ty=$2} /^\tConfigured Memory Speed:|^\tSpeed:/{if(sp==""||$1~/Configured/)sp=$2} /^\tManufacturer:/{mf=$2} /^\tPart Number:/{pn=$2} /^\tForm Factor:/{form=$2}
      END{if(sz!="" && sz!~/No Module/) printf "%s | %s | %s %s | %s | %s | PN %s\n", loc, sz, ty, sp, mf, form, pn}' |
      while read -r l; do inv Memory "Module" "$l"; done
    m=$(dmidecode -t 16 2>/dev/null | awk -F': ' '/Maximum Capacity/{print $2; exit}')
    [ -n "$m" ] && inv Memory "Max supported" "$m, slots: $(dmidecode -t 16 2>/dev/null | awk -F': ' '/Number Of Devices/{print $2; exit}')"
  else
    gap "RAM module details (slots, speed, part numbers)" "needs dmidecode and root: $(combined_hint dmidecode), then run with sudo"
  fi
  # Storage
  if have lsblk; then
    lsblk -dno NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1}' | while read -r n; do
      case "$n" in loop*|ram*|zram*) continue ;; esac
      [ "$(rd /sys/block/$n/size)" = 0 ] && continue
      m=$(rd /sys/block/$n/device/model); [ -z "$m" ] && m=$(lsblk -dno MODEL "/dev/$n" 2>/dev/null)
      s=$(lsblk -dno SERIAL "/dev/$n" 2>/dev/null); secret "$s"
      inv Storage "/dev/$n" "$(echo "$m" | sed 's/ *$//') | $(lsblk -dno SIZE "/dev/$n" 2>/dev/null) | $([ "$(rd /sys/block/$n/queue/rotational)" = 1 ] && echo HDD || echo SSD/NVMe) | $(lsblk -dno TRAN "/dev/$n" 2>/dev/null) | serial ${s:-n/a}"
    done
  fi
  # GPU / network / USB
  if have lspci; then
    lspci 2>/dev/null | grep -Ei 'vga|3d controller|display controller' | sed 's/^[^ ]* //' | while read -r l; do inv GPU Adapter "$l"; done
    lspci 2>/dev/null | grep -Ei 'ethernet|network controller|wireless|bluetooth' | sed 's/^[^ ]* //' | while read -r l; do inv Network Adapter "$l"; done
    lspci 2>/dev/null | grep -Ei 'audio|multimedia' | sed 's/^[^ ]* //' | while read -r l; do inv Audio Device "$l"; done
  else
    gap "GPU / network / audio chip names" "needs lspci: $(combined_hint lspci)"
  fi
  if have lsusb; then lsusb 2>/dev/null | grep -vi 'root hub' | sed 's/^Bus [0-9]* Device [0-9]*: ID //' | head -12 | while read -r l; do inv "USB devices" Device "$l"; done
  else gap "USB device names" "needs lsusb: $(combined_hint lsusb)"; fi
  # Display, battery
  for c in /sys/class/drm/card*-*; do
    [ -r "$c/status" ] && [ "$(rd "$c/status")" = connected ] && inv Display "$(basename "$c" | sed 's/card[0-9]*-//')" "connected$([ -r "$c/modes" ] && echo ", best mode $(head -1 "$c/modes")")"
  done
  for b in /sys/class/power_supply/BAT*; do
    [ -d "$b" ] || continue
    inv Battery "$(basename "$b")" "$(rd "$b/manufacturer") $(rd "$b/model_name") | $(rd "$b/technology") | cycles: $(rd "$b/cycle_count") | design/full: $(rd "$b/energy_full_design")/$(rd "$b/energy_full") uWh"
  done
}

inventory_mac() {
  local arch s
  arch=$(uname -m)
  P() { system_profiler "$1" 2>/dev/null; }
  [ -n "$HW" ] || HW="$(P SPHardwareDataType)"
  g() { printf '%s\n' "$HW" | sed -n "s/^ *$1: *//p" | head -1; }
  inv System "Model name" "$(g 'Model Name')"; inv System "Model identifier" "$(g 'Model Identifier')"
  inv System "Model number" "$(g 'Model Number')"
  s=$(g 'Serial Number (system)'); secret "$s"; inv System "Serial number" "$s"
  inv System "Chip / processor" "$(g 'Chip')$(g 'Processor Name')"
  inv CPU "Cores" "$(g 'Total Number of Cores')"
  inv CPU "Brand string" "$(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
  inv Memory "Total" "$(g 'Memory')"
  inv BIOS "Firmware" "$(g 'System Firmware Version')"
  inv BIOS "OS loader / iBoot" "$(g 'OS Loader Version')"
  if [ "$arch" = arm64 ]; then
    inv "Architecture" "Type" "Apple silicon (M-series, arm64). Memory and SSD are soldered: what you see is all it will ever have."
    gap "Proxmox / Linux on this Mac" "Not supported: Apple silicon cannot run Proxmox. This machine is a desktop/laptop, not a server."
  else inv Architecture Type "Intel Mac (x86_64)"; fi
  inv "BIOS / lock" "Activation Lock" "${MAC_ACT:-not reported}"
  inv "BIOS / lock" "MDM / DEP enrollment" "$(profiles status -type enrollment 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g')"
  inv "BIOS / lock" "System Integrity Protection" "$(csrutil status 2>/dev/null | sed 's/.*: //')"
  inv "BIOS / lock" "FileVault disk encryption" "$(fdesetup status 2>/dev/null | head -1)"
  if [ "$arch" != arm64 ]; then
    inv "BIOS / lock" "Firmware password (Intel Mac)" "$(firmwarepasswd -check 2>/dev/null | head -1 || true)"
  else
    inv "BIOS / lock" "Startup security policy" "Apple silicon has no firmware password. Check Find My / Activation Lock above; Full Security is the default (set in Recovery > Startup Security Utility)."
  fi
  inv "BIOS / lock" "Find My Mac token" "$(nvram -p 2>/dev/null | grep -q fmm-mobileme-token-FMM && echo 'present: Find My is ON, ask the seller to sign out of iCloud' || echo 'not seen')"
  P SPMemoryDataType | awk -F': ' '/Manufacturer|Type|Speed|Status/{gsub(/^ +/,"",$1); printf "%s=%s  ", $1, $2} END{print ""}' | while read -r l; do inv Memory "Details" "$l"; done
  P SPNVMeDataType | awk -F': ' '/Model|Capacity|Revision|Link|TRIM|S.M.A.R.T/{gsub(/^ +/,"",$1); printf "%s=%s  ", $1, $2} END{print ""}' | while read -r l; do inv Storage "NVMe" "$l"; done
  P SPStorageDataType | awk -F': ' '/Device Name|Medium Type|Capacity|File System|Protocol/{gsub(/^ +/,"",$1); printf "%s=%s  ", $1, $2} END{print ""}' | while read -r l; do inv Storage "Volumes" "$l"; done
  P SPDisplaysDataType | awk -F': ' '/Chipset Model|Total Number of Cores|Resolution|Display Type|Metal/{gsub(/^ +/,"",$1); printf "%s=%s  ", $1, $2} END{print ""}' | while read -r l; do inv GPU "Graphics / display" "$l"; done
  P SPPowerDataType | awk -F': ' '/Cycle Count|Condition|Maximum Capacity|Charge Remaining|Wattage|Connected/{gsub(/^ +/,"",$1); printf "%s=%s  ", $1, $2} END{print ""}' | while read -r l; do inv Battery "Power" "$l"; done
  P SPAirPortDataType | awk -F': ' '/Card Type|Firmware Version|Supported PHY Modes|Country Code/{gsub(/^ +/,"",$1); printf "%s=%s  ", $1, $2} END{print ""}' | head -c 400 | while read -r l; do inv Network "Wi-Fi card" "$l"; done
  P SPBluetoothDataType | awk -F': ' '/Chipset|Firmware Version|Transport/{gsub(/^ +/,"",$1); printf "%s=%s  ", $1, $2} END{print ""}' | head -c 300 | while read -r l; do inv Network "Bluetooth" "$l"; done
}

inventory() {
  if [ "$OS" = Linux ]; then inventory_linux; else inventory_mac; fi
  [ -s "$INV" ] && add OK Inventory "Collected $(wc -l < "$INV" | tr -d ' ') hardware facts (see HARDWARE INVENTORY in the report)."
  if grep -q 'BIOS / lock' "$INV"; then
    add INFO Locks "BIOS/UEFI password and boot-order lock cannot be read by any script: open the BIOS setup yourself and try booting a USB stick."
  fi
}

# ---------------------------------------------------------------- main
MACHINE="unknown"; MAC_ACT=""; NTHREADS=1
echo "pccheck $VERSION on $OS $(uname -r)"
run_step() { step "$1"; shift; "$@"; }
run_step "Helper tools" ensure_tools
run_step "System" check_system
run_step "Locks / activation" check_locks
run_step "Hardware inventory" inventory
run_step "CPU" check_cpu
run_step "Memory" check_memory
run_step "Disk health" check_disks
run_step "Network, Wi-Fi, Bluetooth" check_network
run_step "GPU" check_gpu
run_step "Battery" check_battery
run_step "Webcam, audio, input" check_peripherals
run_step "System logs" check_logs
run_step "RAM test" test_ram
run_step "Disk test" test_disks
run_step "CPU stress test" test_cpu
run_step "GPU test" test_gpu
run_step "Manual checks" manual_checklist
run_step "Suitability by role" suitability
write_reports

printf '\nVERDICT: %s  (%s fail, %s warn, %s ok)\n' "$VERDICT" "$NF" "$NW" "$NO"
printf 'Reports:\n  %s.txt\n  %s.html\n' "$BASE" "$BASE"
[ "$VERDICT" = "NO-GO" ] && exit 1
exit 0
