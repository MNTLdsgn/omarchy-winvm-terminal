#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_USER="$(id -un)"
ASSUME_YES=0

for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=1 ;;
    --uninstall)
      echo "=== Uninstalling WinVM GPU power helper ==="
      sudo systemctl disable --now gpu-power-auto.service 2>/dev/null || true
      sudo rm -f /etc/systemd/system/gpu-power-auto.service
      sudo systemctl daemon-reload
      sudo rm -f /etc/sudoers.d/winvm-gpu-power-ctl /etc/sudoers.d/gpu-power-ctl
      sudo rm -f /usr/local/bin/gpu-power-ctl /usr/local/bin/start_vm.sh /usr/local/bin/stop_vm.sh
      sudo rm -rf /etc/winvm-terminal
      echo "Done. Your VM disk and libvirt definition were not touched."
      exit 0
      ;;
    -h|--help)
      echo "Usage: $0 [--yes] [--uninstall]"
      exit 0
      ;;
  esac
done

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

GPU_DEV=$(detect_dgpu || true)
if [[ -z "$GPU_DEV" ]]; then
  echo "Could not auto-detect a secondary (non-boot) discrete GPU." >&2
  echo "Tip: Ask your AI assistant to check 'lspci -Dnn | grep -E \"VGA|3D|Audio\"' on your laptop." >&2
  exit 1
fi

AUD_DEV=""
if [[ -e "/sys/bus/pci/devices/${GPU_DEV%.*}.1" ]]; then
  AUD_DEV="${GPU_DEV%.*}.1"
fi

ROOT_PORT=$(basename "$(dirname "$(readlink -f "/sys/bus/pci/devices/$GPU_DEV")")")
DEFAULT_VM=$(virsh -c qemu:///system list --all --name 2>/dev/null | awk 'NF {print; exit}' || true)
DEFAULT_VM="${DEFAULT_VM:-win11-vfio}"

echo "=== Detected Hardware ==="
echo "  User:           $TARGET_USER"
echo "  Discrete GPU:   $GPU_DEV ($(lspci -s "$GPU_DEV" 2>/dev/null | sed 's/^[^ ]* //'))"
echo "  GPU Audio:      ${AUD_DEV:-none}"
echo "  PCIe Root Port: $ROOT_PORT"
echo "  Libvirt VM:     $DEFAULT_VM"
echo ""

VM_NAME="$DEFAULT_VM"
if (( ! ASSUME_YES )) && [[ -t 0 ]]; then
  read -rp "VM name in libvirt [$DEFAULT_VM]: " INPUT_VM
  VM_NAME="${INPUT_VM:-$DEFAULT_VM}"
  read -rp "Install GPU sleep/prepare service and VM scripts with sudo? [Y/n]: " CONFIRM
  [[ "${CONFIRM,,}" == "" || "${CONFIRM,,}" == "y" || "${CONFIRM,,}" == "yes" ]] || exit 0
fi

# 1. Save user-level VM name config
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/winvm-terminal"
cat > "${XDG_CONFIG_HOME:-$HOME/.config}/winvm-terminal/config" <<EOF
VM_NAME="$VM_NAME"
EOF

# 2. Save root-level hardware PCI map
sudo install -d -m 0755 /etc/winvm-terminal
sudo tee /etc/winvm-terminal/gpu.conf >/dev/null <<EOF
GPU_DEV="$GPU_DEV"
AUD_DEV="$AUD_DEV"
ROOT_PORT="$ROOT_PORT"
VM_NAME="$VM_NAME"
EOF
sudo chmod 0644 /etc/winvm-terminal/gpu.conf

# 3. Install gpu-power-ctl + VM start/stop hooks
sudo install -m 0755 -o root -g root "$SCRIPT_DIR/gpu-power-ctl" /usr/local/bin/gpu-power-ctl

sudo tee /usr/local/bin/start_vm.sh >/dev/null <<EOF
#!/usr/bin/env bash
sudo /usr/local/bin/gpu-power-ctl prepare
sudo virsh start "$VM_NAME"
sleep 5
looking-glass-client -K -F
EOF
sudo chmod 0755 /usr/local/bin/start_vm.sh

sudo tee /usr/local/bin/stop_vm.sh >/dev/null <<EOF
#!/usr/bin/env bash
pkill -f looking-glass-client 2>/dev/null || true

STATE=\$(sudo virsh domstate "$VM_NAME" 2>/dev/null || echo "shut off")
if [[ "\$STATE" == "shut off" ]]; then
  echo "$VM_NAME is already shut off."
  sudo /usr/local/bin/gpu-power-ctl auto >/dev/null 2>&1 || true
  exit 0
fi

echo "Requesting graceful shutdown for $VM_NAME..."
sudo virsh shutdown "$VM_NAME" >/dev/null 2>&1 || true

for i in {1..15}; do
  STATE=\$(sudo virsh domstate "$VM_NAME" 2>/dev/null || echo "shut off")
  if [[ "\$STATE" == "shut off" ]]; then
    echo "$VM_NAME shut down cleanly."
    sudo /usr/local/bin/gpu-power-ctl auto >/dev/null 2>&1 || true
    exit 0
  fi
  sleep 1
done

echo "Graceful shutdown timed out; forcing power off..."
sudo virsh destroy "$VM_NAME" || true
sudo /usr/local/bin/gpu-power-ctl auto >/dev/null 2>&1 || true
EOF
sudo chmod 0755 /usr/local/bin/stop_vm.sh

# 4. Allow passwordless execution of gpu-power-ctl for the current user
printf '%s ALL=(root) NOPASSWD: /usr/local/bin/gpu-power-ctl\n' "$TARGET_USER" \
  | sudo tee /etc/sudoers.d/winvm-gpu-power-ctl >/dev/null
sudo chmod 0440 /etc/sudoers.d/winvm-gpu-power-ctl
sudo visudo -cf /etc/sudoers.d/winvm-gpu-power-ctl

# 5. Install and enable boot-time AC/battery GPU power sync
sudo tee /etc/systemd/system/gpu-power-auto.service >/dev/null <<'EOF'
[Unit]
Description=Auto-sleep dGPU on battery or prepare on AC charger
After=libvirtd.service multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/gpu-power-ctl auto

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable gpu-power-auto.service

# 6. Apply right now and reload Omarchy shell
sudo /usr/local/bin/gpu-power-ctl auto
omarchy restart shell >/dev/null 2>&1 || omarchy-shell shell reloadPlugins >/dev/null 2>&1 || true

echo ""
echo "=== Host GPU Power Setup Complete ==="
/usr/local/bin/gpu-power-ctl status
