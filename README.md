# Qubes OS DFIR Stack (`tpl-dfir`)

Automated scripts to build, verify, and maintain an offline, write-blocked **Fedora 45 GNOME** Digital Forensics and Incident Response (DFIR) TemplateVM and isolated Case AppVM workflow on **Qubes OS**.

---

## Prerequisites

* **Base Template:** `fedora-45-gnome` installed in `dom0` (install via `sudo qubes-dom0-update qubes-template-fedora-45-gnome` if needed).
* **Disk & RAM Headroom:** `deploy-dfir-dom0.sh --prepare` expands `tpl-dfir:root` to `40G`, `tpl-dfir:private` to `10G`, and sets `maxmem` to `14336 MB` so `/tmp` (`tmpfs`) has ~7 GB during builds before resetting to `2048/4096 MB` at finalization.
* **Qubes UpdateProxy:** Ensure your default update proxy (`sys-firewall` or `sys-whonix`) is reachable at `http://127.0.0.1:8082`.
* **Optional RE Handoff:** Having `dvm-rev-eng` present allows `--new-case` to link right-click disposable sandboxing automatically.

---

## Repository Files

* **`deploy-dfir-dom0.sh`**: `dom0` manager for cloning/resizing (`--prepare`), menu syncing (`--finalize`), and spawning offline Case AppVMs (`--new-case <name> [private-gb]`).
* **`build-qubes-dfir-template.sh`**: Installs native, Python 3.12 (`uv`), Java (Autopsy), Perl (RegRipper 3.0), and `.NET` (Zimmerman) tools into `/usr` and `/opt` while enforcing software write-blocking.
* **`update-dfir-template.sh`**: Refreshes DNF packages, isolated `uv` environments, Zimmerman tools/maps, RegRipper plugins, Autopsy, and CyberChef over `127.0.0.1:8082`.
* **`audit-dfir-inventory.sh`**: Verifies all 55 write-blocker controls and tool wrappers, outputting `dfir-template-inventory.md`.

---

## Deployment Workflow

1. **Prepare Template (`dom0`):**
   ```bash
   chmod +x deploy-dfir-dom0.sh
   ./deploy-dfir-dom0.sh --prepare
   ```

2. **Provision & Audit (`tpl-dfir`):**
   Copy `build-qubes-dfir-template.sh` and `audit-dfir-inventory.sh` into `tpl-dfir`, then run:
   ```bash
   chmod +x build-qubes-dfir-template.sh audit-dfir-inventory.sh
   sudo ./build-qubes-dfir-template.sh
   sudo ./audit-dfir-inventory.sh
   qvm-copy dfir-template-inventory.md
   rm -f ~/*.sh ~/dfir-template-inventory.md
   sudo poweroff
   ```

3. **Finalize & Spawn Case AppVMs (`dom0`):**
   ```bash
   ./deploy-dfir-dom0.sh --finalize
   ./deploy-dfir-dom0.sh --new-case case-01 150
   ```

4. **Attach Evidence Read-Only (`dom0`):**
   ```bash
   qvm-block attach --ro case-01 sys-usb:<device>
   ```

---

## Hardening & Tool Highlights

* **Three-Tier Write-Blocking:** Locks GNOME `dconf` automounting off, enforces kernel read-only mode on `xvd[e-z]*` and `sd[a-z]*` via `udev`, and provisions `/mnt/{raw,ewf,aff,bde,vss,fs}` at boot.
* **Service Masking:** Disables `localsearch`/`tracker` indexers, `packagekit`, Bluetooth, CUPS, and Avahi to prevent background writes or disk thrashing.
* **Core Tooling:** Sleuth Kit, Autopsy, `libewf`, `afflib`, `libbde`, `libfvde`, `libvshadow`, `libevtx`, `liblnk`, `libscca`, `libesedb`, Bulk Extractor, Plaso (`log2timeline.py`/`psort.py`), Volatility 3, Dissect, Regipy, `analyzeMFT.py`, 13 Zimmerman `.NET` parsers, RegRipper 3.0, ImHex, Wireshark, YARA, and offline CyberChef.

---

## Maintenance

To update `tpl-dfir` later, copy `update-dfir-template.sh` into `tpl-dfir` and run `sudo ./update-dfir-template.sh`, followed by `sudo poweroff` and `qvm-sync-appmenus tpl-dfir` in `dom0`.
