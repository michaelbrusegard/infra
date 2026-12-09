import QtQuick
import Quickshell.Networking
import qs

BarItem {
    id: root

    property var askPassword: null

    readonly property var wifi: Networking.devices.values.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property var wired: Networking.devices.values.find(d => d.type === DeviceType.Wired && d.connected) ?? null
    readonly property var network: wifi?.networks.values.find(n => n.connected) ?? null

    function strength(level) {
        if (level > 0.75)
            return 0xF0928;
        if (level > 0.5)
            return 0xF0925;
        if (level > 0.25)
            return 0xF0922;
        return 0xF091F;
    }

    name: "wifi"
    shown: wifi !== null || wired !== null
    viewWidth: 440

    onCurrentChanged: if (!current)
        root.askPassword = null

    // The scanner starts again once the device can scan, so a scan is asked
    // for as soon as Wi-Fi comes back on instead of while the radio is off.
    Binding {
        target: root.wifi
        property: "scannerEnabled"
        value: root.current && root.wifi?.state !== ConnectionState.Unknown
        when: root.wifi !== null
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        color: root.wired || root.network ? Theme.text : Theme.muted
        code: {
            if (root.wired)
                return 0xF0200;
            if (!Networking.wifiEnabled)
                return 0xF05AA;
            if (!root.network)
                return 0xF092F;
            return root.strength(root.network.signalStrength);
        }
    }

    view: Column {
        spacing: 2

        Switch {
            width: parent.width
            visible: root.wifi !== null
            glyph: Networking.wifiEnabled ? 0xF0928 : 0xF05AA
            text: root.wired ? "Wi-Fi  ·  wired too" : "Wi-Fi"
            detail: !Networking.wifiEnabled ? "Off" : root.network ? root.network.name + "  ·  " + Math.round(root.network.signalStrength * 100) + "%" : "Not connected"
            checked: Networking.wifiEnabled
            onToggled: Networking.wifiEnabled = !Networking.wifiEnabled
        }

        Heading {
            visible: Networking.wifiEnabled && root.wifi !== null
            text: "networks"
        }

        Grid {
            width: parent.width
            columns: 2
            columnSpacing: 8

            Repeater {
                model: Networking.wifiEnabled ? (root.wifi?.networks.values ?? []).filter(n => n.name !== "").sort((a, b) => (b.connected - a.connected) || (b.signalStrength - a.signalStrength)).slice(0, 8) : []

                ListRow {
                    required property var modelData

                    width: (parent.width - 8) / 2
                    glyph: root.strength(modelData.signalStrength)
                    text: modelData.name
                    detail: modelData.security === WifiSecurityType.Open ? "" : Theme.glyph(0xF033E)
                    selected: modelData.connected
                    busy: modelData.stateChanging
                    onClicked: {
                        if (modelData.connected)
                            modelData.disconnect();
                        else if (modelData.known || modelData.security === WifiSecurityType.Open)
                            modelData.connect();
                        else {
                            // Only an item held open takes the keyboard; a
                            // card opened by hovering gets no keys to type.
                            root.island.pin(root);
                            root.askPassword = modelData;
                        }
                    }
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 38
            radius: 19
            visible: root.askPassword !== null
            color: Theme.raised
            border.width: 1
            border.color: psk.activeFocus ? Qt.rgba(1, 1, 1, 0.2) : Theme.line

            onVisibleChanged: if (visible) {
                psk.text = "";
                psk.forceActiveFocus();
            }

            TextInput {
                id: psk

                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                verticalAlignment: TextInput.AlignVCenter
                echoMode: TextInput.Password
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 13
                clip: true
                enabled: root.askPassword !== null
                onAccepted: if (text !== "" && root.askPassword) {
                    root.askPassword.connectWithPsk(text);
                    root.askPassword = null;
                }
                Keys.onEscapePressed: event => {
                    root.askPassword = null;
                    event.accepted = true;
                }
            }

            Label {
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                visible: psk.text === ""
                color: Theme.muted
                text: "Password for " + (root.askPassword?.name ?? "")
            }
        }
    }
}
