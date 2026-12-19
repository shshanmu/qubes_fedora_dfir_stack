#!/usr/bin/env bash
set -u

REPORT="difr-template-inventory.md"
PASS=0
FAIL=0
INVENTORY_ROWS=()
SECURITY_ROWS=()

get_ver() {
    local cmd="$1"
    local out
    out=$(timeout 5s bash -c "$cmd" 2>&1 | head -n 1 | tr -d '\r' | sed 's/|/\\|/g' || true)
    if [ -z "$out" ]; then
        echo "Installed (no --version output)"
    else
        echo "$out"
    fi
}

check_tool() {
    local category="$1"
    local name="$2"
    local check_type="$3" # cmd | path | py
    local target="$4"
    local ver_cmd="$5"

    local found=0
    case "$check_type" in
        cmd)  command -v "$target" >/dev/null 2>&1 && found=1 ;;
        path) [ -e "$target" ] && found=1 ;;
        py)   /opt/uv-tools/difr-venv/bin/python -c "import $target" >/dev/null 2>&1 && found=1 ;;
    esac

    if [ "$found" -eq 1 ]; then
        local ver
        ver=$(get_ver "$ver_cmd")
        echo "[PASS] $name -> $ver"
        INVENTORY_ROWS+=("| $category | **$name** | \`$target\` | $ver |")
        ((PASS++))
    else
        echo "[FAIL] $name ($target missing)"
        INVENTORY_ROWS+=("| $category | **$name** | \`$target\` | **MISSING** |")
        ((FAIL++))
    fi
}

check_control() {
    local control="$1"
    local test_cmd="$2"
    if bash -c "$test_cmd" >/dev/null 2>&1; then
        echo "[PASS] Write-Blocker / Hardening: $control"
        SECURITY_ROWS+=("| **$control** | PASS |")
        ((PASS++))
    else
        echo "[FAIL] Write-Blocker / Hardening: $control"
        SECURITY_ROWS+=("| **$control** | **FAIL** |")
        ((FAIL++))
    fi
}

echo "============================================================"
echo " 1. Auditing Write-Blocker Layers & Service Hardening"
echo "============================================================"
check_control "GNOME dconf automount locked to false" "[ \"\$(gsettings get org.gnome.desktop.media-handling automount 2>/dev/null)\" = \"false\" ]"
check_control "udev read-only block rule (/etc/udev/rules.d/99-qubes-forensic-ro.rules)" "[ -f /etc/udev/rules.d/99-qubes-forensic-ro.rules ]"
check_control "Forensic mount hierarchy (/mnt/raw, /mnt/ewf, /mnt/aff, /mnt/bde, /mnt/vss, /mnt/fs)" "[ -d /mnt/ewf ] && [ -d /mnt/bde ] && [ -d /mnt/fs ]"
check_control "GNOME file indexer masked (localsearch-3)" "systemctl is-enabled localsearch-3.service 2>/dev/null | grep -qE 'masked|not-found'"
check_control "PackageKit disabled/masked" "systemctl is-enabled packagekit.service 2>/dev/null | grep -qE 'masked|not-found'"

echo -e "\n============================================================"
echo " 2. Auditing DIFR Toolstack & Collecting Software Versions"
echo "============================================================"

# --- Image Mounting, Carving & Disk Forensics ---
check_tool "Disk & Image Forensics" "Autopsy" "path" "/opt/autopsy/bin/autopsy" "ls -d /opt/autopsy/autopsy* 2>/dev/null | head -n1 | xargs -r basename"
check_tool "Disk & Image Forensics" "The Sleuth Kit (fls)" "cmd" "fls" "fls -V"
check_tool "Disk & Image Forensics" "libewf (ewfmount)" "cmd" "ewfmount" "ewfmount -V"
check_tool "Disk & Image Forensics" "afflib (affuse)" "cmd" "affuse" "affuse -V"
check_tool "Disk & Image Forensics" "libbde (bdemount)" "cmd" "bdemount" "bdemount -V"
check_tool "Disk & Image Forensics" "libfvde (fvdemount)" "cmd" "fvdemount" "fvdemount -V"
check_tool "Disk & Image Forensics" "libvshadow (vshadowmount)" "cmd" "vshadowmount" "vshadowmount -V"
check_tool "Disk & Image Forensics" "Bulk Extractor" "cmd" "bulk_extractor" "bulk_extractor -V"
check_tool "Disk & Image Forensics" "TestDisk / PhotoRec" "cmd" "testdisk" "testdisk /version"
check_tool "Disk & Image Forensics" "dc3dd" "cmd" "dc3dd" "dc3dd --version"
check_tool "Disk & Image Forensics" "Foremost" "cmd" "foremost" "foremost -V"
check_tool "Disk & Image Forensics" "qemu-img" "cmd" "qemu-img" "qemu-img --version"

# --- Timeline, Memory & Python DIFR (Isolated 3.12) ---
check_tool "Timeline & Memory" "Plaso (log2timeline.py)" "cmd" "log2timeline.py" "log2timeline.py --version"
check_tool "Timeline & Memory" "Plaso (psort.py)" "cmd" "psort.py" "psort.py --version"
check_tool "Timeline & Memory" "Volatility 3" "cmd" "vol" "vol --version"
check_tool "Timeline & Memory" "Dissect (target-query)" "cmd" "target-query" "target-query --version"
check_tool "Timeline & Memory" "Regipy (regipy-parse)" "cmd" "regipy-parse" "regipy-parse --help | head -n 1"
check_tool "Timeline & Memory" "analyzeMFT" "cmd" "analyzeMFT.py" "analyzeMFT.py --version"
check_tool "Timeline & Memory" "dfVFS" "py" "dfvfs" "/opt/uv-tools/difr-venv/bin/python -c 'import dfvfs; print(dfvfs.__version__)'"

# --- Eric Zimmerman .NET Tools ---
for ez in EvtxECmd MFTECmd RECmd PECmd LECmd JLECmd AmcacheParser AppCompatCacheParser RBCmd SBECmd SQLECmd SumECmd WxTCmd; do
    check_tool "Zimmerman .NET Tools" "$ez" "cmd" "$ez" "$ez --version 2>&1 | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1"
done

# --- OS Artifact Parsers, Triage & Network ---
check_tool "Artifacts & Triage" "RegRipper 3.0 (rip.pl)" "cmd" "rip.pl" "rip.pl -h 2>&1 | head -n 2 | tail -n 1"
check_tool "Artifacts & Triage" "libevtx (evtxexport)" "cmd" "evtxexport" "evtxexport -V"
check_tool "Artifacts & Triage" "liblnk (lnkinfo)" "cmd" "lnkinfo" "lnkinfo -V"
check_tool "Artifacts & Triage" "libscca (sccainfo)" "cmd" "sccainfo" "sccainfo -V"
check_tool "Artifacts & Triage" "libesedb (esedbexport)" "cmd" "esedbexport" "esedbexport -V"
check_tool "Artifacts & Triage" "DB Browser for SQLite" "cmd" "sqlitebrowser" "rpm -q sqlitebrowser"
check_tool "Artifacts & Triage" "Offline CyberChef" "path" "/opt/cyberchef/cyberchef.html" "grep -oE 'CyberChef [0-9.]+' /opt/cyberchef/cyberchef.html | head -n 1"
check_tool "Artifacts & Triage" "YARA" "cmd" "yara" "yara --version"
check_tool "Artifacts & Triage" "ExifTool" "cmd" "exiftool" "exiftool -ver"
check_tool "Artifacts & Triage" "ssdeep" "cmd" "ssdeep" "ssdeep -V"
check_tool "Artifacts & Triage" "oletools (olevba)" "cmd" "olevba" "olevba --version"
check_tool "Artifacts & Triage" "capa" "cmd" "capa" "capa --version"
check_tool "Artifacts & Triage" "FLOSS" "cmd" "floss" "floss --version"
check_tool "Artifacts & Triage" "Binwalk" "cmd" "binwalk" "binwalk --help | head -n 2 | tail -n 1"
check_tool "Artifacts & Triage" "radare2" "cmd" "r2" "r2 -v"
check_tool "Artifacts & Triage" "ImHex" "cmd" "imhex" "rpm -q imhex"
check_tool "Artifacts & Triage" "Wireshark" "cmd" "wireshark" "wireshark --version"
check_tool "Artifacts & Triage" "tcpdump" "cmd" "tcpdump" "tcpdump --version"

# System Runtimes
OS_INFO=$(grep PRETTY_NAME /etc/os-release | cut -d'"' -f2)
KERNEL_VER=$(uname -r)
PY_SYS_VER=$(python3 --version)
PY_VENV_VER=$(/opt/uv-tools/difr-venv/bin/python --version 2>/dev/null || echo "Not installed")
JAVA_VER=$(java -version 2>&1 | head -n 1)
DOTNET_VER=$(dotnet --version 2>/dev/null || echo "Not installed")

cat << REPORT_EOF > "$REPORT"
# Qubes DIFR Template (\`$(hostname)\`) — System Inventory & Audit
Generated on: $(date -u +"%Y-%m-%d %H:%M UTC")

## Audit Summary
- **Passed Checks:** $PASS
- **Failed Checks:** $FAIL

## Base System & Core Runtimes

| Component | Version |
| :--- | :--- |
| **OS Release** | $OS_INFO |
| **Kernel** | \`$KERNEL_VER\` |
| **System Python** | $PY_SYS_VER |
| **Isolated DIFR Python** | $PY_VENV_VER (\`/opt/uv-tools/difr-venv\`) |
| **Java Runtime** | $JAVA_VER |
| **.NET Runtime/SDK** | $DOTNET_VER |
| **Root Volume Usage** | $(df -h / | awk 'NR==2 {print $3 " used / " $2 " total (" $5 ")"}') |

## Write-Blocker & Hardening Audit

| Control | Status |
| :--- | :--- |
$(printf "%s\n" "${SECURITY_ROWS[@]}")

## DIFR Tool Inventory

| Category | Tool | Command / Path | Installed Version |
| :--- | :--- | :--- | :--- |
$(printf "%s\n" "${INVENTORY_ROWS[@]}")
REPORT_EOF

analyzeMFT.py -h
echo $?

rip.pl -h
echo $?

echo -e "\n[+] Audit complete: $PASS passed, $FAIL failed."
echo "[+] Full software inventory saved to ./$REPORT"
