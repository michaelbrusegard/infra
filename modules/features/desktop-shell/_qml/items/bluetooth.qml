import QtQuick
import Quickshell.Bluetooth
import qs

BarItem {
    id: root

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property var linked: adapter?.devices.values.filter(d => d.connected) ?? []
    readonly property bool searching: pinned && (adapter?.enabled ?? false)

    function deviceGlyph(icon) {
        if (icon.includes("headset") || icon.includes("headphone"))
            return 0xF02CB;
        if (icon.includes("mouse"))
            return 0xF037D;
        if (icon.includes("keyboard"))
            return 0xF030C;
        if (icon.includes("phone"))
            return 0xF03F2;
        if (icon.includes("audio") || icon.includes("speaker"))
            return 0xF04C3;
        if (icon.includes("game"))
            return 0xF0297;
        return 0xF00AF;
    }

    function battery(device) {
        return device.batteryAvailable ? Math.round(device.battery * 100) + "%" : "";
    }

    // BlueZ may report discovery only after the expansion has closed, so stop
    // it whenever it runs without the expansion wanting it.
    function reconcile() {
        if (root.adapter?.enabled && root.adapter.discovering !== root.searching)
            root.adapter.discovering = root.searching;
    }

    name: "bluetooth"
    shown: adapter !== null
    viewWidth: 300

    onSearchingChanged: reconcile()

    Connections {
        target: root.adapter

        function onDiscoveringChanged() {
            root.reconcile();
        }
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        color: root.linked.length > 0 ? Theme.text : root.adapter?.enabled ? Theme.subtext : Theme.muted
        code: root.linked.length > 0 ? 0xF00B1 : root.adapter?.enabled ? 0xF00AF : 0xF00B2
    }

    peek: Column {
        spacing: 2

        Label {
            leftPadding: 4
            font.weight: Font.DemiBold
            text: "Bluetooth"
        }

        Label {
            leftPadding: 4
            visible: root.linked.length === 0
            color: Theme.subtext
            font.pixelSize: 12
            text: root.adapter?.enabled ? "No devices connected" : "Off"
        }

        Repeater {
            model: root.pinned ? [] : root.linked

            Row {
                required property var modelData

                width: parent.width
                leftPadding: 4
                topPadding: 4
                spacing: 8

                Glyph {
                    color: Theme.accent
                    code: root.deviceGlyph(parent.modelData.icon)
                }

                Label {
                    width: parent.width - 80
                    font.pixelSize: 12
                    text: parent.modelData.name
                }

                Label {
                    color: Theme.subtext
                    font.pixelSize: 12
                    text: root.battery(parent.modelData)
                }
            }
        }
    }

    panel: Column {
        spacing: 2

        Switch {
            width: parent.width
            glyph: 0xF00AF
            text: "Bluetooth"
            checked: root.adapter?.enabled ?? false
            onToggled: if (root.adapter)
                root.adapter.enabled = !root.adapter.enabled
        }

        Heading {
            visible: root.adapter?.enabled ?? false
            text: root.adapter?.discovering ? "devices · searching" : "devices"
        }

        Repeater {
            model: root.adapter?.enabled ? root.adapter.devices.values.filter(d => d.name !== "" && d.name !== d.address.replace(/:/g, "-")).sort((a, b) => (b.connected - a.connected) || (b.paired - a.paired)).slice(0, 8) : []

            ListRow {
                id: device

                required property var modelData

                width: parent.width
                glyph: root.deviceGlyph(modelData.icon)
                text: modelData.name
                detail: modelData.connected ? root.battery(modelData) : modelData.paired ? "" : "Pair"
                selected: modelData.connected
                busy: modelData.pairing || modelData.state === BluetoothDeviceState.Connecting || modelData.state === BluetoothDeviceState.Disconnecting
                onClicked: {
                    if (modelData.connected)
                        modelData.disconnect();
                    else if (modelData.paired)
                        modelData.connect();
                    else
                        modelData.pair();
                }

                Connections {
                    target: device.modelData

                    function onPairedChanged() {
                        if (!device.modelData.paired)
                            return;
                        device.modelData.trusted = true;
                        device.modelData.connect();
                    }
                }
            }
        }
    }
}
