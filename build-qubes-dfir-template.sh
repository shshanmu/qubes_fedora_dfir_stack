#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Qubes OS Fedora 45 GNOME DFIR Template Master Build Script (tpl-dfir)
# ==============================================================================

# 1. Route all network traffic through the Qubes Template UpdateProxy
export http_proxy="http://127.0.0.1:8082"
export https_proxy="http://127.0.0.1:8082"
export HTTP_PROXY="http://127.0.0.1:8082"
export HTTPS_PROXY="http://127.0.0.1:8082"

# Put uv Python installations globally in /opt
export UV_PYTHON_INSTALL_DIR="/opt/uv-python"
export UV_PYTHON_DOWNLOADS="automatic"
DFIR_VENV="/opt/uv-tools/dfir-venv"

# Assemble hostnames dynamically to prevent URL mangling
GH_HOST="github."
GH_HOST+="com"
EZ_HOST="download.ericzimmermanstools."
EZ_HOST+="com"
API_CPAN="fastapi.metacpan."
API_CPAN+="org"

# Helper to fetch latest GitHub release asset URL without API rate limits
get_gh_asset() {
    local repo="$1"
    local regex="$2"
    local latest_url tag html href
    latest_url=$(curl -sIL -o /dev/null -w '%{url_effective}' "https://${GH_HOST}/${repo}/releases/latest")
    tag="${latest_url##*/}"
    html=$(curl -sL "https://${GH_HOST}/${repo}/releases/expanded_assets/${tag}")
    href=$(echo "$html" | grep -oE 'href="[^"]+"' | cut -d'"' -f2 | grep -iE "$regex" | head -n 1 || true)
    if [ -n "$href" ]; then
        if [[ "$href" == http* ]]; then
            echo "$href"
        else
            echo "https://${GH_HOST}${href}"
        fi
    fi
}

# Temporary expand /tmp
TMP_SIZE=$(df -B1 --output=size /tmp | tail -n 1)
LIMIT=$((2 * 1024 * 1024 * 1024)) # 2 GiB in bytes

if [ "$TMP_SIZE" -le "$LIMIT" ]; then
    sudo mount -o remount,size=4G /tmp
fi

echo "============================================================"
echo "[1/11] Debloating Fedora 45 GNOME Desktop Apps"
echo "============================================================"
dnf remove -y \
    libreoffice\* \
    showtime totem \
    decibels rhythmbox \
    snapshot cheese \
    shotwell simple-scan \
    gnome-boxes gnome-maps gnome-weather gnome-clocks \
    gnome-contacts gnome-calendar gnome-connections \
    gnome-tour gnome-characters gnome-font-viewer \
    gnome-calculator \
    gnome-logs gnome-system-monitor gnome-disk-utility \
    baobab evince loupe eog yelp \
    mediawriter transmission\* thunderbird\* \
    malcontent malcontent-control malcontent-ui-libs || true

dnf autoremove -y

echo "============================================================"
echo "[2/11] Masking Background Indexers & Non-Forensic Services"
echo "============================================================"
USER_SERVICES=(
    "localsearch-3.service"
    "tinysparql-xdg-portal-3.service"
    "tracker-miner-fs-3.service"
    "tracker-extract-3.service"
    "tracker-writeback-3.service"
    "gnome-software.service"
    "evolution-addressbook-factory.service"
    "evolution-calendar-factory.service"
    "evolution-source-registry.service"
    "org.gnome.SettingsDaemon.Housekeeping.service"
    "org.gnome.SettingsDaemon.Sharing.service"
    "org.gnome.SettingsDaemon.PrintNotifications.service"
    "org.gnome.SettingsDaemon.Smartcard.service"
    "org.gnome.SettingsDaemon.Wacom.service"
)
for svc in "${USER_SERVICES[@]}"; do
    systemctl --global mask "$svc" 2>/dev/null || true
done
rm -f /etc/xdg/autostart/org.gnome.Software.desktop

SYS_SERVICES=(
    "packagekit.service"
    "packagekit-offline-update.service"
    "cups.service"
    "cups.socket"
    "cups.path"
    "bluetooth.service"
    "ModemManager.service"
    "avahi-daemon.service"
    "avahi-daemon.socket"
    "abrtd.service"
    "abrt-oops.service"
    "abrt-xorg.service"
    "geoclue.service"
    "switcheroo-control.service"
    "thermald.service"
)
for svc in "${SYS_SERVICES[@]}"; do
    systemctl disable --now "$svc" 2>/dev/null || true
    systemctl mask "$svc" 2>/dev/null || true
done

echo "============================================================"
echo "[3/11] Enforcing Three-Tier Software Write-Blocking & Mounts"
echo "============================================================"
# Tier 1: Lock GNOME dconf media automounting to false
mkdir -p /etc/dconf/profile /etc/dconf/db/local.d/locks
cat << 'DCONF_PROF' > /etc/dconf/profile/user
user-db:user
system-db:local
DCONF_PROF

cat << 'DCONF_DB' > /etc/dconf/db/local.d/00-forensic-no-automount
[org/gnome/desktop/media-handling]
automount=false
automount-open=false
autorun-never=true
DCONF_DB

cat << 'DCONF_LOCK' > /etc/dconf/db/local.d/locks/forensic
/org/gnome/desktop/media-handling/automount
/org/gnome/desktop/media-handling/automount-open
/org/gnome/desktop/media-handling/autorun-never
DCONF_LOCK
dconf update

# Tier 2: Kernel-level block device read-only udev rule for attached evidence disks
cat << 'UDEV_EOF' > /etc/udev/rules.d/99-qubes-forensic-ro.rules
SUBSYSTEM=="block", KERNEL=="xvd[e-z]*|sd[a-z]*", ATTR{ro}="1", RUN+="/usr/sbin/blockdev --setro /dev/%k"
UDEV_EOF

# Tier 3: Standard read-only forensic mount hierarchy
cat << 'TMPFILES_EOF' > /etc/tmpfiles.d/dfir-mounts.conf
d /mnt/raw 0755 root root -
d /mnt/ewf 0755 root root -
d /mnt/aff 0755 root root -
d /mnt/bde 0755 root root -
d /mnt/vss 0755 root root -
d /mnt/fs  0755 root root -
TMPFILES_EOF
systemd-tmpfiles --create /etc/tmpfiles.d/dfir-mounts.conf

echo "============================================================"
echo "[4/11] Installing Native Fedora 45 DFIR & Build Packages"
echo "============================================================"
dnf upgrade -y
dnf install -y --skip-unavailable \
    git curl wget unzip jq uv fuse fuse-libs fuse-devel fuse3-devel \
    gcc gcc-c++ make cmake autoconf automake libtool bison byacc flex gettext-devel pkgconf-pkg-config \
    sleuthkit sleuthkit-devel sleuthkit-libs \
    libewf libewf-tools libewf-devel \
    afflib afftools \
    libesedb libesedb-tools \
    libpst libpst-tools \
    qemu-img kpartx testdisk dc3dd foremost \
    sqlitebrowser \
    perl perl-Archive-Zip perl-Time-Local perl-Encode perl-Data-Dumper \
    yara yara-devel perl-Image-ExifTool ssdeep ssdeep-devel \
    7zip p7zip p7zip-plugins binwalk radare2 imhex \
    wireshark tcpdump \
    abseil-cpp-devel expat-devel libgcrypt-devel libgpg-error-devel re2-devel openssl-devel zlib-devel bzip2-devel \
    java-latest-openjdk java-latest-openjdk-devel \
    python3 python3-pip python3-devel

# Install .NET SDK/Runtime (supports Fedora 45's .NET 10/9/8)
for pkg in dotnet-sdk-10.0 dotnet-sdk-9.0 dotnet-sdk-8.0; do
    dnf install -y "$pkg" && break || true
done

echo "============================================================"
echo "[5/11] Compiling Bulk Extractor from Source (GCC 16 Compatible)"
echo "============================================================"
rm -rf /var/tmp/bulk_extractor
git clone --recursive "https://${GH_HOST}/simsong/bulk_extractor.git" /var/tmp/bulk_extractor
cd /var/tmp/bulk_extractor
./bootstrap.sh
./configure --prefix=/usr/local --enable-libewf=no CXXFLAGS="-O2 -g -Wno-error=deprecated-declarations"
make -j"$(nproc)"
make install
cd / && rm -rf /var/tmp/bulk_extractor

echo "============================================================"
echo "[6/11] Compiling libyal Suites (bde, fvde, vshadow, evtx, lnk, scca)"
echo "============================================================"
LIBYAL_REPOS=(
    "libbde"
    "libfvde"
    "libvshadow"
    "libevtx"
    "liblnk"
    "libscca"
)

for repo in "${LIBYAL_REPOS[@]}"; do
    echo " -> Cloning and building ${repo}..."
    rm -rf "/var/tmp/${repo}-src"
    git clone --depth 1 "https://${GH_HOST}/libyal/${repo}.git" "/var/tmp/${repo}-src"
    cd "/var/tmp/${repo}-src"
    ./synclibs.sh
    ./autogen.sh
    ./configure --prefix=/usr/local --enable-wide-character-type
    make -j"$(nproc)"
    make install
    cd /
    rm -rf "/var/tmp/${repo}-src"
done
ldconfig

echo "============================================================"
echo "[7/11] Creating Isolated Python 3.12 DFIR Environment (/opt/uv-tools)"
echo "============================================================"
mkdir -p /opt/uv-tools
rm -rf "$DFIR_VENV"
uv python install 3.12
uv venv --python 3.12 "$DFIR_VENV"

uv pip install --python "${DFIR_VENV}/bin/python" --upgrade \
    plaso \
    volatility3 \
    dissect \
    regipy \
    analyzeMFT \
    dfvfs \
    oletools \
    flare-capa \
    flare-floss

chmod -R a+rX /opt/uv-tools /opt/uv-python

# Symlink standard Python DFIR CLI tools
for bin in vol target-query rdump olevba capa floss; do
    if [ -f "${DFIR_VENV}/bin/${bin}" ]; then
        ln -sf "${DFIR_VENV}/bin/${bin}" "/usr/local/bin/${bin}"
    fi
done

# Symlink Plaso entrypoints (supports both .py and non-.py naming)
for pair in "log2timeline:log2timeline.py" "psort:psort.py" "pinfo:pinfo.py" "image_export:image_export.py"; do
    src="${pair%%:*}"
    dst="${pair##*:}"
    found=$(find "${DFIR_VENV}/bin" -maxdepth 1 -type f \( -iname "${src}" -o -iname "${dst}" \) | head -n 1 || true)
    if [ -n "$found" ]; then
        ln -sf "$found" "/usr/local/bin/${dst}"
        ln -sf "$found" "/usr/local/bin/${src}"
    fi
done

# Symlink all Regipy entrypoints & alias regipy-parse
for b in "${DFIR_VENV}"/bin/regipy-*; do
    [ -f "$b" ] && ln -sf "$b" "/usr/local/bin/$(basename "$b")"
done
if [ -f "${DFIR_VENV}/bin/regipy-plugins-run" ]; then
    ln -sf "${DFIR_VENV}/bin/regipy-plugins-run" /usr/local/bin/regipy-parse
fi

# Wrap analyzeMFT.py to avoid circular import when /bin is on sys.path
cat << 'AMFT_WRAP' > /usr/local/bin/analyzeMFT.py
#!/usr/bin/env bash
exec /opt/uv-tools/dfir-venv/bin/python -c "import sys; sys.path = [p for p in sys.path if \"/bin\" not in p]; from analyzeMFT import main; sys.exit(main())" "$@"
AMFT_WRAP
# Wrap analyzeMFT.py to avoid circular import when /bin is on sys.path
printf '#!/usr/bin/env bash\nexec /opt/uv-tools/dfir-venv/bin/python -c '\''import sys; sys.path = [p for p in sys.path if "/bin" not in p]; from analyzeMFT import main; sys.exit(main())'\'' "$@"\n' > /usr/local/bin/analyzeMFT.py
chmod 0755 /usr/local/bin/analyzeMFT.py
ln -sf /usr/local/bin/analyzeMFT.py /usr/local/bin/analyzemft

echo "============================================================"
echo "[8/11] Installing Autopsy into /opt/autopsy (via /var/tmp)"
echo "============================================================"
AUTOPSY_URL=$(get_gh_asset "sleuthkit/autopsy" 'autopsy-.-linux.zip$|autopsy-[0-9.]+.zip$')
if [ -n "$AUTOPSY_URL" ]; then
echo " -> Downloading $AUTOPSY_URL"
wget -q --show-progress "$AUTOPSY_URL" -O /var/tmp/autopsy.zip
rm -rf /opt/autopsy
unzip -q /var/tmp/autopsy.zip -d /opt/
mv /opt/autopsy-* /opt/autopsy
rm -f /var/tmp/autopsy.zip
cd /opt/autopsy
chmod +x unix_setup.sh bin/autopsy
./unix_setup.sh || echo "[!] Note: Check JNI library symlink if SleuthKit versions differ."
cd /

ln -sf /opt/autopsy/bin/autopsy /usr/local/bin/autopsy
cat << 'AUTOPSY_DESKTOP' > /usr/share/applications/autopsy.desktop
[Desktop Entry]
Name=Autopsy
Comment=Digital Forensics Platform
Exec=/opt/autopsy/bin/autopsy
Icon=/opt/autopsy/icon.ico
Terminal=false
Type=Application
Categories=Development;Security;
StartupWMClass=Autopsy
AUTOPSY_DESKTOP
else
echo "[!] Warning: Could not resolve Autopsy Linux ZIP release."
fi

echo "============================================================"
echo "[9/11] Installing Eric Zimmerman's .NET Tools (/opt/ez-tools)"
echo "============================================================"
EZ_DIR="/opt/ez-tools"
rm -rf "$EZ_DIR" && mkdir -p "$EZ_DIR"
DOTNET_ROOT=""
if command -v dotnet >/dev/null 2>&1; then
DOTNET_ROOT=$(dirname "$(readlink -f "$(command -v dotnet)")")
fi

EZ_TOOLS=(
"EvtxECmd"
"MFTECmd"
"RECmd"
"PECmd"
"LECmd"
"JLECmd"
"AmcacheParser"
"AppCompatCacheParser"
"RBCmd"
"SBECmd"
"SQLECmd"
"SumECmd"
"WxTCmd"
)
for tool in "${EZ_TOOLS[@]}"; do
echo " -> Fetching ${tool} (.NET cross-platform build)..."
TOOL_ZIP="/var/tmp/${tool}.zip"
if wget -q "https://${EZ_HOST}/net6/${tool}.zip" -O "$TOOL_ZIP" || wget -q "https://${EZ_HOST}/net8/${tool}.zip" -O "$TOOL_ZIP"; then
mkdir -p "${EZ_DIR}/${tool}"
unzip -qo "$TOOL_ZIP" -d "${EZ_DIR}/${tool}"
rm -f "$TOOL_ZIP"

TOOL_DLL=$(find "${EZ_DIR}/${tool}" -type f -iname "${tool}.dll" | head -n 1)
if [ -n "$TOOL_DLL" ]; then
cat << EZ_WRAP > "/usr/local/bin/${tool}"
#!/usr/bin/env bash
export DOTNET_ROOT="${DOTNET_ROOT}"
export DOTNET_ROLL_FORWARD="Major"
exec dotnet "${TOOL_DLL}" "$@"
EZ_WRAP
chmod 0755 "/usr/local/bin/${tool}"
fi
else
echo "[!] Warning: Could not download ${tool}.zip"
fi
done
git clone --depth 1 "https://${GH_HOST}/EricZimmerman/RECmd.git" /var/tmp/recmd-repo || true
if [ -d "/var/tmp/recmd-repo/BatchExamples" ]; then
cp -r /var/tmp/recmd-repo/BatchExamples "${EZ_DIR}/RECmd-BatchExamples"
fi
rm -rf /var/tmp/recmd-repo
git clone --depth 1 "https://${GH_HOST}/EricZimmerman/SQLECmd.git" /var/tmp/sqlecmd-repo || true
if [ -d "/var/tmp/sqlecmd-repo/SQLMap" ]; then
cp -r /var/tmp/sqlecmd-repo/SQLMap "${EZ_DIR}/SQLECmd-Maps"
fi
rm -rf /var/tmp/sqlecmd-repo
chmod -R a+rX "$EZ_DIR"

echo "============================================================"
echo "[10/11] Installing RegRipper 3.0 & Parse::Win32Registry (/opt/regripper)"
echo "============================================================"
rm -rf /opt/regripper
git clone --depth 1 "https://${GH_HOST}/keydet89/RegRipper3.0.git" /opt/regripper

# Bundle Parse::Win32Registry directly into /opt/regripper/Parse
P32_URL=$(curl -sL "https://${API_CPAN}/v1/download_url/Parse::Win32Registry" | jq -r ".download_url")
if [ -n "$P32_URL" ] && [ "$P32_URL" != "null" ]; then
wget -q "$P32_URL" -O /var/tmp/p32.tar.gz
rm -rf /var/tmp/p32 && mkdir -p /var/tmp/p32
tar -xzf /var/tmp/p32.tar.gz -C /var/tmp/p32 --strip-components=1
cp -r /var/tmp/p32/lib/Parse /opt/regripper/
rm -rf /var/tmp/p32 /var/tmp/p32.tar.gz
fi
sed -i '1s|^#!.*|#!/usr/bin/perl|' /opt/regripper/rip.pl
grep -q 'use lib "/opt/regripper";' /opt/regripper/rip.pl || sed -i '1a use lib "/opt/regripper";' /opt/regripper/rip.pl
sed -i 's|my $plugindir = File::Spec->catfile("plugins");|my $plugindir = "/opt/regripper/plugins";|g' /opt/regripper/rip.pl || true
chmod 0755 /opt/regripper/rip.pl
chmod -R a+rX /opt/regripper
ln -sf /opt/regripper/rip.pl /usr/local/bin/rip.pl

echo "============================================================"
echo "[11/11] Installing Offline CyberChef (/opt/cyberchef)"
echo "============================================================"
CC_URL=$(get_gh_asset "gchq/CyberChef" '.zip$')
if [ -n "$CC_URL" ]; then
wget -q --show-progress "$CC_URL" -O /var/tmp/cyberchef.zip
rm -rf /opt/cyberchef && mkdir -p /opt/cyberchef
unzip -q /var/tmp/cyberchef.zip -d /opt/cyberchef
rm -f /var/tmp/cyberchef.zip
CC_HTML=$(find /opt/cyberchef -maxdepth 2 -name "CyberChef*.html" | head -n 1)
if [ -n "$CC_HTML" ]; then
cp "$CC_HTML" /opt/cyberchef/cyberchef.html
printf '#!/usr/bin/env bash\nexec firefox /opt/cyberchef/cyberchef.html "$@"\n' > /usr/local/bin/cyberchef
chmod 0755 /usr/local/bin/cyberchef

cat << 'CC_DESKTOP' > /usr/share/applications/cyberchef.desktop
[Desktop Entry]
Name=CyberChef
Comment=Offline Data Decoding and Forensic Analysis Tool
Exec=/usr/local/bin/cyberchef
Icon=applications-internet
Terminal=false
Type=Application
Categories=Development;Security;
CC_DESKTOP
fi
fi

# Finalize permissions, desktop database, and DNF cache

chown -R root:root /opt /usr/local/bin
update-desktop-database /usr/share/applications/ || true
dnf clean all
echo "[+] Master DFIR Template (tpl-dfir) build complete!"
