import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets
import Quickshell.Wayland

// A fullscreen window hides the bar. While one does, a level changed from a
// key shows as a small island of its own in the top right, holding only its
// slider, and a new notification as one in the middle. Both grow in like
// the bar's islands, take no input and unmap once faded.
PanelWindow {
    id: root

    required property ShellScreen modelData

    readonly property bool covered: Wm.coversBar(modelData) && Wm.focusedScreen === modelData.name
    readonly property var notification: Notifs.current
    property string kind: ""

    readonly property bool leveling: covered && kind !== ""
    readonly property bool toasting: covered && notification !== null

    // The slider each level shows, by the kind the services flash.
    readonly property var levels: ({
            volume: () => ({
                    glyph: Audio.muted ? 0xF0581 : 0xF057E,
                    value: Audio.muted ? 0 : Audio.volume
                }),
            brightness: () => ({
                    glyph: 0xF00E0,
                    value: Brightness.value
                }),
            keyboard: () => ({
                    glyph: 0xF030C,
                    value: Brightness.keyboard
                })
        })
    readonly property var level: kind !== "" ? levels[kind]() : null

    function refresh() {
        Hyprland.refreshWorkspaces();
        Wm.refresh();
    }

    screen: modelData
    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: 160
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    visible: leveling || toasting || slider.opacity > 0 || toast.opacity > 0

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "desktop-shell-fullscreen"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    mask: Region {}

    onNotificationChanged: if (notification)
        refresh()

    Connections {
        target: Islands

        function onFlashed(name, kind) {
            if (!(kind in root.levels))
                return;
            root.refresh();
            root.kind = kind;
            hide.restart();
        }
    }

    Timer {
        id: hide

        interval: Theme.flashTime
        onTriggered: root.kind = ""
    }

    Rectangle {
        id: slider

        x: root.width - Theme.gap - width
        y: Theme.edge
        width: root.leveling ? 220 : Theme.pill
        height: Theme.pill
        radius: height / 2
        color: Theme.black
        border.width: 1
        border.color: Theme.line
        opacity: 0
        clip: true

        Behavior on width {
            Spring {}
        }

        Appear {
            target: slider
            shown: root.leveling
            delay: 0
        }

        Glyph {
            id: glyph

            x: 11
            anchors.verticalCenter: parent.verticalCenter
            code: root.level?.glyph ?? 0
        }

        Meter {
            anchors.verticalCenter: parent.verticalCenter
            x: glyph.x + glyph.width + 10
            width: 220 - x - 16
            value: root.level?.value ?? 0
        }
    }

    Rectangle {
        id: toast

        readonly property var shown: root.notification
        readonly property string icon: {
            const n = shown;
            if (!n)
                return "";
            if (n.image !== "")
                return n.image;
            if (n.appIcon !== "")
                return Quickshell.iconPath(n.appIcon, true);
            return Wm.iconFor(n.desktopEntry || n.appName);
        }

        x: Math.round((root.width - width) / 2)
        y: Theme.edge
        width: root.toasting ? 420 : 200
        height: root.toasting ? content.implicitHeight + Theme.pad * 2 : Theme.pill
        radius: Math.min(Theme.radius, height / 2)
        color: Theme.black
        border.width: 1
        border.color: Theme.line
        opacity: 0
        clip: true

        Behavior on width {
            Spring {}
        }

        Behavior on height {
            Spring {}
        }

        Appear {
            target: toast
            shown: root.toasting
            delay: 0
        }

        Row {
            id: content

            x: Theme.pad
            y: Theme.pad
            width: 420 - Theme.pad * 2
            spacing: 10

            IconImage {
                implicitSize: toast.icon === "" ? 0 : 36
                source: toast.icon
            }

            Column {
                width: parent.width - (toast.icon === "" ? 0 : 46)
                spacing: 2

                Label {
                    width: parent.width
                    color: Theme.subtext
                    font.pixelSize: 11
                    text: toast.shown?.appName ?? ""
                }

                Label {
                    width: parent.width
                    font.weight: Font.DemiBold
                    text: toast.shown?.summary ?? ""
                }

                Label {
                    width: parent.width
                    visible: text !== ""
                    color: Theme.subtext
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    text: toast.shown?.body ?? ""
                }
            }
        }
    }
}
