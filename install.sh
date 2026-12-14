#!/usr/bin/env bash
set -euo pipefail

# All-in-one setup script for WinVM Terminal (VFIO Windows GPU-passthrough + Auto GPU Sleep).
# Designed for Omarchy / Arch Linux dual-GPU laptops.
# Recommendation: If you are new to Linux, ask an AI assistant to review your hardware checks with you first.

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="io.github.mntldsgn.winvm-terminal"
PLUGIN_DEST="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins/$PLUGIN_ID"

ASSUME_YES=0
WIN_ISO=""
VM_NAME_ARG=""
DISK_SIZE_ARG="120G"
UNINSTALL=0
REVERT_VFIO=0

usage() {
  cat <<EOF
Usage: ./install.sh [options]

Options:
  --iso <path>         Path to a Windows 11 ISO (optional; needed only for fresh VM creation)
  --vm-name <name>     Libvirt VM name (default: existing VM or win11-vfio)
  --disk-size <size>   Virtual disk size for new VM (default: 120G)
  --yes, -y            Skip interactive confirmation prompts
  --uninstall          Remove GPU sleep service, sudoers rule, and launch scripts
  --uninstall-all      Also revert VFIO bootloader/kernel changes (keeps VM disk)
  -h, --help           Show this help
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --iso)
      WIN_ISO="${2:-}"
      shift 2
      ;;
    --vm-name)
      VM_NAME_ARG="${2:-}"
      shift 2
      ;;
    --disk-size)
      DISK_SIZE_ARG="${2:-120G}"
      shift 2
      ;;
    --yes|-y)
      ASSUME_YES=1
      shift
      ;;
    --uninstall)
      UNINSTALL=1
      shift
      ;;
    --uninstall-all)
      UNINSTALL=1
      REVERT_VFIO=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
done

if (( UNINSTALL )); then
  "$REPO_DIR/setup/install-host.sh" --uninstall
  if (( REVERT_VFIO )); then
    VM_NAME="${VM_NAME_ARG:-win11-vfio}" "$REPO_DIR/setup/setup-vfio.sh" --revert
  fi
  echo "Uninstall complete."
  exit 0
fi

detect_dgpu() {
  local dev cls boot
  for dev in /sys/bus/pci/devices/*; do
    [[ -r "$dev/class" ]] || continue
    cls=$(<"$dev/class")
    if [[ "$cls" == 0x0300* || "$cls" == 0x0302* ]]; then
      boot="0"
      [[ -r "$dev/boot_vga" ]] && boot=$(<"$dev/boot_vga")
      if [[ "$boot" != "1" ]]; then
        basename "$dev"
        return 0
      fi
    fi
  done
  return 1
}

echo "============================================================"
echo "  WinVM Terminal — Full Replicable Setup (Omarchy / Arch)"
echo "============================================================"
echo ""
echo "Tip: New to Linux? We recommend running this with an AI assistant"
echo "helping you check BIOS (VT-d / SVM) and IOMMU compatibility."
echo ""

# Pre-flight checks
for req in pacman virsh omarchy; do
  if ! command -v "$req" &>/dev/null; then
    if [[ "$req" == "virsh" ]]; then
      continue # Will be installed by setup-vfio.sh
    fi
    echo "Error: Required command '$req' not found. This installer targets Omarchy / Arch Linux." >&2
    exit 1
  fi
done

if ! grep -qE '\b(vmx|svm)\b' /proc/cpuinfo; then
  echo "Error: Hardware virtualization (Intel VT-x / AMD-V) is disabled in BIOS/UEFI." >&2
  echo "Enable virtualization + VT-d/IOMMU in your BIOS first, then re-run." >&2
  exit 1
fi

GPU_DEV=$(detect_dgpu || true)
if [[ -z "$GPU_DEV" ]]; then
  echo "Error: Could not detect a secondary (non-boot) discrete GPU." >&2
  echo "This setup requires a dual-GPU laptop (an iGPU for Linux + a dGPU for the VM)." >&2
  exit 1
fi

GPU_DESC=$(lspci -s "$GPU_DEV" 2>/dev/null | sed 's/^[^ ]* //' || echo "$GPU_DEV")
ROOT_PORT=$(basename "$(dirname "$(readlink -f "/sys/bus/pci/devices/$GPU_DEV")")")
EXISTING_VM=$(virsh -c qemu:///system list --all --name 2>/dev/null | awk 'NF {print; exit}' || true)
VM_NAME="${VM_NAME_ARG:-${EXISTING_VM:-win11-vfio}}"

echo "Pre-flight hardware summary:"
echo "  Discrete GPU:   $GPU_DEV ($GPU_DESC)"
echo "  PCIe Root Port: $ROOT_PORT"
echo "  Target VM Name: $VM_NAME"
echo "  Plugin Folder:  $PLUGIN_DEST"
echo ""

if (( ! ASSUME_YES )) && [[ -t 0 ]]; then
  read -rp "VM name to configure [$VM_NAME]: " INPUT_VM
  VM_NAME="${INPUT_VM:-$VM_NAME}"

  if [[ -z "$WIN_ISO" && -z "$EXISTING_VM" ]]; then
    read -rp "Path to Windows 11 ISO (leave blank to attach later in virt-manager): " INPUT_ISO
    WIN_ISO="${INPUT_ISO:-}"
  fi

  read -rp "Virtual disk size if creating a new VM [$DISK_SIZE_ARG]: " INPUT_SIZE
  DISK_SIZE_ARG="${INPUT_SIZE:-$DISK_SIZE_ARG}"

  echo ""
  echo "This will:"
  echo "  1. Install and validate the '$PLUGIN_ID' Omarchy plugin"
  echo "  2. Install QEMU, Libvirt, OVMF, Looking Glass & configure VFIO (with backups)"
  echo "  3. Install auto GPU sleep/prepare service (D3cold on battery, ready on charger)"
  echo ""
  read -rp "Proceed with installation? [Y/n]: " CONFIRM
  [[ "${CONFIRM,,}" == "" || "${CONFIRM,,}" == "y" || "${CONFIRM,,}" == "yes" ]] || exit 0
fi

# Step 1: Ensure plugin files are installed in Omarchy's plugins directory
echo ""
echo "==> [1/4] Installing Omarchy shell plugin..."
if [[ "$REPO_DIR" != "$PLUGIN_DEST" ]]; then
  mkdir -p "$PLUGIN_DEST"
  cp -a "$REPO_DIR/manifest.json" "$REPO_DIR/Service.qml" "$REPO_DIR/TerminalBox.qml" \
    "$REPO_DIR/PlainText.qml" "$REPO_DIR/vm-ctl.sh" "$REPO_DIR/i18n" "$REPO_DIR/setup" \
    "$PLUGIN_DEST/"
  [[ -f "$REPO_DIR/README.md" ]] && cp -a "$REPO_DIR/README.md" "$PLUGIN_DEST/"
  [[ -f "$REPO_DIR/LICENSE" ]] && cp -a "$REPO_DIR/LICENSE" "$PLUGIN_DEST/"
fi
chmod +x "$PLUGIN_DEST/vm-ctl.sh" "$PLUGIN_DEST/setup/gpu-power-ctl" \
  "$PLUGIN_DEST/setup/install-host.sh" "$PLUGIN_DEST/setup/setup-vfio.sh"

omarchy plugin validate "$PLUGIN_DEST"
omarchy plugin enable "$PLUGIN_ID" 2>/dev/null || true

# Step 2: Run VFIO + Libvirt + Looking Glass setup
echo ""
echo "==> [2/4] Configuring QEMU/KVM, VFIO, and Looking Glass..."
if [[ -n "$WIN_ISO" ]]; then
  VM_NAME="$VM_NAME" DISK_SIZE="$DISK_SIZE_ARG" "$PLUGIN_DEST/setup/setup-vfio.sh" "$WIN_ISO"
else
  VM_NAME="$VM_NAME" DISK_SIZE="$DISK_SIZE_ARG" "$PLUGIN_DEST/setup/setup-vfio.sh"
fi

# Step 3: Install GPU sleep/prepare controller, sudoers, systemd unit, and VM launch hooks
echo ""
echo "==> [3/4] Installing GPU auto-sleep/prepare service..."
VM_NAME="$VM_NAME" "$PLUGIN_DEST/setup/install-host.sh" --yes

# Step 4: Set battery power profile to power-saver (GPU sleep still works in balanced mode too)
echo ""
echo "==> [4/4] Finalizing Omarchy battery profile & shell reload..."
if (( ! ASSUME_YES )) && [[ -t 0 ]]; then
  read -rp "Set Omarchy battery power profile to 'power-saver' for best battery life? [Y/n]: " SET_PP
  if [[ "${SET_PP,,}" == "" || "${SET_PP,,}" == "y" || "${SET_PP,,}" == "yes" ]]; then
    omarchy powerprofiles set battery power-saver 2>/dev/null || true
  fi
fi
omarchy restart shell >/dev/null 2>&1 || omarchy-shell shell reloadPlugins >/dev/null 2>&1 || true

echo ""
echo "============================================================"
echo "  Setup Complete!"
echo "============================================================"
echo "Next steps:"
echo "  1. Reboot your laptop so IOMMU & VFIO take effect:  sudo reboot"
echo "  2. If this is a fresh Windows VM:"
echo "     - Open virt-manager (or click [⚙ CONFIG]) to install Windows 11."
echo "     - Inside Windows, install VirtIO drivers (virtio-win.iso) and Looking Glass Host."
echo "  3. Use the [Prepare GPU] / [Sleep GPU] button on the WinVM widget anytime."
echo "     (On battery it sleeps automatically; on charger it readies automatically.)"
echo "============================================================"
