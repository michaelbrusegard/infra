import QtQuick

// A row that turns something on or off.
Rectangle {
    id: root

    property int glyph
    property string text
    property string detail
    property bool checked: false

    signal toggled

    height: 38
    radius: 12
    color: hover.hovered || activeFocus ? Theme.hover : "transparent"
    border.width: activeFocus ? 1 : 0
    border.color: Theme.focusRing

    activeFocusOnTab: true
    Keys.onSpacePressed: root.toggled()
    Keys.onReturnPressed: root.toggled()
    Keys.onEnterPressed: root.toggled()

    HoverHandler {
        id: hover

        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: root.toggled()
    }

    Glyph {
        id: icon

        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: 18
        horizontalAlignment: Text.AlignHCenter
        color: root.checked ? Theme.accent : Theme.subtext
        font.pixelSize: 15
        code: root.glyph

        Behavior on color {
            ColorAnimation {
                duration: Theme.fast
            }
        }
    }

    Label {
        anchors.left: icon.right
        anchors.leftMargin: 10
        anchors.right: detailLabel.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        font.weight: Font.Medium
        text: root.text
    }

    Label {
        id: detailLabel

        anchors.right: track.left
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, root.width / 2)
        color: Theme.muted
        font.pixelSize: 12
        text: root.detail
    }

    Rectangle {
        id: track

        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: 34
        height: 20
        radius: 10
        color: root.checked ? Theme.accent : Theme.track

        Behavior on color {
            ColorAnimation {
                duration: Theme.fast
            }
        }

        Rectangle {
            x: root.checked ? parent.width - width - 2 : 2
            anchors.verticalCenter: parent.verticalCenter
            width: 16
            height: 16
            radius: 8
            color: root.checked ? Theme.black : Theme.subtext

            Behavior on x {
                Spring {
                    quick: true
                }
            }
        }
    }
}
