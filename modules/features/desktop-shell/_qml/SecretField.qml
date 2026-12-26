import QtQuick

// A pill to type a password or PIN in. It takes the keyboard as it appears;
// only an island held open has keys to give it.
Rectangle {
    id: root

    property string prompt

    signal submitted(string secret)
    signal cancelled

    function begin() {
        input.text = "";
        input.forceActiveFocus();
    }

    height: 38
    radius: 19
    color: Theme.raised
    border.width: 1
    border.color: input.activeFocus ? Qt.rgba(1, 1, 1, 0.2) : Theme.line

    onVisibleChanged: if (visible)
        begin()
    Component.onCompleted: if (visible)
        begin()

    TextInput {
        id: input

        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        verticalAlignment: TextInput.AlignVCenter
        echoMode: TextInput.Password
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 13
        clip: true
        enabled: root.visible
        onAccepted: if (text !== "")
            root.submitted(text)
        Keys.onEscapePressed: event => {
            root.cancelled();
            event.accepted = true;
        }
    }

    Label {
        anchors.left: parent.left
        anchors.leftMargin: 16
        anchors.right: parent.right
        anchors.rightMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        visible: input.text === ""
        color: Theme.muted
        text: root.prompt
    }
}
