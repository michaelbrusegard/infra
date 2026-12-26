import QtQuick

// One line in an expansion: a network, a device, an output.
Rectangle {
    id: root

    property int glyph
    property string text
    property string detail
    property bool selected: false
    property bool busy: false

    signal clicked

    height: 38
    radius: 12
    color: hover.hovered || activeFocus ? Theme.hover : "transparent"
    border.width: activeFocus ? 1 : 0
    border.color: Theme.focusRing

    activeFocusOnTab: true
    Keys.onSpacePressed: root.clicked()
    Keys.onReturnPressed: root.clicked()
    Keys.onEnterPressed: root.clicked()

    HoverHandler {
        id: hover

        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: root.clicked()
    }

    Text {
        id: icon

        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: 18
        horizontalAlignment: Text.AlignHCenter
        color: root.selected ? Theme.accent : Theme.subtext
        font.family: Theme.iconFont
        font.pixelSize: 15
        text: Theme.glyph(root.glyph)
    }

    Text {
        anchors.left: icon.right
        anchors.leftMargin: 10
        anchors.right: trailing.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        elide: Text.ElideRight
        color: root.selected ? Theme.text : Theme.subtext
        font.family: Theme.font
        font.pixelSize: 13
        font.weight: root.selected ? Font.DemiBold : Font.Normal
        textFormat: Text.PlainText
        text: root.text
    }

    Text {
        id: trailing

        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        color: root.selected ? Theme.accent : Theme.muted
        font.family: root.busy || root.selected ? Theme.iconFont : Theme.font
        font.pixelSize: root.busy || root.selected ? 15 : 11
        textFormat: Text.PlainText
        text: root.busy ? Theme.glyph(0xF0450) : root.selected ? Theme.glyph(0xF012C) : root.detail

        RotationAnimation on rotation {
            running: root.busy
            loops: Animation.Infinite
            from: 0
            to: 360
            duration: 900
        }
    }
}
