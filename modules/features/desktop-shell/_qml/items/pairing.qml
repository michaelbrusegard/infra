import QtQuick
import qs

// The prompt for a Bluetooth device that pairs with a code. Like the polkit
// one, it holds the keyboard until it is answered.
BarItem {
    id: root

    readonly property var request: Pairing.request
    readonly property bool question: request !== null && request.kind !== "type"

    component Choice: Rectangle {
        id: choice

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
        Keys.onSpacePressed: choice.clicked()
        Keys.onReturnPressed: choice.clicked()
        Keys.onEnterPressed: choice.clicked()

        Label {
            anchors.centerIn: parent
            color: choice.strong ? Theme.accent : Theme.subtext
            text: choice.text
        }

        HoverHandler {
            id: hover

            cursorShape: Qt.PointingHandCursor
        }

        TapHandler {
            onTapped: choice.clicked()
        }
    }

    name: "pairing"
    shown: false
    demanding: island.bar.focused && request !== null
    viewWidth: 320

    onDemandingChanged: {
        if (demanding)
            island.bar.openItem = root;
        else if (island.bar.openItem === root)
            island.bar.openItem = null;
    }
    onHeldChanged: if (!held && demanding)
        Qt.callLater(() => island.bar.openItem = root)

    view: Column {
        id: prompt

        // Kept while the card fades out after the answer.
        property var last: null

        spacing: 10
        Keys.onEscapePressed: Pairing.answer(false)

        Binding on last {
            when: root.request !== null
            value: root.request
            restoreMode: Binding.RestoreNone
        }

        Label {
            width: parent.width
            font.weight: Font.DemiBold
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            text: prompt.last?.kind === "type" ? "Type this on " + prompt.last.device + ", then Return" : prompt.last?.kind === "compare" ? "Does " + prompt.last.device + " show this code?" : (prompt.last?.device ?? "") + " wants to pair"
        }

        Label {
            width: parent.width
            visible: text !== ""
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: 28
            font.weight: Font.DemiBold
            font.letterSpacing: 4
            text: prompt.last?.code ?? ""
        }

        Row {
            width: parent.width
            spacing: 8

            Choice {
                focus: true
                text: root.question ? "Refuse" : "Cancel"
                onClicked: Pairing.answer(false)
            }

            Choice {
                visible: root.question
                strong: true
                text: "Pair"
                onClicked: Pairing.answer(true)
            }
        }
    }
}
