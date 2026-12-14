#!/usr/bin/env bash
set -euo pipefail

# Beginner-friendly VFIO + Windows 11 + Looking Glass setup helper for Omarchy/Arch.
# Tip: Consider reviewing this script with an AI assistant before running it on your machine.

VM_NAME="${VM_NAME:-win11-vfio}"
VM_DIR="${VM_DIR:-$HOME/VMs}"
DISK_SIZE="${DISK_SIZE:-120G}"
ISO_DIR="$VM_DIR/isos"
STATE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/winvm-terminal"
BACKUP_DIR="$STATE_DIR/backups"
VIRTIO_ISO="$ISO_DIR/virtio-win.iso"
mkdir -p "$BACKUP_DIR" "$VM_DIR" "$ISO_DIR"

rebuild_boot() {
  if [[ -f /etc/default/limine ]]; then
    sudo limine-mkinitcpio
  elif [[ -f /etc/default/grub ]]; then
    sudo mkinitcpio -P
    sudo grub-mkconfig -o /boot/grub/grub.cfg
  else
    sudo mkinitcpio -P
  fi
}

if [[ "${1:-}" == "--revert" ]]; then
  if sudo virsh dominfo "$VM_NAME" &>/dev/null; then
    sudo virsh destroy "$VM_NAME" 2>/dev/null || true
    sudo virsh undefine "$VM_NAME" --nvram 2>/dev/null || sudo virsh undefine "$VM_NAME"
  fi
  [[ -f "$BACKUP_DIR/mkinitcpio.conf.bak" ]] && sudo cp "$BACKUP_DIR/mkinitcpio.conf.bak" /etc/mkinitcpio.conf
  [[ -f "$BACKUP_DIR/limine.bak" && -f /etc/default/limine ]] && sudo cp "$BACKUP_DIR/limine.bak" /etc/default/limine
  [[ -f "$BACKUP_DIR/grub.bak" && -f /etc/default/grub ]] && sudo cp "$BACKUP_DIR/grub.bak" /etc/default/grub
  sudo rm -f /etc/tmpfiles.d/10-looking-glass.conf /dev/shm/looking-glass /etc/modprobe.d/vfio.conf
  rebuild_boot
  [[ "${2:-}" == "--purge" ]] && rm -rf "$VM_DIR/${VM_NAME}.qcow2" "$ISO_DIR"
  echo "Reverted! Run 'sudo reboot'."
  exit 0
fi

WIN_ISO="${1:-}"
[[ ! -f "$BACKUP_DIR/mkinitcpio.conf.bak" ]] && cp /etc/mkinitcpio.conf "$BACKUP_DIR/mkinitcpio.conf.bak"
[[ -f /etc/default/limine && ! -f "$BACKUP_DIR/limine.bak" ]] && cp /etc/default/limine "$BACKUP_DIR/limine.bak"
[[ -f /etc/default/grub && ! -f "$BACKUP_DIR/grub.bak" ]] && cp /etc/default/grub "$BACKUP_DIR/grub.bak"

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

GPU_ADDR=$(detect_dgpu || true)
if [[ -z "$GPU_ADDR" ]]; then
  echo "Error: Could not find a secondary (non-boot) discrete GPU for passthrough." >&2
  exit 1
fi

AUD_ADDR=""
[[ -e "/sys/bus/pci/devices/${GPU_ADDR%.*}.1" ]] && AUD_ADDR="${GPU_ADDR%.*}.1"

GPU_ID=$(lspci -nns "$GPU_ADDR" | grep -oP '\[\K[0-9a-f]{4}:[0-9a-f]{4}(?=\])' | head -n1)
PCI_IDS="$GPU_ID"
if [[ -n "$AUD_ADDR" ]]; then
  AUD_ID=$(lspci -nns "$AUD_ADDR" | grep -oP '\[\K[0-9a-f]{4}:[0-9a-f]{4}(?=\])' | head -n1)
  [[ -n "$AUD_ID" ]] && PCI_IDS="${PCI_IDS},${AUD_ID}"
fi

IOMMU_FLAG="intel_iommu=on"
grep -qi "AuthenticAMD" /proc/cpuinfo && IOMMU_FLAG="amd_iommu=on"

echo "Detected discrete GPU: $GPU_ADDR ($PCI_IDS), IOMMU flag: $IOMMU_FLAG"

sudo pacman -S --needed --noconfirm qemu-full libvirt virt-manager edk2-ovmf dnsmasq iptables-nft swtpm wget
if ! command -v looking-glass-client &>/dev/null; then
  if command -v yay &>/dev/null; then
    yay -S --needed --noconfirm looking-glass || echo "Warning: AUR looking-glass build failed; install manually later."
  elif command -v paru &>/dev/null; then
    paru -S --needed --noconfirm looking-glass || echo "Warning: AUR looking-glass build failed; install manually later."
  else
    echo "Note: looking-glass-client not found. Install 'looking-glass' from the AUR (e.g. yay -S looking-glass)."
  fi
fi

sudo systemctl enable --now libvirtd
sudo virsh net-autostart default 2>/dev/null || true
sudo virsh net-start default 2>/dev/null || true
sudo usermod -aG libvirt,kvm,input "$USER"

sudo tee /etc/modprobe.d/vfio.conf >/dev/null <<EOF
options vfio-pci ids=${PCI_IDS} disable_idle_d3=0
blacklist nvidia
blacklist nvidia_drm
blacklist nvidia_modeset
blacklist nvidia_uvm
blacklist nouveau
EOF

grep -q "vfio_pci" /etc/mkinitcpio.conf || sudo sed -i 's/^MODULES=(/MODULES=(vfio_pci vfio vfio_iommu_type1 /' /etc/mkinitcpio.conf

VFIO_PARAMS="${IOMMU_FLAG} iommu=pt vfio-pci.ids=${PCI_IDS} vfio_pci.disable_idle_d3=0"
if [[ -f /etc/default/limine ]]; then
  grep -q "vfio-pci.ids" /etc/default/limine || echo "KERNEL_CMDLINE[default]+=\" ${VFIO_PARAMS}\"" | sudo tee -a /etc/default/limine
elif [[ -f /etc/default/grub ]]; then
  grep -q "vfio-pci.ids" /etc/default/grub || sudo sed -i "s|^GRUB_CMDLINE_LINUX_DEFAULT=\"|GRUB_CMDLINE_LINUX_DEFAULT=\"${VFIO_PARAMS} |" /etc/default/grub
fi
rebuild_boot

echo "f /dev/shm/looking-glass 0660 $USER libvirt -" | sudo tee /etc/tmpfiles.d/10-looking-glass.conf
sudo systemd-tmpfiles --create /etc/tmpfiles.d/10-looking-glass.conf

if [[ ! -f "$VIRTIO_ISO" ]]; then
  wget -O "$VIRTIO_ISO" "https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win.iso"
fi

# Size VM conservatively based on host hardware
TOTAL_RAM_GB=$(awk '/MemTotal/ {printf "%d", $2/1024/1024}' /proc/meminfo)
TOTAL_CPUS=$(nproc)
VM_RAM_GB=$(( TOTAL_RAM_GB >= 30 ? 16 : (TOTAL_RAM_GB / 2) ))
VM_VCPUS=$(( TOTAL_CPUS >= 12 ? 8 : (TOTAL_CPUS / 2) ))
[[ "$VM_RAM_GB" -lt 4 ]] && VM_RAM_GB=4
[[ "$VM_VCPUS" -lt 2 ]] && VM_VCPUS=2

[[ ! -f "$VM_DIR/${VM_NAME}.qcow2" ]] && qemu-img create -f qcow2 "$VM_DIR/${VM_NAME}.qcow2" "$DISK_SIZE"

GPU_BUS="0x${GPU_ADDR:5:2}"; GPU_SLOT="0x${GPU_ADDR:8:2}"; GPU_FUNC="0x${GPU_ADDR:11:1}"
AUD_XML=""
if [[ -n "$AUD_ADDR" ]]; then
  AUD_BUS="0x${AUD_ADDR:5:2}"; AUD_SLOT="0x${AUD_ADDR:8:2}"; AUD_FUNC="0x${AUD_ADDR:11:1}"
  AUD_XML="<hostdev mode='subsystem' type='pci' managed='yes'><source><address domain='0x0000' bus='${AUD_BUS}' slot='${AUD_SLOT}' function='${AUD_FUNC}'/></source></hostdev>"
fi

WIN_ISO_XML=""
if [[ -n "$WIN_ISO" && -f "$WIN_ISO" ]]; then
  WIN_ISO_ABS=$(realpath "$WIN_ISO")
  WIN_ISO_XML="<disk type='file' device='cdrom'><driver name='qemu' type='raw'/><source file='${WIN_ISO_ABS}'/><target dev='sda' bus='sata'/><readonly/></disk>"
fi

VENDOR_ID="GenuineIntel"
grep -qi "AuthenticAMD" /proc/cpuinfo && VENDOR_ID="AuthenticAMD"

cat <<XML > "/tmp/${VM_NAME}.xml"
<domain type='kvm'>
  <name>${VM_NAME}</name>
  <memory unit='GiB'>${VM_RAM_GB}</memory>
  <currentMemory unit='GiB'>${VM_RAM_GB}</currentMemory>
  <memoryBacking><nosharepages/></memoryBacking>
  <vcpu placement='static'>${VM_VCPUS}</vcpu>
  <os firmware='efi'><type arch='x86_64' machine='pc-q35-9.0'>hvm</type><boot dev='hd'/><boot dev='cdrom'/></os>
  <features><acpi/><apic/><hyperv mode='custom'><relaxed state='on'/><vapic state='on'/><spinlocks state='on' retries='8191'/><vendor_id state='on' value='${VENDOR_ID}'/></hyperv><kvm><hidden state='on'/></kvm></features>
  <cpu mode='host-passthrough' check='none' migratable='on'><cache mode='passthrough'/></cpu>
  <devices>
    <disk type='file' device='disk'><driver name='qemu' type='qcow2' cache='none' io='native' discard='unmap'/><source file='${VM_DIR}/${VM_NAME}.qcow2'/><target dev='vda' bus='virtio'/></disk>
    ${WIN_ISO_XML}
    <disk type='file' device='cdrom'><driver name='qemu' type='raw'/><source file='${VIRTIO_ISO}'/><target dev='sdb' bus='sata'/><readonly/></disk>
    <interface type='network'><source network='default'/><model type='virtio'/></interface>
    <tpm model='tpm-crb'><backend type='emulator' version='2.0'/></tpm>
    <hostdev mode='subsystem' type='pci' managed='yes'><source><address domain='0x0000' bus='${GPU_BUS}' slot='${GPU_SLOT}' function='${GPU_FUNC}'/></source></hostdev>
    ${AUD_XML}
    <shmem name='looking-glass'><model type='ivshmem-plain'/><size unit='M'>128</size></shmem>
    <input type='mouse' bus='virtio'/><input type='keyboard' bus='virtio'/>
  </devices>
</domain>
XML

if sudo virsh dominfo "$VM_NAME" &>/dev/null; then
  echo "VM '$VM_NAME' already exists in libvirt; keeping existing VM definition."
else
  sudo virsh define "/tmp/${VM_NAME}.xml"
fi
rm -f "/tmp/${VM_NAME}.xml"
echo "=== VFIO VM setup complete! ==="
