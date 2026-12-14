import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Item {
  id: root

  property string vmName: "win11-vfio"
  property string vmState: "shut off"
  property string vcpus: "8"
  property string memory: "16GB"
  property bool lookingGlass: false
  property bool busy: false
  property bool expanded: true

  // Live Discrete GPU Sleep / Passthrough State
  property bool gpuHelperAvailable: true
  property bool gpuPrepared: false
  property bool gpuSleeping: true
  property bool gpuPresent: false
  property bool gpuBusy: false
  property string gpuDriver: "none"
  property string gpuPowerState: "removed"
  property string rootPowerState: "D3cold"
  property string powerWatts: "0.0"
  property bool lastOnBattery: UPower.onBattery
  property bool hasBootSynced: false

  // Live Hardware Resource Allocation Counts
  property int gpuLinux: 1
  property int gpuVm: 0
  property int cpuLinux: 8
  property int cpuVm: 0
  property string ramLinux: "16G"
  property string ramVm: "0G"
  property string storageLinux: "1"
  property string storageVm: "0 (unmounted)"
  property string allocationTableLine: "| ALLOC | GPU: Linux 1 / VM 0 | CPU: Linux 8 / VM 0 | RAM: Linux 16G / VM 0G | STORAGE: Linux 1 / VM 0 (unmounted) |"

  property var logLines: [
    "[SYS] WinVM Terminal initialized.",
    "[SYS] Ready. Click quick actions or type 'help' below."
  ]

  readonly property string pluginDir: Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "").replace(/\/$/, "")
  readonly property string scriptPath: pluginDir + "/vm-ctl.sh"
  readonly property string gpuCtlPath: "/usr/local/bin/gpu-power-ctl"

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function formatTime() {
    var d = new Date()
    var pad = function(n) { return (n < 10 ? "0" : "") + n }
    return pad(d.getHours()) + ":" + pad(d.getMinutes()) + ":" + pad(d.getSeconds())
  }

  function appendLog(prefix, text) {
    if (!text) return
    var entry = "[" + formatTime() + "] [" + prefix + "] " + String(text).trim()
    var lines = (root.logLines || []).slice(-59)
    lines.push(entry)
    root.logLines = lines
  }

  function clearLog() {
    root.logLines = ["[" + formatTime() + "] [SYS] Log cleared. Ready for commands."]
  }

  function refreshStatus() {
    if (!statusProc.running) statusProc.running = true
    if (!gpuStatusProc.running) gpuStatusProc.running = true
  }

  function applyGpuStatusJson(raw) {
    var txt = String(raw || "").trim()
    if (!txt) return
    try {
      var data = JSON.parse(txt)
      root.gpuHelperAvailable = true
      root.gpuPrepared = !!data.prepared
      root.gpuSleeping = !!data.sleeping
      root.gpuPresent = !!data.gpuPresent
      if (data.driver !== undefined) root.gpuDriver = String(data.driver)
      if (data.gpuPowerState !== undefined) root.gpuPowerState = String(data.gpuPowerState)
      if (data.rootPowerState !== undefined) root.rootPowerState = String(data.rootPowerState)
      if (data.powerWatts !== undefined) root.powerWatts = String(data.powerWatts)
    } catch (e) {
      // ignore json errors
    }
  }

  function runGpuAction(action, logAction) {
    action = String(action || "").trim()
    if (!action || root.gpuBusy) return

    if (!root.gpuHelperAvailable) {
      if (logAction) {
        appendLog("SYS", "GPU sleep helper not installed yet. Run setup/install-host.sh from the plugin folder.")
      }
      return
    }

    if (action === "sleep" && root.vmState !== "shut off") {
      appendLog("ERR", "Cannot sleep GPU while " + root.vmName + " is running.")
      return
    }

    if (logAction) appendLog("CMD", "gpu-power-ctl " + action)
    root.gpuBusy = true
    gpuActionProc.pendingAction = action
    gpuActionProc.logResult = !!logAction
    gpuActionProc.errText = ""
    gpuActionProc.command = ["sudo", "-n", root.gpuCtlPath, action]
    gpuActionProc.running = true
  }

  function toggleGpu() {
    if (root.gpuPrepared || (!root.gpuSleeping && root.gpuPresent)) {
      runGpuAction("sleep", true)
    } else {
      runGpuAction("prepare", true)
    }
  }

  function syncGpuAutoPolicy() {
    if (!root.gpuHelperAvailable) return
    if (UPower.onBattery && root.vmState !== "shut off") {
      refreshStatus()
      return
    }
    runGpuAction("auto", false)
  }

  function runAction(action) {
    action = String(action || "").trim()
    if (!action) return

    appendLog("CMD", "vm-ctl " + action)
    root.busy = true

    if (action === "start" || action === "settings" || action === "config" || action === "viewer" || action === "lg") {
      Quickshell.execDetached([root.scriptPath, action])
      appendLog("SYS", "Action dispatched: " + action)
      root.busy = false
      statusTimer.restart()
    } else {
      actionProc.currentAction = action
      actionProc.command = [root.scriptPath, action]
      actionProc.running = true
    }
  }

  function executeCustomCommand(cmd) {
    cmd = String(cmd || "").trim()
    if (!cmd) return

    if (cmd === "clear") {
      clearLog()
      return
    }

    if (cmd === "help") {
      appendLog("SYS", "Available: start, stop, kill, reboot, config, viewer, prepare, sleep, status, alloc, clear")
      return
    }

    if (cmd === "prepare" || cmd === "prepare-gpu") {
      runGpuAction("prepare", true)
      return
    }

    if (cmd === "sleep" || cmd === "sleep-gpu") {
      runGpuAction("sleep", true)
      return
    }

    if (cmd === "gpu") {
      toggleGpu()
      return
    }

    if (cmd === "status" || cmd === "alloc") {
      appendLog("CMD", "Checking live resource allocations...")
      appendLog("SYS", root.allocationTableLine)
      refreshStatus()
      return
    }

    if (cmd === "start" || cmd === "stop" || cmd === "kill" || cmd === "reboot" || cmd === "settings" || cmd === "config" || cmd === "viewer" || cmd === "lg") {
      runAction(cmd)
      return
    }

    appendLog("CMD", cmd)
    rawProc.command = ["bash", "-c", cmd]
    rawProc.running = true
  }

  // Periodic Status & Resource Allocation Poller
  Process {
    id: statusProc
    command: [root.scriptPath, "status"]
    running: false

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var raw = String(text || "").trim()
        if (!raw) return
        try {
          var data = JSON.parse(raw)
          if (data.vmName && data.vmName !== root.vmName) {
            root.vmName = String(data.vmName)
          }

          var stateChanged = data.state && data.state !== root.vmState
          if (stateChanged) {
            root.vmState = data.state
            root.appendLog("SYS", root.vmName + " state: " + data.state)
          }

          if (data.vcpus) root.vcpus = data.vcpus
          if (data.memory) root.memory = data.memory
          if (data.lookingGlass !== undefined) root.lookingGlass = !!data.lookingGlass

          if (data.gpuLinux !== undefined) root.gpuLinux = data.gpuLinux
          if (data.gpuVm !== undefined) root.gpuVm = data.gpuVm
          if (data.cpuLinux !== undefined) root.cpuLinux = data.cpuLinux
          if (data.cpuVm !== undefined) root.cpuVm = data.cpuVm
          if (data.ramLinux !== undefined) root.ramLinux = data.ramLinux
          if (data.ramVm !== undefined) root.ramVm = data.ramVm
          if (data.storageLinux !== undefined) root.storageLinux = data.storageLinux
          if (data.storageVm !== undefined) root.storageVm = data.storageVm

          if (data.tableLine) {
            var allocChanged = data.tableLine !== root.allocationTableLine
            root.allocationTableLine = data.tableLine
            if (stateChanged || allocChanged) {
              if (data.state === "running") {
                root.appendLog("SYS", "Hardware mounted into VM:")
              } else if (stateChanged) {
                root.appendLog("SYS", "Hardware released back to Linux:")
              }
              root.appendLog("SYS", data.tableLine)
            }
          }
        } catch (e) {
          // ignore json errors
        }
      }
    }
  }

  Timer {
    id: statusTimer
    interval: 3000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: root.refreshStatus()
  }

  Process {
    id: gpuStatusProc
    command: [root.gpuCtlPath, "status"]
    running: false

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyGpuStatusJson(text)
    }
    onExited: function(exitCode) {
      if (exitCode === 127) {
        root.gpuHelperAvailable = false
      }
    }
  }

  Process {
    id: gpuActionProc
    property string pendingAction: ""
    property bool logResult: false
    property string errText: ""
    running: false

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyGpuStatusJson(text)
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: gpuActionProc.errText = String(text || "").trim()
    }
    onExited: function(exitCode) {
      root.gpuBusy = false
      if (exitCode !== 0) {
        root.appendLog("ERR", gpuActionProc.errText || ("gpu-power-ctl exited " + exitCode))
      } else if (gpuActionProc.logResult) {
        if (root.gpuSleeping) {
          root.appendLog("SYS", "dGPU put to sleep (D3cold).")
        } else if (root.gpuPrepared) {
          root.appendLog("SYS", "dGPU prepared for VM passthrough (vfio-pci).")
        }
      }
      gpuActionProc.errText = ""
      root.refreshStatus()
    }
  }

  Timer {
    id: unplugDebounceTimer
    interval: 2000
    repeat: false
    onTriggered: {
      if (UPower.onBattery) root.syncGpuAutoPolicy()
    }
  }

  Timer {
    id: bootSyncTimer
    interval: 1000
    repeat: false
    onTriggered: root.syncGpuAutoPolicy()
  }

  Connections {
    target: UPower
    function onOnBatteryChanged() {
      var wasOnBattery = root.lastOnBattery
      root.lastOnBattery = UPower.onBattery
      if (!wasOnBattery && UPower.onBattery) {
        unplugDebounceTimer.restart()
      } else if (wasOnBattery && !UPower.onBattery) {
        unplugDebounceTimer.stop()
        root.syncGpuAutoPolicy()
      }
    }
  }

  Component.onCompleted: {
    root.refreshStatus()
    if (!root.hasBootSynced) {
      root.hasBootSynced = true
      bootSyncTimer.restart()
    }
  }

  // Action Process for Stop, Kill, Reboot
  Process {
    id: actionProc
    property string currentAction: ""
    running: false

    stdout: SplitParser {
      onRead: function(line) {
        root.appendLog("OUT", line)
      }
    }

    stderr: SplitParser {
      onRead: function(line) {
        root.appendLog("ERR", line)
      }
    }

    onExited: function(exitCode) {
      root.busy = false
      root.refreshStatus()
    }
  }

  // Raw command runner
  Process {
    id: rawProc
    running: false

    stdout: SplitParser {
      onRead: function(line) {
        root.appendLog("OUT", line)
      }
    }

    stderr: SplitParser {
      onRead: function(line) {
        root.appendLog("ERR", line)
      }
    }

    onExited: function(exitCode) {
      root.refreshStatus()
    }
  }

  // Shell IPC target
  ShellIpc {
    target: "io.github.mntldsgn.winvm-terminal"

    function start(): void { root.runAction("start") }
    function stop(): void { root.runAction("stop") }
    function kill(): void { root.runAction("kill") }
    function reboot(): void { root.runAction("reboot") }
    function settings(): void { root.runAction("settings") }
    function viewer(): void { root.runAction("viewer") }
    function toggle(): void { root.expanded = !root.expanded }
    function refresh(): void { root.refreshStatus() }
    function clear(): void { root.clearLog() }
    function gpuPrepare(): void { root.runGpuAction("prepare", true) }
    function gpuSleep(): void { root.runGpuAction("sleep", true) }
    function gpuToggle(): void { root.toggleGpu() }
  }

  // Layer Shell Panel Window
  Variants {
    id: windowVariants
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: win
        required property var modelData

        screen: modelData
        visible: modelData && Quickshell.screens.length > 0 && modelData.name === Quickshell.screens[0].name

        anchors {
          top: true
          bottom: true
          left: true
          right: true
        }

        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        WlrLayershell.namespace: "mntldsgn-winvm-terminal"

        mask: Region {
          item: terminalBox
        }

        TerminalBox {
          id: terminalBox
          service: root
        }
      }
    }
  }
}
