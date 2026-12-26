import QtQuick

// One of the two answers under a question, side by side in a row.
Rectangle {
    id: root

    property string text
    property bool strong: false

    signal clicked

    width: (parent.width - 8) / 2
    height: 34
    radius: 17
    color: hover.hovered || activeFocus ? Theme.hover : Theme.raised
    border.width: 1
    border.color: activeFocus ? Theme.focusRing : Theme.line
    activeFocusOnTab: true
    Keys.onSpacePressed: root.clicked()
    Keys.onReturnPressed: root.clicked()
    Keys.onEnterPressed: root.clicked()

    Label {
        anchors.centerIn: parent
        color: root.strong ? Theme.accent : Theme.subtext
        text: root.text
    }

    HoverHandler {
        id: hover

        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: root.clicked()
    }
}
