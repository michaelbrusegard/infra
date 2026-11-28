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
    implicitHeight: Theme.barHeight + 180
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

    Pill {
        id: left

        x: Theme.gap
        y: (Theme.barHeight - height) / 2

        Workspaces {
            screen: bar.modelData
        }

        ActiveApp {}
    }

    Island {
        id: island

        anchors.horizontalCenter: parent.horizontalCenter
        y: (Theme.barHeight - Theme.pill) / 2
        focusedScreen: Hyprland.focusedMonitor?.name === bar.modelData.name
    }

    Pill {
        id: right

        x: bar.width - width - Theme.gap
        y: (Theme.barHeight - height) / 2

        Status {
            bar: bar
        }
    }
}
