#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Qubes OS dom0 Deployment Helper for DIFR Template & Case AppVMs
# ==============================================================================
# Usage:
#   ./deploy-difr-dom0.sh --prepare
#   ./deploy-difr-dom0.sh --finalize
#   ./deploy-difr-dom0.sh --new-case <case-name> [private-gb]
# ==============================================================================

BASE_TPL="fedora-45-gnome"
DIFR_TPL="tpl-difr"
RE_DVM="dvm-rev-eng"
ROOT_SIZE="40G"
TPL_PRIVATE_SIZE="10G"
DEFAULT_CASE_PRIVATE_GB="150"

if [ "$(hostname)" != "dom0" ]; then
    echo "[!] Error: This script must be executed in dom0."
    exit 1
fi

usage() {
    echo "Usage:"
    echo "  $0 --prepare                         Clone ${BASE_TPL} -> ${DIFR_TPL}, extend storage, & size /tmp >= 7G"
    echo "  $0 --finalize                        Reset build RAM, sync appmenus, & set shortcuts for ${DIFR_TPL}"
    echo "  $0 --new-case <case-name> [size-gb]  Create isolated orange Case AppVM (default private: ${DEFAULT_CASE_PRIVATE_GB}G)"
    exit 1
}

[ $# -lt 1 ] && usage

case "$1" in
    --prepare)
        [ $# -ne 1 ] && usage

        echo "[1/3] Checking base template '${BASE_TPL}'..."
        if ! qvm-check "$BASE_TPL" >/dev/null 2>&1; then
            echo "[!] Base template '${BASE_TPL}' not found."
            echo "    Install it first with: sudo qubes-dom0-update qubes-template-${BASE_TPL}"
            exit 1
        fi

        if qvm-check "$DIFR_TPL" >/dev/null 2>&1; then
            echo "[!] Template '${DIFR_TPL}' already exists. Remove or rename it first."
            exit 1
        fi

        echo "[2/3] Cloning '${BASE_TPL}' -> '${DIFR_TPL}' & configuring volumes (${ROOT_SIZE} root / ${TPL_PRIVATE_SIZE} private)..."
        qvm-clone "$BASE_TPL" "$DIFR_TPL"
        qvm-volume extend "${DIFR_TPL}:root" "$ROOT_SIZE"
        qvm-volume extend "${DIFR_TPL}:private" "$TPL_PRIVATE_SIZE"
        qvm-prefs "$DIFR_TPL" label black

        # Qubes sizes tmpfs (/tmp) to 50% of maxmem; 14336 MB gives ~7 GB /tmp during builds
        qvm-prefs "$DIFR_TPL" memory 4096
        qvm-prefs "$DIFR_TPL" maxmem 14336

        echo "[3/3] Starting '${DIFR_TPL}'..."
        qvm-start "$DIFR_TPL"

        echo ""
        echo "[+] Preparation complete! (/tmp sized to ~7 GB via 14G maxmem)"
        echo "    Next steps:"
        echo "    1. Copy 'build-qubes-difr-template.sh' & 'audit-difr-inventory.sh' into '${DIFR_TPL}'"
        echo "    2. Inside '${DIFR_TPL}', run: sudo ./build-qubes-difr-template.sh"
        echo "    3. Verify with: sudo ./audit-difr-inventory.sh && qvm-copy difr-template-inventory.md"
        echo "    4. Shut down '${DIFR_TPL}' (sudo poweroff)"
        echo "    5. Run '$0 --finalize' in dom0"
        ;;

    --finalize)
        [ $# -ne 1 ] && usage

        echo "[1/4] Verifying '${DIFR_TPL}' is shut down..."
        if qvm-check --running "$DIFR_TPL" >/dev/null 2>&1; then
            echo "[*] Shutting down '${DIFR_TPL}'..."
            qvm-shutdown --wait "$DIFR_TPL"
        fi

        echo "[2/4] Resetting '${DIFR_TPL}' template RAM to production sizing (2048 MB / 4096 MB)..."
        qvm-prefs "$DIFR_TPL" memory 2048
        qvm-prefs "$DIFR_TPL" maxmem 4096

        echo "[3/4] Syncing Qubes Application Menus for '${DIFR_TPL}'..."
        qvm-sync-appmenus "$DIFR_TPL"

        echo "[4/4] Setting default Qubes App Menu whitelist for '${DIFR_TPL}'..."
        qvm-appmenus --set-default-whitelist - "$DIFR_TPL" << 'MENUS_EOF' || true
org.gnome.Ptyxis.desktop
org.gnome.Terminal.desktop
org.gnome.Nautilus.desktop
autopsy.desktop
cyberchef.desktop
org.wireshark.Wireshark.desktop
imhex.desktop
sqlitebrowser.desktop
MENUS_EOF

        echo ""
        echo "[+] Finalization complete!"
        echo "    Create a new isolated case qube anytime with:"
        echo "    $0 --new-case case-01 150"
        ;;

    --new-case)
        [ $# -lt 2 ] || [ $# -gt 3 ] && usage
        CASE_NAME="$2"
        PRIVATE_GB="${3:-$DEFAULT_CASE_PRIVATE_GB}"

        if ! [[ "$PRIVATE_GB" =~ ^[0-9]+$ ]] || [ "$PRIVATE_GB" -lt 20 ]; then
            echo "[!] Error: Private volume size must be an integer >= 20 (in GB)."
            exit 1
        fi

        if ! qvm-check "$DIFR_TPL" >/dev/null 2>&1; then
            echo "[!] Template '${DIFR_TPL}' does not exist. Run --prepare and build it first."
            exit 1
        fi

        if qvm-check "$CASE_NAME" >/dev/null 2>&1; then
            echo "[!] Case AppVM '${CASE_NAME}' already exists."
            exit 1
        fi

        echo "[1/4] Creating isolated orange Case AppVM '${CASE_NAME}' from '${DIFR_TPL}'..."
        qvm-create --template "$DIFR_TPL" --label orange --class AppVM "$CASE_NAME"

        echo "[2/4] Enforcing strict offline isolation & memory sizing (4096 MB / 14336 MB -> ~7 GB /tmp)..."
        qvm-prefs "$CASE_NAME" netvm ""
        qvm-prefs "$CASE_NAME" memory 4096
        qvm-prefs "$CASE_NAME" maxmem 14336

        echo "[3/4] Expanding '${CASE_NAME}:private' volume to ${PRIVATE_GB}G..."
        qvm-volume extend "${CASE_NAME}:private" "${PRIVATE_GB}G"

        echo "[4/4] Linking DisposableVM handoff (${RE_DVM})..."
        if qvm-check "$RE_DVM" >/dev/null 2>&1; then
            qvm-prefs "$CASE_NAME" default_dispvm "$RE_DVM"
            echo " -> Linked default_dispvm to '${RE_DVM}' for suspicious binary handoff."
        else
            echo " -> [Note] '${RE_DVM}' not found; skipping default_dispvm link."
        fi

        echo ""
        echo "[+] Case AppVM '${CASE_NAME}' is ready!"
        echo "    Attach evidence read-only from dom0 using:"
        echo "    qvm-block attach --ro ${CASE_NAME} sys-usb:<device>"
        ;;

    *)
        usage
        ;;
esac
