#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Qubes OS DIFR Template (tpl-difr) Update Script
# ==============================================================================

# 1. Route all network traffic through the Qubes Template UpdateProxy
export http_proxy="http://127.0.0.1:8082"
export https_proxy="http://127.0.0.1:8082"
export HTTP_PROXY="http://127.0.0.1:8082"
export HTTPS_PROXY="http://127.0.0.1:8082"

export UV_PYTHON_INSTALL_DIR="/opt/uv-python"
export UV_PYTHON_DOWNLOADS="automatic"
DIFR_VENV="/opt/uv-tools/difr-venv"

# Assemble hostnames dynamically to prevent URL mangling
GH_HOST="github."
GH_HOST+="com"
EZ_HOST="download.ericzimmermanstools."
EZ_HOST+="com"

get_gh_tag() {
    local repo="$1"
    local latest_url
    latest_url=$(curl -sIL -o /dev/null -w '%{url_effective}' "https://${GH_HOST}/${repo}/releases/latest")
    echo "${latest_url##*/}"
}

get_gh_asset() {
    local repo="$1"
    local regex="$2"
    local tag html href
    tag=$(get_gh_tag "$repo")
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

echo "============================================================"
echo "[1/7] Updating Fedora DNF Packages (Sleuth Kit, ImHex, Wireshark)"
echo "============================================================"
dnf upgrade -y --refresh

echo "============================================================"
echo "[2/7] Updating Isolated Python 3.12 DIFR Environment (/opt/uv-tools)"
echo "============================================================"
if [ -d "$DIFR_VENV" ]; then
    uv pip install --python "${DIFR_VENV}/bin/python" --upgrade \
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

    # Refresh /usr/bin symlinks in case new entrypoints were added
    for bin in vol target-query rdump olevba capa floss; do
        [ -f "${DIFR_VENV}/bin/${bin}" ] && ln -sf "${DIFR_VENV}/bin/${bin}" "/usr/bin/${bin}"
    done

    for pair in "log2timeline:log2timeline.py" "psort:psort.py" "pinfo:pinfo.py" "image_export:image_export.py"; do
        src="${pair%%:*}"
        dst="${pair##*:}"
        found=$(find "${DIFR_VENV}/bin" -maxdepth 1 -type f \( -iname "${src}" -o -iname "${dst}" \) | head -n 1 || true)
        if [ -n "$found" ]; then
            ln -sf "$found" "/usr/bin/${dst}"
            ln -sf "$found" "/usr/bin/${src}"
        fi
    done

    for b in "${DIFR_VENV}"/bin/regipy-*; do
        [ -f "$b" ] && ln -sf "$b" "/usr/bin/$(basename "$b")"
    done
    [ -f "${DIFR_VENV}/bin/regipy-plugins-run" ] && ln -sf "${DIFR_VENV}/bin/regipy-plugins-run" /usr/bin/regipy-parse
fi

echo "============================================================"
echo "[3/7] Updating Eric Zimmerman's .NET Tools & Maps (/opt/ez-tools)"
echo "============================================================"
EZ_DIR="/opt/ez-tools"
mkdir -p "$EZ_DIR"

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
    echo " -> Refreshing ${tool}..."
    TOOL_ZIP="/var/tmp/${tool}.zip"
    if wget -q "https://${EZ_HOST}/net6/${tool}.zip" -O "$TOOL_ZIP" || wget -q "https://${EZ_HOST}/net8/${tool}.zip" -O "$TOOL_ZIP"; then
        rm -rf "${EZ_DIR:?}/${tool}" && mkdir -p "${EZ_DIR}/${tool}"
        unzip -qo "$TOOL_ZIP" -d "${EZ_DIR}/${tool}"
        rm -f "$TOOL_ZIP"

        TOOL_DLL=$(find "${EZ_DIR}/${tool}" -type f -iname "${tool}.dll" | head -n 1)
        if [ -n "$TOOL_DLL" ]; then
            printf '#!/usr/bin/env bash\nexport DOTNET_ROOT="%s"\nexport DOTNET_ROLL_FORWARD="Major"\nexec dotnet "%s" "$@"\n' "$DOTNET_ROOT" "$TOOL_DLL" > "/usr/bin/${tool}"
            chmod 0755 "/usr/bin/${tool}"
        fi
    else
        echo "[!] Warning: Could not refresh ${tool}.zip"
    fi
done

# Refresh RECmd batch files & SQLECmd maps
rm -rf /var/tmp/recmd-repo
if git clone --depth 1 "https://${GH_HOST}/EricZimmerman/RECmd.git" /var/tmp/recmd-repo; then
    if [ -d "/var/tmp/recmd-repo/BatchExamples" ]; then
        rm -rf "${EZ_DIR}/RECmd-BatchExamples"
        cp -r /var/tmp/recmd-repo/BatchExamples "${EZ_DIR}/RECmd-BatchExamples"
    fi
    rm -rf /var/tmp/recmd-repo
fi

rm -rf /var/tmp/sqlecmd-repo
if git clone --depth 1 "https://${GH_HOST}/EricZimmerman/SQLECmd.git" /var/tmp/sqlecmd-repo; then
    if [ -d "/var/tmp/sqlecmd-repo/SQLMap" ]; then
        rm -rf "${EZ_DIR}/SQLECmd-Maps"
        cp -r /var/tmp/sqlecmd-repo/SQLMap "${EZ_DIR}/SQLECmd-Maps"
    fi
    rm -rf /var/tmp/sqlecmd-repo
fi
chmod -R a+rX "$EZ_DIR"

echo "============================================================"
echo "[4/7] Updating RegRipper 3.0 Plugins (/opt/regripper)"
echo "============================================================"
if [ -d "/opt/regripper/.git" ]; then
    cd /opt/regripper
    git pull --ff-only || true
    sed -i '1s|^#!.*|#!/usr/bin/perl|' /opt/regripper/rip.pl
    grep -q 'use lib "/opt/regripper";' /opt/regripper/rip.pl || sed -i '1a use lib "/opt/regripper";' /opt/regripper/rip.pl
    sed -i 's|my \$plugindir = File::Spec->catfile("plugins");|my \$plugindir = "/opt/regripper/plugins";|g' /opt/regripper/rip.pl || true
    chmod 0755 /opt/regripper/rip.pl
    chmod -R a+rX /opt/regripper
    ln -sf /opt/regripper/rip.pl /usr/bin/rip.pl
    cd /
fi

echo "============================================================"
echo "[5/7] Updating Offline CyberChef (/opt/cyberchef)"
echo "============================================================"
CC_URL=$(get_gh_asset "gchq/CyberChef" '\.zip$')
if [ -n "$CC_URL" ]; then
    wget -q --show-progress "$CC_URL" -O /var/tmp/cyberchef.zip
    rm -rf /opt/cyberchef && mkdir -p /opt/cyberchef
    unzip -q /var/tmp/cyberchef.zip -d /opt/cyberchef
    rm -f /var/tmp/cyberchef.zip

    CC_HTML=$(find /opt/cyberchef -maxdepth 2 -name "CyberChef*.html" | head -n 1)
    if [ -n "$CC_HTML" ]; then
        cp "$CC_HTML" /opt/cyberchef/cyberchef.html
        printf '#!/usr/bin/env bash\nexec firefox /opt/cyberchef/cyberchef.html "$@"\n' > /usr/bin/cyberchef
        chmod 0755 /usr/bin/cyberchef
    fi
fi

echo "============================================================"
echo "[6/7] Checking Autopsy Version (/opt/autopsy)"
echo "============================================================"
LATEST_AUTOPSY_TAG=$(get_gh_tag "sleuthkit/autopsy")
INSTALLED_AUTOPSY=$(ls -d /opt/autopsy/autopsy* 2>/dev/null | head -n 1 | xargs -r basename || echo "unknown")
echo " -> Installed Autopsy module: ${INSTALLED_AUTOPSY} | Latest GitHub release: ${LATEST_AUTOPSY_TAG}"
if [[ "$LATEST_AUTOPSY_TAG" != *"$INSTALLED_AUTOPSY"* ]] && [ -n "$LATEST_AUTOPSY_TAG" ]; then
    AUTOPSY_URL=$(get_gh_asset "sleuthkit/autopsy" 'autopsy-.*-linux\.zip$|autopsy-[0-9.]+\.zip$')
    if [ -n "$AUTOPSY_URL" ]; then
        echo " -> Downloading newer Autopsy release ($LATEST_AUTOPSY_TAG)..."
        wget -q --show-progress "$AUTOPSY_URL" -O /var/tmp/autopsy.zip
        rm -rf /opt/autopsy
        unzip -q /var/tmp/autopsy.zip -d /opt/
        mv /opt/autopsy-* /opt/autopsy
        rm -f /var/tmp/autopsy.zip
        cd /opt/autopsy && chmod +x unix_setup.sh bin/autopsy && ./unix_setup.sh || true
        cd /
        ln -sf /opt/autopsy/bin/autopsy /usr/bin/autopsy
    fi
fi

echo "============================================================"
echo "[7/7] Enforcing Permissions, Cleaning Caches, & Flushing Disk"
echo "============================================================"
chown -R root:root /opt
update-desktop-database /usr/share/applications/ || true
dnf clean all
sync

echo "[+] DIFR Template (tpl-difr) update complete! Shut down with 'sudo poweroff'."
