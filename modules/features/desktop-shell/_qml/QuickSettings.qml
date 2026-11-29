import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower

Column {
    id: root

    property bool open: false
    property string section: ""
    property var askPassword: null

    readonly property var wifi: Networking.devices.values.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property var network: wifi?.networks.values.find(n => n.connected) ?? null
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property var linked: adapter?.devices.values.filter(d => d.connected) ?? []
    readonly property var sinks: Pipewire.nodes.values.filter(n => n.audio && n.isSink && !n.isStream)
    readonly property var sources: Pipewire.nodes.values.filter(n => n.audio && !n.isSink && !n.isStream)

    function strength(level) {
        if (level > 0.75)
            return 0xF0928;
        if (level > 0.5)
            return 0xF0925;
        if (level > 0.25)
            return 0xF0922;
        return 0xF091F;
    }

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

    readonly property bool searching: open && section === "bluetooth"

    function toggleSection(name) {
        root.section = root.section === name ? "" : name;
        root.askPassword = null;
    }

    // BlueZ may report discovery only after the panel has closed, so stop it
    // whenever it is running without the panel wanting it.
    function reconcileDiscovery() {
        if (root.adapter?.enabled && root.adapter.discovering !== root.searching)
            root.adapter.discovering = root.searching;
    }

    onOpenChanged: {
        if (open) {
            wifiTile.forceActiveFocus();
            return;
        }
        root.section = "";
        root.askPassword = null;
    }
    onSearchingChanged: reconcileDiscovery()
    onAskPasswordChanged: if (askPassword === null) {
        psk.text = "";
        wifiTile.forceActiveFocus();
    }

    width: 372
    spacing: 12

    Binding {
        target: root.wifi
        property: "scannerEnabled"
        value: root.open && root.section === "wifi"
        when: root.wifi !== null
    }

    Connections {
        target: root.adapter

        function onDiscoveringChanged() {
            root.reconcileDiscovery();
        }
    }

    component Heading: Text {
        color: Theme.muted
        font.family: Theme.mono
        font.pixelSize: 10
        leftPadding: 10
        topPadding: 4
    }

    Grid {
        columns: 2
        columnSpacing: 10
        rowSpacing: 10

        Toggle {
            id: wifiTile

            width: (root.width - 10) / 2
            glyph: !Networking.wifiEnabled ? 0xF05AA : root.network ? root.strength(root.network.signalStrength) : 0xF092F
            title: "Wi-Fi"
            detail: !Networking.wifiEnabled ? "Off" : root.network?.name ?? "Not connected"
            active: Networking.wifiEnabled
            expandable: root.wifi !== null
            expanded: root.section === "wifi"
            onToggled: Networking.wifiEnabled = !Networking.wifiEnabled
            onExpand: root.toggleSection("wifi")
        }

        Toggle {
            width: (root.width - 10) / 2
            glyph: root.linked.length > 0 ? 0xF00B1 : root.adapter?.enabled ? 0xF00AF : 0xF00B2
            title: "Bluetooth"
            detail: !root.adapter?.enabled ? "Off" : root.linked.length === 0 ? "On" : root.linked[0].name + (root.linked.length > 1 ? " +" + (root.linked.length - 1) : "")
            active: root.adapter?.enabled ?? false
            expandable: root.adapter !== null
            expanded: root.section === "bluetooth"
            onToggled: if (root.adapter)
                root.adapter.enabled = !root.adapter.enabled
            onExpand: root.toggleSection("bluetooth")
        }

        Toggle {
            width: (root.width - 10) / 2
            glyph: Notifs.dnd ? 0xF009B : 0xF009A
            title: "Do not disturb"
            detail: Notifs.dnd ? "On" : "Off"
            active: Notifs.dnd
            onToggled: Notifs.dnd = !Notifs.dnd
        }

        Toggle {
            width: (root.width - 10) / 2
            glyph: 0xF0176
            title: "Keep awake"
            detail: Session.keepAwake ? "On" : "Off"
            active: Session.keepAwake
            onToggled: Session.keepAwake = !Session.keepAwake
        }
    }

    Row {
        width: root.width
        spacing: 8

        Slider {
            width: parent.width - soundMore.width - parent.spacing
            anchors.verticalCenter: parent.verticalCenter
            glyph: Audio.muted ? 0xF0581 : 0xF057E
            value: Audio.muted ? 0 : Audio.volume
            onMoved: level => Audio.setVolume(level)
        }

        Rectangle {
            id: soundMore

            anchors.verticalCenter: parent.verticalCenter
            width: 32
            height: 32
            radius: 16
            color: root.section === "sound" || soundHover.hovered ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(1, 1, 1, 0.06)
            border.width: activeFocus ? 1 : 0
            border.color: Theme.focusRing

            activeFocusOnTab: true
            Keys.onSpacePressed: root.toggleSection("sound")
            Keys.onReturnPressed: root.toggleSection("sound")

            Text {
                anchors.centerIn: parent
                color: Theme.subtext
                font.family: Theme.iconFont
                font.pixelSize: 15
                rotation: root.section === "sound" ? 90 : 0
                text: Theme.glyph(0xF0142)

                Behavior on rotation {
                    NumberAnimation {
                        duration: Theme.fast
                    }
                }
            }

            HoverHandler {
                id: soundHover

                cursorShape: Qt.PointingHandCursor
            }

            TapHandler {
                onTapped: root.toggleSection("sound")
            }
        }
    }

    Slider {
        width: root.width - 40
        visible: Brightness.available
        glyph: 0xF00E0
        value: Brightness.value
        onMoved: level => Brightness.set(level)
    }

    Rectangle {
        width: root.width
        height: 36
        radius: 18
        color: Qt.rgba(1, 1, 1, 0.06)

        Row {
            anchors.fill: parent
            anchors.margins: 3

            Repeater {
                model: [
                    {
                        profile: PowerProfile.PowerSaver,
                        glyph: 0xF032A,
                        label: "Saver"
                    },
                    {
                        profile: PowerProfile.Balanced,
                        glyph: 0xF05D1,
                        label: "Balanced"
                    },
                    {
                        profile: PowerProfile.Performance,
                        glyph: 0xF0463,
                        label: "Performance"
                    }
                ]

                Rectangle {
                    id: segment

                    required property var modelData
                    readonly property bool current: PowerProfiles.profile === modelData.profile

                    width: parent.width / 3
                    height: parent.height
                    radius: height / 2
                    color: current ? Theme.text : "transparent"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.focusRing

                    activeFocusOnTab: visible
                    Keys.onSpacePressed: PowerProfiles.profile = segment.modelData.profile
                    Keys.onReturnPressed: PowerProfiles.profile = segment.modelData.profile
                    visible: modelData.profile !== PowerProfile.Performance || PowerProfiles.hasPerformanceProfile

                    Behavior on color {
                        ColorAnimation {
                            duration: Theme.fast
                        }
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            color: segment.current ? Theme.black : Theme.subtext
                            font.family: Theme.iconFont
                            font.pixelSize: 13
                            text: Theme.glyph(segment.modelData.glyph)
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            color: segment.current ? Theme.black : Theme.subtext
                            font.family: Theme.font
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            text: segment.modelData.label
                        }
                    }

                    TapHandler {
                        onTapped: PowerProfiles.profile = segment.modelData.profile
                    }
                }
            }
        }
    }

    Column {
        width: root.width
        spacing: 2
        visible: root.section === "wifi"

        Heading {
            text: "networks"
        }

        Repeater {
            model: (root.wifi?.networks.values ?? []).filter(n => n.name !== "").sort((a, b) => (b.connected - a.connected) || (b.signalStrength - a.signalStrength)).slice(0, 8)

            ListRow {
                required property var modelData

                width: root.width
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
                    else
                        root.askPassword = modelData;
                }
            }
        }

        Rectangle {
            width: root.width
            height: 40
            radius: 20
            visible: root.askPassword !== null
            color: Qt.rgba(1, 1, 1, 0.06)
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

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                visible: psk.text === ""
                color: Theme.muted
                font.family: Theme.font
                font.pixelSize: 13
                text: "Password for " + (root.askPassword?.name ?? "")
            }
        }
    }

    Column {
        width: root.width
        spacing: 2
        visible: root.section === "bluetooth"

        Heading {
            text: root.adapter?.discovering ? "devices · searching" : "devices"
        }

        Repeater {
            model: (root.adapter?.devices.values ?? []).filter(d => d.name !== "" && d.name !== d.address.replace(/:/g, "-")).sort((a, b) => (b.connected - a.connected) || (b.paired - a.paired)).slice(0, 8)

            ListRow {
                id: device

                required property var modelData

                width: root.width
                glyph: root.deviceGlyph(modelData.icon)
                text: modelData.name
                detail: modelData.connected ? (modelData.batteryAvailable ? Math.round(modelData.battery * 100) + "%" : "") : modelData.paired ? "" : "Pair"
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

    Column {
        width: root.width
        spacing: 2
        visible: root.section === "sound"

        Heading {
            text: "output"
        }

        Repeater {
            model: root.sinks

            ListRow {
                required property var modelData

                width: root.width
                glyph: modelData.description.toLowerCase().includes("hdmi") ? 0xF0379 : modelData.description.toLowerCase().includes("head") ? 0xF02CB : 0xF04C3
                text: modelData.description || modelData.nickname || modelData.name
                selected: Pipewire.defaultAudioSink === modelData
                onClicked: Pipewire.preferredDefaultAudioSink = modelData
            }
        }

        Heading {
            text: "input"
        }

        Repeater {
            model: root.sources

            ListRow {
                required property var modelData

                width: root.width
                glyph: 0xF036C
                text: modelData.description || modelData.nickname || modelData.name
                selected: Pipewire.defaultAudioSource === modelData
                onClicked: Pipewire.preferredDefaultAudioSource = modelData
            }
        }
    }
}
