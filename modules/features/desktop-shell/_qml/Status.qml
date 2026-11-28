import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.SystemTray
import Quickshell.Services.UPower

Row {
    id: root

    required property var bar

    signal dateClicked

    readonly property var wifi: Networking.devices.values.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property var wired: Networking.devices.values.find(d => d.type === DeviceType.Wired && d.connected) ?? null
    readonly property var network: wifi?.networks.values.find(n => n.connected) ?? null
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool bluetoothConnected: adapter?.devices.values.some(d => d.connected) ?? false
    readonly property var battery: UPower.displayDevice

    anchors.verticalCenter: parent?.verticalCenter
    spacing: 11

    component Glyph: Text {
        anchors.verticalCenter: parent?.verticalCenter
        color: Theme.text
        font.family: Theme.iconFont
        font.pixelSize: 14
    }

    component Meter: Row {
        property int glyph
        property string value
        property color tint: Theme.text

        anchors.verticalCenter: parent?.verticalCenter
        spacing: 4

        Text {
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.subtext
            font.family: Theme.iconFont
            font.pixelSize: 13
            text: Theme.glyph(parent.glyph)
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(implicitWidth, 26)
            color: parent.tint
            font.family: Theme.font
            font.pixelSize: 12
            font.weight: Font.Medium
            font.features: {
                "tnum": 1
            }
            text: parent.value
        }
    }

    Row {
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8

        Meter {
            glyph: 0xF061A
            value: Math.round(SysInfo.cpu * 100) + "%"
            tint: SysInfo.cpu >= 0.9 ? Theme.yellow : Theme.text
        }

        Meter {
            glyph: 0xF035B
            value: Math.round(SysInfo.memory * 100) + "%"
            tint: SysInfo.memory >= 0.9 ? Theme.yellow : Theme.text
        }

        Meter {
            visible: SysInfo.temperature >= 75
            glyph: 0xF050F
            value: Math.round(SysInfo.temperature) + "°"
            tint: SysInfo.temperature >= 85 ? Theme.red : Theme.yellow
        }
    }

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: 1
        height: 12
        color: Qt.rgba(1, 1, 1, 0.14)
    }

    Row {
        anchors.verticalCenter: parent.verticalCenter
        spacing: 10

        Repeater {
            model: SystemTray.items.values

            Image {
                id: trayIcon

                required property SystemTrayItem modelData

                anchors.verticalCenter: parent.verticalCenter
                width: 14
                height: 14
                sourceSize.width: 28
                sourceSize.height: 28
                source: modelData.icon

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: mouse => {
                        const item = trayIcon.modelData;
                        if (mouse.button === Qt.LeftButton && !item.onlyMenu) {
                            item.activate();
                        } else if (item.hasMenu) {
                            const point = trayIcon.mapToItem(null, 0, trayIcon.height);
                            item.display(root.bar, point.x, point.y + 8);
                        }
                    }
                }
            }
        }
    }

    Glyph {
        visible: Session.keepAwake
        text: Theme.glyph(0xF0176)
    }

    Glyph {
        visible: Notifs.dnd
        color: Theme.subtext
        text: Theme.glyph(0xF009B)
    }

    Glyph {
        text: {
            if (root.wired)
                return Theme.glyph(0xF0200);
            if (!root.network)
                return Theme.glyph(0xF05AA);
            const strength = root.network.signalStrength;
            if (strength > 0.75)
                return Theme.glyph(0xF0928);
            if (strength > 0.5)
                return Theme.glyph(0xF0925);
            if (strength > 0.25)
                return Theme.glyph(0xF0922);
            return Theme.glyph(0xF091F);
        }
        color: root.wired || root.network ? Theme.text : Theme.muted
    }

    Glyph {
        visible: root.adapter?.enabled ?? false
        text: Theme.glyph(root.bluetoothConnected ? 0xF00B1 : 0xF00AF)
        color: root.bluetoothConnected ? Theme.text : Theme.subtext
    }

    Glyph {
        text: {
            if (Audio.muted)
                return Theme.glyph(0xF0581);
            if (Audio.volume > 0.66)
                return Theme.glyph(0xF057E);
            if (Audio.volume > 0.33)
                return Theme.glyph(0xF0580);
            return Theme.glyph(0xF057F);
        }

        MouseArea {
            anchors.fill: parent
            anchors.margins: -4
            acceptedButtons: Qt.NoButton
            onWheel: wheel => Audio.step(wheel.angleDelta.y > 0 ? 0.03 : -0.03)
        }
    }

    Row {
        anchors.verticalCenter: parent.verticalCenter
        spacing: 4
        visible: root.battery?.isLaptopBattery ?? false

        Glyph {
            readonly property real level: root.battery?.percentage ?? 0
            readonly property bool charging: root.battery?.state === UPowerDeviceState.Charging || root.battery?.state === UPowerDeviceState.FullyCharged

            text: charging ? Theme.glyph(0xF0084) : Theme.glyph(level >= 0.95 ? 0xF0079 : 0xF007A + Math.max(0, Math.min(8, Math.floor(level * 10) - 1)))
            color: !charging && level <= 0.15 ? Theme.red : Theme.text
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.subtext
            font.family: Theme.font
            font.pixelSize: 12
            font.features: {
                "tnum": 1
            }
            text: Math.round((root.battery?.percentage ?? 0) * 100) + "%"
        }
    }

    Row {
        anchors.verticalCenter: parent.verticalCenter
        spacing: 5
        visible: Weather.ready

        Glyph {
            text: Theme.glyph(Weather.glyph)
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 12
            font.weight: Font.Medium
            font.features: {
                "tnum": 1
            }
            text: Weather.temperature + "°"
        }
    }

    Row {
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 6
            height: 6
            radius: 3
            color: Theme.accent
            visible: Notifs.unseen > 0
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 12
            font.weight: Font.Medium
            text: Qt.formatDateTime(clock.date, "ddd d MMM")

            MouseArea {
                anchors.fill: parent
                anchors.margins: -6
                cursorShape: Qt.PointingHandCursor
                onClicked: root.dateClicked()
            }
        }
    }

    SystemClock {
        id: clock

        precision: SystemClock.Minutes
    }
}
