import QtQuick
import Quickshell
import Quickshell.Widgets
import qs

// What is playing. A new track shows itself for a moment.
BarItem {
    id: root

    readonly property var player: Media.player
    readonly property string track: (player?.trackTitle ?? "") + "\n" + (player?.trackArtist ?? "")

    function time(seconds) {
        const s = Math.floor(seconds);
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    name: "media"
    shown: Media.active
    viewWidth: 300

    onTrackChanged: if (player?.trackTitle)
        root.poke()

    component Art: ClippingRectangle {
        color: Theme.raised

        Image {
            anchors.fill: parent
            sourceSize.width: parent.width * 2
            sourceSize.height: parent.height * 2
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            source: root.player?.trackArtUrl ?? ""
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.current && (root.player?.isPlaying ?? false)
        onTriggered: root.player?.positionChanged()
    }

    Art {
        anchors.verticalCenter: parent.verticalCenter
        visible: (root.player?.trackArtUrl ?? "") !== ""
        width: 18
        height: 18
        radius: 9
    }

    Bars {
        anchors.verticalCenter: parent.verticalCenter
        playing: root.player?.isPlaying ?? false
    }

    peek: Column {
        spacing: 10

        Row {
            width: parent.width
            spacing: 12

            Art {
                width: 52
                height: 52
                radius: 12
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 64
                spacing: 2

                Label {
                    width: parent.width
                    font.weight: Font.DemiBold
                    text: root.player?.trackTitle ?? ""
                }

                Label {
                    width: parent.width
                    color: Theme.subtext
                    font.pixelSize: 12
                    text: root.player?.trackArtist ?? ""
                }

                Label {
                    width: parent.width
                    color: Theme.muted
                    font.pixelSize: 11
                    text: root.player?.identity ?? ""
                }
            }
        }

        Item {
            width: parent.width
            height: 14
            visible: (root.player?.length ?? 0) > 0

            Label {
                id: elapsed

                anchors.verticalCenter: parent.verticalCenter
                color: Theme.muted
                font.pixelSize: 10
                font.features: {
                    "tnum": 1
                }
                text: root.time(root.player?.position ?? 0)
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                x: elapsed.width + 8
                width: parent.width - elapsed.width - remaining.width - 16
                height: 3
                radius: 1.5
                color: Theme.track

                Rectangle {
                    readonly property real length: root.player?.length ?? 0

                    width: length > 0 ? parent.width * Math.min(1, (root.player?.position ?? 0) / length) : 0
                    height: parent.height
                    radius: parent.radius
                    color: Theme.text

                    Behavior on width {
                        Spring {
                            quick: true
                        }
                    }
                }
            }

            Label {
                id: remaining

                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.muted
                font.pixelSize: 10
                font.features: {
                    "tnum": 1
                }
                text: "-" + root.time(Math.max(0, (root.player?.length ?? 0) - (root.player?.position ?? 0)))
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 22

            Repeater {
                model: [
                    {
                        glyph: 0xF04AE,
                        act: () => root.player?.previous()
                    },
                    {
                        glyph: root.player?.isPlaying ? 0xF03E4 : 0xF040A,
                        act: () => root.player?.togglePlaying()
                    },
                    {
                        glyph: 0xF04AD,
                        act: () => root.player?.next()
                    }
                ]

                Rectangle {
                    id: control

                    required property var modelData

                    width: 34
                    height: 34
                    radius: 17
                    color: controlHover.hovered || activeFocus ? Theme.hover : "transparent"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.focusRing
                    activeFocusOnTab: true
                    Keys.onSpacePressed: modelData.act()
                    Keys.onReturnPressed: modelData.act()

                    Glyph {
                        anchors.centerIn: parent
                        font.pixelSize: 20
                        code: control.modelData.glyph
                    }

                    HoverHandler {
                        id: controlHover

                        cursorShape: Qt.PointingHandCursor
                    }

                    TapHandler {
                        onTapped: control.modelData.act()
                    }
                }
            }
        }
    }
}
