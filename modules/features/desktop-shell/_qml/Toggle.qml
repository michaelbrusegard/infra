import QtQuick

// A quick settings tile: the body toggles, the chevron opens its section.
Rectangle {
    id: root

    property int glyph
    property string title
    property string detail
    property bool active: false
    property bool expandable: false
    property bool expanded: false

    signal toggled
    signal expand

    height: 58
    radius: 16
    color: active ? Qt.alpha(Theme.accent, 0.18) : Qt.rgba(1, 1, 1, 0.06)
    border.width: 1
    border.color: activeFocus ? Theme.focusRing : active ? Qt.alpha(Theme.accent, 0.35) : "transparent"

    // Space toggles; Return opens the section when there is one.
    activeFocusOnTab: true
    Keys.onSpacePressed: root.toggled()
    Keys.onReturnPressed: root.expandable ? root.expand() : root.toggled()
    Keys.onEnterPressed: root.expandable ? root.expand() : root.toggled()

    Behavior on color {
        ColorAnimation {
            duration: Theme.fast
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggled()
    }

    Text {
        id: icon

        anchors.left: parent.left
        anchors.leftMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        color: root.active ? Theme.accent : Theme.subtext
        font.family: Theme.iconFont
        font.pixelSize: 18
        text: Theme.glyph(root.glyph)
    }

    Column {
        anchors.left: icon.right
        anchors.leftMargin: 12
        anchors.right: chevron.visible ? chevron.left : parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 1

        Text {
            width: parent.width
            elide: Text.ElideRight
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 13
            font.weight: Font.DemiBold
            text: root.title
        }

        Text {
            width: parent.width
            elide: Text.ElideRight
            color: Theme.subtext
            font.family: Theme.font
            font.pixelSize: 11
            text: root.detail
            visible: text !== ""
        }
    }

    Rectangle {
        id: chevron

        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        width: 28
        height: 28
        radius: 14
        visible: root.expandable
        color: hover.hovered || root.expanded ? Qt.rgba(1, 1, 1, 0.1) : "transparent"

        Text {
            anchors.centerIn: parent
            color: Theme.subtext
            font.family: Theme.iconFont
            font.pixelSize: 15
            rotation: root.expanded ? 90 : 0
            text: Theme.glyph(0xF0142)

            Behavior on rotation {
                NumberAnimation {
                    duration: Theme.fast
                }
            }
        }

        HoverHandler {
            id: hover
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.expand()
        }
    }
}
