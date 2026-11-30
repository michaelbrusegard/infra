import QtQuick
import Quickshell.Services.UPower
import qs

// The battery, the power profile and the modes that hold the machine awake
// or tune it for games.
BarItem {
    id: root

    readonly property var battery: UPower.displayDevice
    readonly property bool laptop: battery?.isLaptopBattery ?? false
    // Charging stops at the limit, so the limit reads as full.
    readonly property real level: Battery.level
    readonly property bool charging: Battery.plugged
    readonly property var profiles: [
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
    readonly property var profile: profiles.find(p => p.profile === PowerProfiles.profile) ?? profiles[1]
    // The ones with a `confirm` undo the session, so they take a second
    // click within three seconds.
    readonly property var actions: [
        {
            glyph: 0xF033E,
            label: "Lock",
            act: () => Session.lock()
        },
        {
            glyph: 0xF04B2,
            label: "Sleep",
            act: () => Session.sleep()
        },
        {
            glyph: 0xF0709,
            label: "Restart",
            confirm: "Click again to restart",
            act: () => Session.restart()
        },
        {
            glyph: 0xF0425,
            label: "Shut down",
            confirm: "Click again to shut down",
            act: () => Session.shutDown()
        },
        {
            glyph: 0xF0343,
            label: "Log out",
            confirm: "Click again to log out",
            act: () => Session.logOut()
        }
    ]
    property string armed: ""
    property string hovered: ""

    function press(action) {
        if (action.confirm && root.armed !== action.label) {
            root.armed = action.label;
            disarm.restart();
            return;
        }
        root.armed = "";
        Islands.closeRequested();
        action.act();
    }

    function duration(seconds) {
        const minutes = Math.round(seconds / 60);
        const h = Math.floor(minutes / 60);
        return h > 0 ? h + " h " + (minutes % 60) + " min" : minutes + " min";
    }

    onCurrentChanged: if (!current)
        root.armed = ""

    flashWidth: 150
    name: "power"
    viewWidth: 300

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        visible: Session.gaming
        color: Theme.accent
        code: 0xF0297
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        visible: Session.keepAwake
        color: Theme.accent
        code: 0xF0176
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        visible: !root.laptop
        color: Theme.subtext
        code: root.profile.glyph
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.laptop
        color: !root.charging && root.level <= 0.15 ? Theme.red : Theme.text
        code: root.charging ? 0xF0084 : root.level >= 0.95 ? 0xF0079 : 0xF007A + Math.max(0, Math.min(8, Math.floor(root.level * 10) - 1))
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.laptop
        color: Theme.subtext
        font.pixelSize: 12
        font.features: {
            "tnum": 1
        }
        text: Math.round(root.level * 100) + "%"
    }

    flash: FlashLevel {
        glyph: root.flashKind === "gaming" ? 0xF0297 : 0xF0176
        label: root.flashKind === "gaming" ? "Gaming mode" : "Keep awake"
        value: (root.flashKind === "gaming" ? Session.gaming : Session.keepAwake) ? "On" : "Off"
        off: !(root.flashKind === "gaming" ? Session.gaming : Session.keepAwake)
    }

    Timer {
        id: disarm

        interval: 3000
        onTriggered: root.armed = ""
    }

    view: Column {
        spacing: 14

        Column {
            width: parent.width
            spacing: 4

            Row {
                visible: root.laptop
                leftPadding: 4
                spacing: 10

                Label {
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                    font.features: {
                        "tnum": 1
                    }
                    text: Math.round(root.level * 100) + "%"
                }

                Label {
                    anchors.baseline: parent.children[0].baseline
                    color: Theme.subtext
                    font.pixelSize: 12
                    text: {
                        const b = root.battery;
                        if (!b)
                            return "";
                        if (b.state === UPowerDeviceState.Charging)
                            return Battery.timeToFull > 0 ? root.duration(Battery.timeToFull) + " until full" : "Charging";
                        if (Battery.plugged)
                            return "Charged";
                        return b.timeToEmpty > 0 ? root.duration(b.timeToEmpty) + " left" : "On battery";
                    }
                }
            }

            Label {
                leftPadding: 4
                color: Theme.subtext
                font.pixelSize: 12
                text: Theme.glyph(root.profile.glyph) + "  " + root.profile.label + (Session.keepAwake ? "  ·  keeping awake" : "") + (Session.gaming ? "  ·  gaming mode" : "")
            }
        }

        Column {
            width: parent.width
            spacing: 8

            Rectangle {
                width: parent.width
                height: 36
                radius: 18
                color: Theme.track

                Rectangle {
                    readonly property int index: Math.max(0, segments.visibleProfiles.indexOf(root.profile))

                    x: 3 + index * (parent.width - 6) / segments.visibleProfiles.length
                    y: 3
                    width: (parent.width - 6) / segments.visibleProfiles.length
                    height: parent.height - 6
                    radius: height / 2
                    color: Theme.text

                    Behavior on x {
                        Spring {}
                    }
                }

                Row {
                    id: segments

                    readonly property var visibleProfiles: root.profiles.filter(p => p.profile !== PowerProfile.Performance || PowerProfiles.hasPerformanceProfile)

                    anchors.fill: parent
                    anchors.margins: 3

                    Repeater {
                        model: segments.visibleProfiles

                        Rectangle {
                            id: segment

                            required property var modelData
                            readonly property bool current: PowerProfiles.profile === modelData.profile

                            width: segments.width / segments.visibleProfiles.length
                            height: segments.height
                            radius: height / 2
                            color: "transparent"
                            border.width: activeFocus ? 1 : 0
                            border.color: Theme.focusRing
                            activeFocusOnTab: true
                            Keys.onSpacePressed: PowerProfiles.profile = modelData.profile
                            Keys.onReturnPressed: PowerProfiles.profile = modelData.profile

                            Row {
                                anchors.centerIn: parent
                                spacing: 6

                                Glyph {
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: segment.current ? Theme.black : Theme.subtext
                                    font.pixelSize: 13
                                    code: segment.modelData.glyph

                                    Behavior on color {
                                        ColorAnimation {
                                            duration: Theme.fast
                                        }
                                    }
                                }

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: segment.current ? Theme.black : Theme.subtext
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                    text: segment.modelData.label

                                    Behavior on color {
                                        ColorAnimation {
                                            duration: Theme.fast
                                        }
                                    }
                                }
                            }

                            HoverHandler {
                                cursorShape: Qt.PointingHandCursor
                            }

                            TapHandler {
                                onTapped: PowerProfiles.profile = segment.modelData.profile
                            }
                        }
                    }
                }
            }

            Switch {
                width: parent.width
                glyph: 0xF0176
                text: "Keep awake"
                detail: Session.keepAwake ? "No lock or sleep" : ""
                checked: Session.keepAwake
                onToggled: Session.keepAwake = !Session.keepAwake
            }
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.line
        }

        Column {
            width: parent.width
            spacing: 8

            Row {
                id: actions

                readonly property int size: 40

                width: parent.width
                spacing: (width - root.actions.length * size) / (root.actions.length - 1)

                Repeater {
                    model: root.actions

                    Rectangle {
                        id: action

                        required property var modelData
                        readonly property bool armed: root.armed === modelData.label

                        width: actions.size
                        height: actions.size
                        radius: actions.size / 2
                        color: armed ? Qt.alpha(Theme.red, 0.25) : actionHover.hovered || activeFocus ? Theme.hover : Theme.track
                        border.width: activeFocus ? 1 : 0
                        border.color: Theme.focusRing
                        scale: actionTap.pressed ? 0.92 : 1
                        activeFocusOnTab: true
                        // A held key repeats, which would arm and then confirm.
                        Keys.onSpacePressed: event => {
                            if (!event.isAutoRepeat)
                                root.press(modelData);
                        }
                        Keys.onReturnPressed: event => {
                            if (!event.isAutoRepeat)
                                root.press(modelData);
                        }
                        onActiveFocusChanged: if (activeFocus)
                            root.hovered = modelData.label

                        Behavior on color {
                            ColorAnimation {
                                duration: Theme.fast
                            }
                        }

                        Behavior on scale {
                            Spring {
                                quick: true
                            }
                        }

                        Glyph {
                            anchors.centerIn: parent
                            color: action.armed ? Theme.red : Theme.text
                            font.pixelSize: 17
                            code: action.modelData.glyph

                            Behavior on color {
                                ColorAnimation {
                                    duration: Theme.fast
                                }
                            }
                        }

                        HoverHandler {
                            id: actionHover

                            cursorShape: Qt.PointingHandCursor
                            onHoveredChanged: if (hovered)
                                root.hovered = action.modelData.label
                            else if (root.hovered === action.modelData.label)
                                root.hovered = ""
                        }

                        TapHandler {
                            id: actionTap

                            onTapped: root.press(action.modelData)
                        }
                    }
                }
            }

            Label {
                readonly property var shown: root.actions.find(a => a.label === (root.armed || root.hovered))

                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                color: root.armed !== "" ? Theme.red : Theme.subtext
                font.pixelSize: 12
                opacity: shown ? 1 : 0
                text: shown ? (root.armed !== "" ? shown.confirm : shown.label) : text

                Behavior on opacity {
                    Fade {}
                }

                Behavior on color {
                    ColorAnimation {
                        duration: Theme.fast
                    }
                }
            }
        }
    }
}
