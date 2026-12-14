import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui as Ui

Rectangle {
  id: root

  property var service: null

  property real offsetRight: Style.space(32)
  property real offsetBottom: Style.space(32)

  anchors.bottom: parent.bottom
  anchors.right: parent.right
  anchors.bottomMargin: offsetBottom
  anchors.rightMargin: offsetRight

  width: service && service.expanded ? Style.space(620) : Style.space(450)
  height: service && service.expanded ? Style.space(380) : Style.space(34)

  Behavior on width {
    NumberAnimation {
      duration: Style.duration(180)
      easing.type: Easing.OutCubic
    }
  }

  Behavior on height {
    NumberAnimation {
      duration: Style.duration(180)
      easing.type: Easing.OutCubic
    }
  }

  // Pure square console window styling
  color: Qt.rgba(8/255, 10/255, 14/255, 0.97)
  border.color: Commons.Color.popups.border
  border.width: 1
  radius: 0
  clip: true

  readonly property bool isRunning: service ? service.vmState === "running" : false
  readonly property bool isBusy: service ? service.busy : false
  readonly property color statusColor: isBusy ? "#f1fa8c" : (isRunning ? "#50fa7b" : "#ff5555")
  readonly property string currentUser: Quickshell.env("USER") || "user"

  ColumnLayout {
    anchors.fill: parent
    anchors.margins: 1
    spacing: 0

    // Header / Title bar styled like a TUI console status strip
    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: 32
      color: Qt.rgba(14/255, 18/255, 24/255, 0.98)
      border.color: Qt.rgba(255, 255, 255, 0.08)
      border.width: 1
      radius: 0

      MouseArea {
        id: dragArea
        anchors.fill: parent
        hoverEnabled: true

        property real startMouseX: 0
        property real startMouseY: 0
        property real startMarginRight: 0
        property real startMarginBottom: 0
        property bool dragging: false

        onPressed: function(mouse) {
          dragging = true
          startMouseX = mouse.x
          startMouseY = mouse.y
          startMarginRight = root.offsetRight
          startMarginBottom = root.offsetBottom
        }
        onPositionChanged: function(mouse) {
          if (dragging) {
            var dx = mouse.x - startMouseX
            var dy = mouse.y - startMouseY
            root.offsetRight = Math.max(10, startMarginRight - dx)
            root.offsetBottom = Math.max(10, startMarginBottom - dy)
          }
        }
        onReleased: dragging = false

        onDoubleClicked: {
          if (service) service.expanded = !service.expanded
        }

        RowLayout {
          anchors.fill: parent
          anchors.leftMargin: 8
          anchors.rightMargin: 8
          spacing: 8

          // Console prompt marker & domain title
          Row {
            spacing: 4
            Layout.alignment: Qt.AlignVCenter

            PlainText {
              text: "::"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: "#8be9fd"
            }

            PlainText {
              text: service ? service.vmName : "win11-vfio"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: Commons.Color.foreground
            }

            PlainText {
              text: "::"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: "#8be9fd"
            }
          }

          // Bracketed Live Status Badge
          Row {
            spacing: 2
            Layout.alignment: Qt.AlignVCenter

            PlainText {
              text: "["
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: Commons.Color.muted
            }

            PlainText {
              text: isBusy ? "BUSY" : (isRunning ? "● RUNNING" : "○ SHUT OFF")
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: statusColor
            }

            PlainText {
              text: "]"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: Commons.Color.muted
            }
          }

          // [Prepare GPU] / [Sleep GPU] Toggle Button (to the right of live VM status)
          Rectangle {
            id: gpuToggleBtn
            readonly property bool isGpuAwake: service ? (service.gpuPrepared || (!service.gpuSleeping && service.gpuPresent)) : false
            readonly property bool isGpuBusy: service ? service.gpuBusy : false
            readonly property color btnColor: isGpuBusy ? "#f1fa8c" : (isGpuAwake ? "#ffb86c" : "#8be9fd")

            width: gpuBtnRow.implicitWidth + 8
            height: 20
            radius: 0
            opacity: (isRunning && !isGpuBusy) ? 0.55 : 1.0
            color: gpuBtnHover.containsMouse
              ? Qt.rgba(btnColor.r, btnColor.g, btnColor.b, 0.18)
              : Qt.rgba(btnColor.r, btnColor.g, btnColor.b, 0.08)
            border.color: gpuBtnHover.containsMouse
              ? btnColor
              : Qt.rgba(btnColor.r, btnColor.g, btnColor.b, 0.35)
            border.width: 1
            Layout.alignment: Qt.AlignVCenter

            Row {
              id: gpuBtnRow
              anchors.centerIn: parent
              spacing: 1

              PlainText {
                text: "["
                font.family: Style.font.family
                font.pixelSize: Style.font.caption - 1
                color: Commons.Color.muted
              }
              PlainText {
                text: gpuToggleBtn.isGpuBusy
                  ? "GPU..."
                  : (gpuToggleBtn.isGpuAwake ? "Sleep GPU" : "Prepare GPU")
                font.family: Style.font.family
                font.pixelSize: Style.font.caption - 1
                font.bold: true
                color: gpuToggleBtn.btnColor
              }
              PlainText {
                text: "]"
                font.family: Style.font.family
                font.pixelSize: Style.font.caption - 1
                color: Commons.Color.muted
              }
            }

            MouseArea {
              id: gpuBtnHover
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: if (service) service.toggleGpu()
            }
          }

          // Live Quick Hardware Allocation Specs
          PlainText {
            visible: service ? service.expanded : true
            text: {
              if (!service) return ""
              var gpuTag = isRunning ? "VM(dGPU)" : (service.gpuPrepared ? "READY" : "SLEEP")
              return "GPU:" + gpuTag + " · CPU:" + (isRunning ? service.cpuVm : service.cpuLinux) + " · RAM:" + (isRunning ? service.ramVm : service.ramLinux)
            }
            font.family: Style.font.family
            font.pixelSize: Style.font.caption - 1
            color: Commons.Color.muted
            Layout.alignment: Qt.AlignVCenter
          }

          Item {
            Layout.fillWidth: true
          }

          // Header action buttons: [CLR], [REF], [—]/[⤢]
          Row {
            spacing: 4
            Layout.alignment: Qt.AlignVCenter

            // [CLR] Button
            Rectangle {
              width: clrRow.implicitWidth + 6
              height: 20
              radius: 0
              color: clrHover.containsMouse ? Qt.rgba(241/255, 250/255, 140/255, 0.15) : "transparent"

              Row {
                id: clrRow
                anchors.centerIn: parent
                spacing: 1

                PlainText {
                  text: "["
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  color: Commons.Color.muted
                }
                PlainText {
                  text: "CLR"
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  font.bold: true
                  color: "#f1fa8c"
                }
                PlainText {
                  text: "]"
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  color: Commons.Color.muted
                }
              }

              MouseArea {
                id: clrHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (service) service.clearLog()
              }
            }

            // [REF] Button
            Rectangle {
              width: refRow.implicitWidth + 6
              height: 20
              radius: 0
              color: refHover.containsMouse ? Qt.rgba(139/255, 233/255, 253/255, 0.15) : "transparent"

              Row {
                id: refRow
                anchors.centerIn: parent
                spacing: 1

                PlainText {
                  text: "["
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  color: Commons.Color.muted
                }
                PlainText {
                  text: "REF"
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  font.bold: true
                  color: "#8be9fd"
                }
                PlainText {
                  text: "]"
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  color: Commons.Color.muted
                }
              }

              MouseArea {
                id: refHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (service) service.refreshStatus()
              }
            }

            // [—] / [⤢] Collapse/Expand Toggle
            Rectangle {
              width: expRow.implicitWidth + 6
              height: 20
              radius: 0
              color: expHover.containsMouse ? Qt.rgba(255, 255, 255, 0.15) : "transparent"

              Row {
                id: expRow
                anchors.centerIn: parent
                spacing: 1

                PlainText {
                  text: "["
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  color: Commons.Color.muted
                }
                PlainText {
                  text: service && service.expanded ? "—" : "⤢"
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  font.bold: true
                  color: Commons.Color.foreground
                }
                PlainText {
                  text: "]"
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  color: Commons.Color.muted
                }
              }

              MouseArea {
                id: expHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (service) service.expanded = !service.expanded
              }
            }
          }
        }
      }
    }

    // Expanded Console Body Area
    ColumnLayout {
      id: bodyArea
      visible: service ? service.expanded : true
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.margins: 6
      spacing: 5

      // Console Output Screen Viewport
      Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        color: "#05070a"
        border.color: Qt.rgba(255, 255, 255, 0.08)
        border.width: 1
        radius: 0
        clip: true

        ScrollView {
          id: scroll
          anchors.fill: parent
          anchors.margins: 6
          contentWidth: logList.width

          ListView {
            id: logList
            width: scroll.width - 12
            model: service ? service.logLines : []
            spacing: 2
            delegate: Item {
              width: logList.width
              height: logText.implicitHeight

              PlainText {
                id: logText
                width: parent.width
                text: modelData
                wrapMode: Text.WrapAnywhere
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                color: {
                  var str = String(modelData || "")
                  if (str.indexOf("[CMD]") !== -1) return "#50fa7b"
                  if (str.indexOf("[ERR]") !== -1) return "#ff5555"
                  if (str.indexOf("| ALLOC |") !== -1) return "#ffb86c"
                  if (str.indexOf("[SYS]") !== -1) return "#8be9fd"
                  return "#cacccc"
                }
              }
            }

            onCountChanged: {
              Qt.callLater(function() {
                logList.positionViewAtEnd()
              })
            }
          }
        }
      }

      // Quick Action Buttons with coloured text between "[]"
      RowLayout {
        Layout.fillWidth: true
        spacing: 4

        // [▶ START]
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 26
          radius: 0
          color: btnStart.containsMouse ? Qt.rgba(80/255, 250/255, 123/255, 0.15) : Qt.rgba(80/255, 250/255, 123/255, 0.05)
          border.color: btnStart.containsMouse ? "#50fa7b" : Qt.rgba(80/255, 250/255, 123/255, 0.3)
          border.width: 1

          Row {
            anchors.centerIn: parent
            spacing: 2

            PlainText {
              text: "["
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnStart.containsMouse ? "#50fa7b" : Commons.Color.muted
            }
            PlainText {
              text: "▶ START"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: "#50fa7b"
            }
            PlainText {
              text: "]"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnStart.containsMouse ? "#50fa7b" : Commons.Color.muted
            }
          }

          MouseArea {
            id: btnStart
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (service) service.runAction("start")
          }
        }

        // [■ STOP]
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 26
          radius: 0
          color: btnStop.containsMouse ? Qt.rgba(241/255, 250/255, 140/255, 0.15) : Qt.rgba(241/255, 250/255, 140/255, 0.05)
          border.color: btnStop.containsMouse ? "#f1fa8c" : Qt.rgba(241/255, 250/255, 140/255, 0.3)
          border.width: 1

          Row {
            anchors.centerIn: parent
            spacing: 2

            PlainText {
              text: "["
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnStop.containsMouse ? "#f1fa8c" : Commons.Color.muted
            }
            PlainText {
              text: "■ STOP"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: "#f1fa8c"
            }
            PlainText {
              text: "]"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnStop.containsMouse ? "#f1fa8c" : Commons.Color.muted
            }
          }

          MouseArea {
            id: btnStop
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (service) service.runAction("stop")
          }
        }

        // [⚡ KILL]
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 26
          radius: 0
          color: btnKill.containsMouse ? Qt.rgba(255/255, 85/255, 85/255, 0.15) : Qt.rgba(255/255, 85/255, 85/255, 0.05)
          border.color: btnKill.containsMouse ? "#ff5555" : Qt.rgba(255/255, 85/255, 85/255, 0.3)
          border.width: 1

          Row {
            anchors.centerIn: parent
            spacing: 2

            PlainText {
              text: "["
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnKill.containsMouse ? "#ff5555" : Commons.Color.muted
            }
            PlainText {
              text: "⚡ KILL"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: "#ff5555"
            }
            PlainText {
              text: "]"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnKill.containsMouse ? "#ff5555" : Commons.Color.muted
            }
          }

          MouseArea {
            id: btnKill
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (service) service.runAction("kill")
          }
        }

        // [🔄 REBOOT]
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 26
          radius: 0
          color: btnReboot.containsMouse ? Qt.rgba(189/255, 147/255, 249/255, 0.15) : Qt.rgba(189/255, 147/255, 249/255, 0.05)
          border.color: btnReboot.containsMouse ? "#bd93f9" : Qt.rgba(189/255, 147/255, 249/255, 0.3)
          border.width: 1

          Row {
            anchors.centerIn: parent
            spacing: 2

            PlainText {
              text: "["
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnReboot.containsMouse ? "#bd93f9" : Commons.Color.muted
            }
            PlainText {
              text: "🔄 REBOOT"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: "#bd93f9"
            }
            PlainText {
              text: "]"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnReboot.containsMouse ? "#bd93f9" : Commons.Color.muted
            }
          }

          MouseArea {
            id: btnReboot
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (service) service.runAction("reboot")
          }
        }

        // [⚙ CONFIG]
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 26
          radius: 0
          color: btnSettings.containsMouse ? Qt.rgba(139/255, 233/255, 253/255, 0.15) : Qt.rgba(139/255, 233/255, 253/255, 0.05)
          border.color: btnSettings.containsMouse ? "#8be9fd" : Qt.rgba(139/255, 233/255, 253/255, 0.3)
          border.width: 1

          Row {
            anchors.centerIn: parent
            spacing: 2

            PlainText {
              text: "["
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnSettings.containsMouse ? "#8be9fd" : Commons.Color.muted
            }
            PlainText {
              text: "⚙ CONFIG"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: "#8be9fd"
            }
            PlainText {
              text: "]"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnSettings.containsMouse ? "#8be9fd" : Commons.Color.muted
            }
          }

          MouseArea {
            id: btnSettings
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (service) service.runAction("settings")
          }
        }

        // [🖥 VIEWER]
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 26
          radius: 0
          color: btnLg.containsMouse ? Qt.rgba(255/255, 121/255, 198/255, 0.15) : Qt.rgba(255/255, 121/255, 198/255, 0.05)
          border.color: btnLg.containsMouse ? "#ff79c6" : Qt.rgba(255/255, 121/255, 198/255, 0.3)
          border.width: 1

          Row {
            anchors.centerIn: parent
            spacing: 2

            PlainText {
              text: "["
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnLg.containsMouse ? "#ff79c6" : Commons.Color.muted
            }
            PlainText {
              text: "🖥 VIEWER"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: "#ff79c6"
            }
            PlainText {
              text: "]"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              color: btnLg.containsMouse ? "#ff79c6" : Commons.Color.muted
            }
          }

          MouseArea {
            id: btnLg
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: if (service) service.runAction("viewer")
          }
        }
      }

      // Interactive Terminal Command Prompt
      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 28
        color: "#05070a"
        border.color: promptInput.activeFocus ? "#50fa7b" : Qt.rgba(255, 255, 255, 0.12)
        border.width: 1
        radius: 0

        RowLayout {
          anchors.fill: parent
          anchors.leftMargin: 8
          anchors.rightMargin: 8
          spacing: 6

          PlainText {
            text: root.currentUser + "@winvm:~$ "
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
            color: "#50fa7b"
          }

          TextInput {
            id: promptInput
            Layout.fillWidth: true
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            color: Commons.Color.foreground
            selectByMouse: true
            clip: true

            PlainText {
              anchors.fill: parent
              visible: !promptInput.text && !promptInput.activeFocus
              text: "type command (start, stop, kill, reboot, config, viewer, prepare, sleep, alloc, clear)..."
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              color: Qt.rgba(Commons.Color.muted.r, Commons.Color.muted.g, Commons.Color.muted.b, 0.5)
            }

            onAccepted: {
              var cmd = String(text || "").trim()
              if (cmd.length > 0 && service) {
                service.executeCustomCommand(cmd)
                text = ""
              }
            }
          }
        }
      }
    }
  }
}
