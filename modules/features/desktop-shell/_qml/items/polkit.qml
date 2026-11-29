import QtQuick
import qs

// The password prompt for polkit. It holds the keyboard and the overlay layer
// until the request is answered or cancelled.
BarItem {
    id: root

    readonly property var flow: Session.polkit.flow

    name: "polkit"
    shown: false
    demanding: island.bar.focused && Session.polkit.isActive && flow !== null
    viewWidth: 360

    onDemandingChanged: {
        if (demanding)
            island.bar.openItem = root;
        else if (island.bar.openItem === root)
            island.bar.openItem = null;
    }
    onPinnedChanged: if (!pinned && demanding)
        Qt.callLater(() => island.bar.openItem = root)

    peek: Column {
        spacing: 10

        Label {
            width: parent.width
            font.weight: Font.DemiBold
            wrapMode: Text.WordWrap
            maximumLineCount: 3
            text: root.flow?.message ?? ""
        }

        Rectangle {
            width: parent.width
            height: 36
            radius: 18
            color: Theme.raised
            border.width: 1
            border.color: root.flow?.failed ? Theme.red : Theme.line

            TextInput {
                id: secret

                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                verticalAlignment: TextInput.AlignVCenter
                focus: true
                echoMode: root.flow?.responseVisible ? TextInput.Normal : TextInput.Password
                passwordCharacter: "•"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 14
                clip: true
                onAccepted: if (root.flow?.isResponseRequired) {
                    root.flow.submit(text);
                    text = "";
                }
                Keys.onEscapePressed: root.flow?.cancelAuthenticationRequest()

                Connections {
                    target: root

                    function onDemandingChanged() {
                        secret.text = "";
                    }
                }
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 16
                visible: secret.text === ""
                color: Theme.muted
                text: root.flow?.inputPrompt || "Password"
            }
        }

        Label {
            width: parent.width
            color: root.flow?.supplementaryIsError || root.flow?.failed ? Theme.red : Theme.subtext
            font.pixelSize: 12
            text: root.flow?.failed ? "Wrong password" : root.flow?.supplementaryMessage ?? ""
            visible: text !== ""
        }
    }
}
