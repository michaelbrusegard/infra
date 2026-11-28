import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

PanelWindow {
    id: bar

    required property ShellScreen modelData

    screen: modelData
    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: Theme.barHeight + 200
    exclusiveZone: Theme.barHeight
    color: "transparent"

    // Overlay while a polkit prompt is up, so a fullscreen window cannot hide it.
    WlrLayershell.layer: island.wantsKeyboard ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.namespace: "desktop-shell-bar"
    WlrLayershell.keyboardFocus: island.wantsKeyboard ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    mask: Region {
        Region {
            item: left
        }

        Region {
            item: island
        }

        Region {
            item: right
        }
    }

    IdleInhibitor {
        window: bar
        enabled: Session.keepAwake
    }

    // Only the wallpaper sits under the pills, inside the exclusive zone, so
    // the glass bends this copy of it.
    Backdrop {
        id: backdrop

        width: bar.width
        height: Theme.barHeight + 24
        screenHeight: bar.modelData.height
        shown: false
        capture: true
    }

    Pill {
        id: left

        x: Theme.gap
        y: Theme.gap
        backdrop: backdrop
        padding: 4

        Workspaces {
            screen: bar.modelData
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: Session.gaming
            color: Theme.accent
            font.family: Theme.iconFont
            font.pixelSize: 14
            text: Theme.glyph(0xF0297)
        }

        ActiveApp {
            screen: bar.modelData
        }

        Item {
            width: 4
            height: 1
        }
    }

    Island {
        id: island

        anchors.horizontalCenter: parent.horizontalCenter
        y: Theme.gap
        focusedScreen: Hyprland.focusedMonitor?.name === bar.modelData.name
    }

    Pill {
        id: right

        x: bar.width - width - Theme.gap
        y: Theme.gap
        backdrop: backdrop

        Status {
            bar: bar
        }
    }
}
