import QtQuick

// A small pill button; `checked` tints it as a switch that is on.
Rectangle {
    id: root

    property int glyph: 0
    property string text
    property bool checked: false

    signal toggled

    implicitWidth: row.implicitWidth + 20
    implicitHeight: 26
    radius: height / 2
    color: checked ? Qt.alpha(Theme.accent, 0.2) : hover.hovered || activeFocus ? Theme.hover : Theme.track
    border.width: activeFocus ? 1 : 0
    border.color: Theme.focusRing

    activeFocusOnTab: visible
    Keys.onSpacePressed: root.toggled()
    Keys.onReturnPressed: root.toggled()

    Behavior on color {
        ColorAnimation {
            duration: Theme.fast
        }
    }

    Row {
        id: row

        anchors.centerIn: parent
        spacing: 6

        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.glyph !== 0
            color: root.checked ? Theme.accent : Theme.subtext
            font.pixelSize: 12
            code: root.glyph
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            color: root.checked ? Theme.text : Theme.subtext
            font.pixelSize: 11
            font.weight: Font.Medium
            text: root.text
        }
    }

    HoverHandler {
        id: hover

        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: root.toggled()
    }
}
