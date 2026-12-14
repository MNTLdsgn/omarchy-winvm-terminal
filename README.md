# WinVM Terminal for Omarchy

A floating desktop control panel for managing a **Windows GPU-passthrough VM** (`QEMU/KVM` + `Looking Glass`) on [Omarchy](https://omarchy.org/), with **smart laptop battery management** built right into the header bar.

> [!IMPORTANT]
> **New to Linux or GPU Passthrough? Use an AI Assistant (Recommended)**
>
> Setting up GPU passthrough (`VFIO`) touches low-level parts of your laptop—your BIOS virtualization settings, bootloader (`Limine` or `GRUB`), kernel drivers, and a Windows virtual machine. Every laptop model wires its graphics card slightly differently.
>
> **We strongly recommend using an LLM / AI coding assistant** (such as Claude Code, Gemini, Codex, or Antigravity) to inspect your exact hardware before applying system changes, help you enable IOMMU in BIOS, and customize the setup safely. You can paste the prompt in [Using an AI Assistant to Set This Up](#using-an-ai-assistant-to-set-this-up) directly into your AI tool.

---

## What This Plugin Does (In Plain English)

If you have a **dual-GPU laptop** (for example, Intel or AMD integrated graphics running Linux, plus a dedicated NVIDIA or AMD GPU passed through to Windows for CAD, SolidWorks, or gaming), keeping the dedicated GPU idle under `vfio-pci` often leaves it awake—burning **25–30 W extra** and cutting battery life in half.

This plugin adds a compact terminal widget to your desktop wallpaper layer with:

- **One-click VM controls:** `[▶ START]`, `[■ STOP]`, `[⚡ KILL]`, `[🔄 REBOOT]`, `[⚙ CONFIG]` (`virt-manager`), and `[🖥 VIEWER]` (`looking-glass-client`).
- **Live resource split:** Shows how many CPU cores, GB of RAM, and GPUs are currently assigned to Linux vs. Windows.
- **`[Prepare GPU]` / `[Sleep GPU]` toggle (next to the VM status badge):**
  - **On battery (including `balanced` mode):** Automatically puts the dedicated GPU to sleep (`D3cold`) at boot, when you unplug your charger, and when the VM shuts down—stopping the ~40 W battery drain.
  - **On charger (AC or USB-C):** Automatically wakes and binds the GPU to `vfio-pci` so your VM is ready to launch.
  - **Manual override anytime:** Need to run the VM on battery? Just click **`[Prepare GPU]`**. Want the laptop cooler/quieter on the charger? Click **`[Sleep GPU]`** (blocked safely if Windows is currently running).

---

## Will This Work on My Laptop?

This plugin works best on **Omarchy (Arch Linux + Hyprland)** laptops that have:

1. **Two GPUs:** An integrated GPU (iGPU) driving your Linux desktop and a separate discrete GPU (dGPU) dedicated to the Windows VM.
2. **IOMMU / Virtualization enabled in BIOS:** Intel `VT-d` or AMD `SVM` + `IOMMU`.
3. **Clean IOMMU grouping:** Your discrete GPU and its audio device should be in their own IOMMU group (or separable from critical host devices).

*If you aren't sure whether your laptop meets these requirements, ask your AI assistant to run `lspci -nnk` and check `/sys/kernel/iommu_groups` for you.*

---

## Using an AI Assistant to Set This Up

If you are new to Linux, clone or add the plugin first, then open your terminal AI assistant in the plugin folder and paste:

```text
I want to set up the WinVM Terminal plugin in ~/.config/omarchy/plugins/io.github.mntldsgn.winvm-terminal.
Before changing anything on my system:
1. Check my CPU, bootloader (Limine or GRUB), GPUs (lspci -nnk), and IOMMU groups.
2. Tell me if my laptop supports dedicated GPU passthrough and D3cold sleep cleanly.
3. Walk me through reviewing and running setup/setup-vfio.sh (if I don't have a VM yet) and setup/install-host.sh.
4. Keep backups of any system config files you touch so I can revert easily.
```

---

## Installation

### Step 1: Install the Omarchy Shell Plugin

```bash
omarchy plugin add https://github.com/MNTLdsgn/omarchy-winvm-terminal.git --enable
```

*(Note: Installing an Omarchy plugin only copies the desktop widget files. Because GPU power control and `libvirt` require administrator (`sudo`) permissions, you complete Step 2 once in your terminal.)*

### Step 2: Set Up Your Windows VM (Skip if You Already Have One)

If you haven't created a GPU-passthrough Windows 11 VM yet, download a Windows 11 ISO from Microsoft, then run the helper script (it backs up your bootloader/initramfs configs first and auto-detects your GPU):

```bash
cd ~/.config/omarchy/plugins/io.github.mntldsgn.winvm-terminal
./setup/setup-vfio.sh ~/Downloads/Win11.iso
```

Then **reboot** so IOMMU and `vfio-pci` take effect, open `virt-manager` to finish installing Windows, and install the **Looking Glass Host** + **VirtIO** drivers inside Windows.

### Step 3: Enable Auto GPU Sleep / Prepare

Run the host helper installer. It auto-detects your dedicated GPU PCI address, audio device, PCIe root port, and VM name, and asks before making changes:

```bash
cd ~/.config/omarchy/plugins/io.github.mntldsgn.winvm-terminal
./setup/install-host.sh
```

That's it! The widget appears on your desktop with the `[Prepare GPU]` / `[Sleep GPU]` button right next to the VM status badge.

---

## Built-In Commands

You can also type commands directly into the `user@winvm:~$` prompt inside the widget:

- `start` / `stop` / `kill` / `reboot` — Control the Windows VM
- `prepare` / `sleep` / `gpu` — Prepare, sleep, or toggle the discrete GPU
- `viewer` — Open Looking Glass (`looking-glass-client -K -F`)
- `config` — Open `virt-manager` hardware settings
- `alloc` / `status` — Show live CPU, RAM, GPU, and storage split
- `clear` / `help` — Clear log or list commands

---

## How to Undo Everything Safely

Nothing is permanent. You can cleanly remove every system change without touching your personal files:

1. **Remove GPU sleep service, sudoers rule, and launch scripts** (keeps your VM intact):
   ```bash
   ~/.config/omarchy/plugins/io.github.mntldsgn.winvm-terminal/setup/install-host.sh --uninstall
   ```
2. **Optional — Revert VFIO bootloader/kernel changes** (add `--purge` only if you also want to delete the VM disk image):
   ```bash
   ~/.config/omarchy/plugins/io.github.mntldsgn.winvm-terminal/setup/setup-vfio.sh --revert
   ```
3. **Remove the Omarchy plugin:**
   ```bash
   omarchy plugin remove io.github.mntldsgn.winvm-terminal
   ```

---

## Publishing Note (Before Submitting to Omarchy Plugins)

1. Optionally add a `preview.png` screenshot in the repository root.
2. Validate before pushing:
   ```bash
   omarchy plugin validate .
   ```

## License

MIT — see [LICENSE](LICENSE).
