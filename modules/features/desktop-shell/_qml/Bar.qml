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

    readonly property string panel: Panels.screen === modelData.name ? Panels.name : ""
    exclusiveZone: Theme.barHeight
    color: "transparent"

    // Overlay while a polkit prompt or a panel is up, so a fullscreen window
    // cannot hide what has the keyboard.
    WlrLayershell.layer: island.wantsKeyboard || panel !== "" ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.namespace: "desktop-shell-bar"
    // A panel takes the keyboard while it is open, so one opened from a key
    // can be driven from the keys.
    WlrLayershell.keyboardFocus: island.wantsKeyboard || panel !== "" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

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
        onCleared: Panels.close()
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
        onClicked: Panels.toggle("settings", bar.modelData.name)
    }

    Pill {
        id: right

        x: bar.width - width - Theme.gap
        y: Theme.gap

        Status {
            bar: bar
            onDateClicked: Panels.toggle("center", bar.modelData.name)
        }
    }

    // Tab, Shift+Tab and the up and down arrows walk the panel; Escape closes it.
    FocusScope {
        anchors.fill: parent
        focus: bar.panel !== ""
        Keys.onEscapePressed: Panels.close()
        Keys.onUpPressed: event => {
            const item = Window.window?.activeFocusItem?.nextItemInFocusChain(false);
            if (item)
                item.forceActiveFocus(Qt.BacktabFocusReason);
        }
        Keys.onDownPressed: event => {
            const item = Window.window?.activeFocusItem?.nextItemInFocusChain(true);
            if (item)
                item.forceActiveFocus(Qt.TabFocusReason);
        }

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
