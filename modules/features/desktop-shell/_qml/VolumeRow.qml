import QtQuick
import Quickshell.Widgets

// One volume: its name and level, an icon that mutes it, and its slider.
Column {
    id: root

    property string icon: ""
    property int glyph
    property string label
    property string detail
    property real value: 0
    property bool muted: false

    signal moved(real value)
    signal toggled

    spacing: 6

    Item {
        width: parent.width
        height: 16

        Label {
            x: 4
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - level.width - 16
            color: Theme.subtext
            font.pixelSize: 12
            text: root.label + (root.detail !== "" && root.detail !== root.label ? "  ·  " + root.detail : "")
        }

        Label {
            id: level

            anchors.right: parent.right
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            color: root.muted ? Theme.muted : Theme.text
            font.pixelSize: 12
            font.weight: Font.DemiBold
            font.features: {
                "tnum": 1
            }
            text: root.muted ? "Muted" : Math.round(slider.shown * 100) + "%"
        }
    }

    Row {
        width: parent.width
        spacing: 8

        Rectangle {
            id: mute

            width: 30
            height: 30
            radius: 15
            color: muteHover.hovered || activeFocus ? Theme.hover : Theme.track
            border.width: activeFocus ? 1 : 0
            border.color: Theme.focusRing
            activeFocusOnTab: true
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
                implicitSize: 18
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

                cursorShape: Qt.PointingHandCursor
            }

            TapHandler {
                onTapped: root.toggled()
            }
        }

        Slider {
            id: slider

            width: parent.width - mute.width - parent.spacing
            value: root.muted ? 0 : root.value
            onMoved: level => root.moved(level)
        }
    }
}
