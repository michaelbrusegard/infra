import QtQuick
import Quickshell.Widgets

// One level: its name and value, an icon that mutes it when `mutable`, and
// its thin slider.
Column {
    id: root

    property string icon: ""
    property int glyph
    property string label
    property string detail
    property real level: 0
    property bool muted: false
    property bool mutable: true
    property string value: ""

    signal moved(real value)
    signal toggled

    spacing: 2

    Item {
        width: parent.width
        height: 16

        Label {
            x: 4
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - amount.width - 16
            color: Theme.subtext
            font.pixelSize: 12
            text: root.label + (root.detail !== "" && root.detail !== root.label ? "  ·  " + root.detail : "")
        }

        Label {
            id: amount

            anchors.right: parent.right
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            color: root.muted ? Theme.muted : Theme.text
            font.pixelSize: 12
            font.weight: Font.DemiBold
            font.features: {
                "tnum": 1
            }
            text: root.muted ? "Muted" : root.value !== "" ? root.value : Math.round(slider.shown * 100) + "%"
        }
    }

    Row {
        width: parent.width
        spacing: 8

        Rectangle {
            id: mute

            anchors.verticalCenter: parent.verticalCenter
            width: 24
            height: 24
            radius: 12
            color: root.mutable && (muteHover.hovered || activeFocus) ? Theme.hover : "transparent"
            border.width: activeFocus ? 1 : 0
            border.color: Theme.focusRing
            activeFocusOnTab: root.mutable
            Keys.onSpacePressed: root.toggled()
            Keys.onReturnPressed: root.toggled()

            Behavior on color {
                ColorAnimation {
                    duration: Theme.fast
                }
            }

            IconImage {
                anchors.centerIn: parent
                visible: root.icon !== ""
                implicitSize: 16
                source: root.icon
                opacity: root.muted ? 0.35 : 1

                Behavior on opacity {
                    Fade {}
                }
            }

            Glyph {
                anchors.centerIn: parent
                visible: root.icon === "" || root.muted
                color: root.muted && root.icon !== "" ? Theme.red : root.muted ? Theme.muted : Theme.subtext
                font.pixelSize: root.icon === "" ? 15 : 11
                anchors.horizontalCenterOffset: root.icon === "" ? 0 : 9
                anchors.verticalCenterOffset: root.icon === "" ? 0 : 9
                code: root.muted && root.icon !== "" ? 0xF075F : root.glyph
            }

            HoverHandler {
                id: muteHover

                cursorShape: root.mutable ? Qt.PointingHandCursor : Qt.ArrowCursor
            }

            TapHandler {
                enabled: root.mutable
                onTapped: root.toggled()
            }
        }

        Slider {
            id: slider

            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - mute.width - parent.spacing
            value: root.muted ? 0 : root.level
            onMoved: level => root.moved(level)
        }
    }
}
