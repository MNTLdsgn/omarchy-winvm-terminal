#!/usr/bin/env bash
set -euo pipefail

CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/winvm-terminal/config"
if [[ -r "$CONFIG_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
fi

detect_vm_name() {
  if [[ -n "${VM_NAME:-}" ]]; then
    echo "$VM_NAME"
    return 0
  fi
  local first_vm
  first_vm=$(virsh -c qemu:///system list --all --name 2>/dev/null | awk 'NF {print; exit}' || true)
  echo "${first_vm:-win11-vfio}"
}

VM_NAME="$(detect_vm_name)"
START_SCRIPT="/usr/local/bin/start_vm.sh"
STOP_SCRIPT="/usr/local/bin/stop_vm.sh"
GPU_CTL="/usr/local/bin/gpu-power-ctl"

cmd="${1:-status}"

case "$cmd" in
  status)
    STATE=$(virsh -c qemu:///system domstate "$VM_NAME" 2>/dev/null || echo "shut off")
    INFO=$(virsh -c qemu:///system dominfo "$VM_NAME" 2>/dev/null || true)
    VCPUS_CFG=$(echo "$INFO" | awk '/CPU\(s\):/ {print $2}')
    MEM_KB=$(echo "$INFO" | awk '/Max memory:/ {print $3}')
    MEM_GB_CFG=16
    if [[ -n "$MEM_KB" && "$MEM_KB" =~ ^[0-9]+$ ]]; then
      MEM_GB_CFG=$(( MEM_KB / 1024 / 1024 ))
    fi

    TOTAL_CPUS=$(nproc 2>/dev/null || echo 8)
    TOTAL_RAM_KB=$(grep MemTotal /proc/meminfo 2>/dev/null | awk '{print $2}' || echo 16000000)
    TOTAL_RAM_GB=$(( TOTAL_RAM_KB / 1024 / 1024 ))
    VM_DISK_DIR="${VM_DIR:-$HOME/VMs}"
    [[ -d "$VM_DISK_DIR" ]] || VM_DISK_DIR="$HOME"
    DISK_FREE=$(df -h "$VM_DISK_DIR" 2>/dev/null | awk 'NR==2 {print $4}' || echo "?")

    LG="false"
    if pgrep -f '^([^ ]*/)?looking-glass-client' >/dev/null 2>&1; then
      LG="true"
    fi

    GPU_STATE_STR="ready"
    GPU_LNX=2
    if [[ -x "$GPU_CTL" ]]; then
      GPU_JSON=$("$GPU_CTL" status 2>/dev/null || true)
      if [[ "$GPU_JSON" == *'"sleeping":true'* ]]; then
        GPU_STATE_STR="sleeping"
        GPU_LNX=1
      fi
    fi

    if [[ "$STATE" == "running" ]]; then
      GPU_LNX=1
      GPU_VM=1
      CPU_VM=${VCPUS_CFG:-8}
      CPU_LNX=$(( TOTAL_CPUS > CPU_VM ? TOTAL_CPUS - CPU_VM : 0 ))
      RAM_VM=${MEM_GB_CFG:-16}
      RAM_LNX=$(( TOTAL_RAM_GB > RAM_VM ? TOTAL_RAM_GB - RAM_VM : 0 ))
      STORAGE_VM="1 (VM disk)"
      STORAGE_LNX="1 (${DISK_FREE} free)"
      TABLE_LINE="| ALLOC | GPU: Linux 1 / VM 1 (dGPU) | CPU: Linux ${CPU_LNX} / VM ${CPU_VM} | RAM: Linux ${RAM_LNX}G / VM ${RAM_VM}G | STORAGE: Linux 1 / VM 1 |"
    else
      GPU_VM=0
      CPU_VM=0
      CPU_LNX=$TOTAL_CPUS
      RAM_VM=0
      RAM_LNX=$TOTAL_RAM_GB
      STORAGE_VM="0 (unmounted)"
      STORAGE_LNX="1 (${DISK_FREE} free)"
      TABLE_LINE="| ALLOC | GPU: Linux ${GPU_LNX} (${GPU_STATE_STR}) / VM 0 | CPU: Linux ${CPU_LNX} / VM 0 | RAM: Linux ${RAM_LNX}G / VM 0G | STORAGE: Linux 1 / VM 0 (unmounted) |"
    fi

    cat <<EOF
{"vmName":"$VM_NAME","state":"$STATE","vcpus":"${VCPUS_CFG:-8}","memory":"${MEM_GB_CFG}GB","lookingGlass":$LG,"gpuLinux":$GPU_LNX,"gpuVm":$GPU_VM,"cpuLinux":$CPU_LNX,"cpuVm":$CPU_VM,"ramLinux":"${RAM_LNX}G","ramVm":"${RAM_VM}G","storageLinux":"$STORAGE_LNX","storageVm":"$STORAGE_VM","tableLine":"$TABLE_LINE"}
EOF
    ;;

  start)
    echo "[CMD] Starting $VM_NAME..."
    if [[ -x "$START_SCRIPT" ]]; then
      exec "$START_SCRIPT"
    else
      [[ -x "$GPU_CTL" ]] && sudo -n "$GPU_CTL" prepare 2>/dev/null || true
      virsh -c qemu:///system start "$VM_NAME"
      sleep 4
      nohup looking-glass-client -K -F >/dev/null 2>&1 &
    fi
    ;;

  stop)
    echo "[CMD] Stopping $VM_NAME..."
    if [[ -x "$STOP_SCRIPT" ]]; then
      exec "$STOP_SCRIPT"
    else
      pkill -f looking-glass-client 2>/dev/null || true
      virsh -c qemu:///system shutdown "$VM_NAME" || true
      [[ -x "$GPU_CTL" ]] && sudo -n "$GPU_CTL" auto >/dev/null 2>&1 || true
    fi
    ;;

  kill)
    echo "[CMD] Force terminating $VM_NAME and viewers..."
    pkill -f looking-glass-client 2>/dev/null || true
    virsh -c qemu:///system destroy "$VM_NAME" 2>&1 || sudo virsh destroy "$VM_NAME" 2>&1 || true
    [[ -x "$GPU_CTL" ]] && sudo -n "$GPU_CTL" auto >/dev/null 2>&1 || true
    echo "$VM_NAME destroyed."
    ;;

  reboot)
    echo "[CMD] Rebooting $VM_NAME..."
    virsh -c qemu:///system reboot "$VM_NAME" 2>&1 || sudo virsh reboot "$VM_NAME" 2>&1
    ;;

  settings|config)
    echo "[CMD] Launching hardware resource allocation editor..."
    nohup virt-manager --connect qemu:///system --show-domain-editor "$VM_NAME" >/dev/null 2>&1 &
    echo "virt-manager domain editor opened."
    ;;

  viewer|lg)
    echo "[CMD] Launching Looking Glass client..."
    nohup looking-glass-client -K -F >/dev/null 2>&1 &
    echo "looking-glass-client launched."
    ;;

  *)
    echo "Unknown command: $cmd" >&2
    echo "Usage: vm-ctl.sh [status|start|stop|kill|reboot|settings|viewer]" >&2
    exit 1
    ;;
esac
