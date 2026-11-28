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
    implicitHeight: Theme.barHeight + 720

    property string panel: ""
    exclusiveZone: Theme.barHeight
    color: "transparent"

    // Overlay while a polkit prompt is up, so a fullscreen window cannot hide it.
    WlrLayershell.layer: island.wantsKeyboard ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.namespace: "desktop-shell-bar"
    WlrLayershell.keyboardFocus: island.wantsKeyboard ? WlrKeyboardFocus.Exclusive : panel !== "" ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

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

        Region {
            item: settings.visible ? settings : null
        }

        Region {
            item: center.visible ? center : null
        }
    }

    // Clicking anywhere outside the bar closes an open panel.
    HyprlandFocusGrab {
        windows: [bar]
        active: bar.panel !== ""
        onCleared: bar.panel = ""
    }

    IdleInhibitor {
        window: bar
        enabled: Session.keepAwake
    }

    Pill {
        id: left

        x: Theme.gap
        y: Theme.gap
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

    // Clicks on the status pill that no icon takes open quick settings.
    MouseArea {
        x: right.x
        y: right.y
        width: right.width
        height: right.height
        cursorShape: Qt.PointingHandCursor
        onClicked: bar.panel = bar.panel === "settings" ? "" : "settings"
    }

    Pill {
        id: right

        x: bar.width - width - Theme.gap
        y: Theme.gap

        Status {
            bar: bar
            onDateClicked: bar.panel = bar.panel === "center" ? "" : "center"
        }
    }

    FocusScope {
        anchors.fill: parent
        focus: bar.panel !== ""
        Keys.onEscapePressed: bar.panel = ""

        Panel {
            id: settings

            x: bar.width - width - Theme.gap
            y: Theme.barHeight + Theme.gap
            open: bar.panel === "settings"

            QuickSettings {
                open: settings.open
            }
        }

        Panel {
            id: center

            x: bar.width - width - Theme.gap
            y: Theme.barHeight + Theme.gap
            open: bar.panel === "center"

            Center {
                open: center.open
            }
        }
    }
}
