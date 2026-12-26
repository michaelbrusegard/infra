import QtQuick
import qs

// Nearby devices: what they offer, what is on its way and what to send. An
// offer opens the card without taking the keyboard, since anyone on the
// network can make one while something else is being typed.
BarItem {
    id: root

    readonly property var request: Share.request
    readonly property bool asking: request !== null
    readonly property var transfer: Share.incoming ?? Share.outgoing
    property var chosen: null

    function deviceGlyph(type) {
        if (type === "mobile")
            return 0xF011C;
        if (type === "web")
            return 0xF059F;
        if (type === "server" || type === "headless")
            return 0xF048B;
        return 0xF0379;
    }

    function pick(device) {
        if (Share.outbox !== null) {
            Share.send(device, Share.outbox);
            Share.outbox = null;
        } else {
            root.chosen = root.chosen?.fingerprint === device.fingerprint ? null : device;
        }
    }

    component Transfer: Column {
        id: transfer

        property var info: null
        property string text

        signal cancelled

        width: parent.width
        spacing: 6
        visible: info !== null

        Label {
            width: parent.width
            leftPadding: 10
            rightPadding: 10
            font.weight: Font.DemiBold
            text: transfer.text
        }

        Meter {
            x: 10
            width: parent.width - 20
            visible: !(transfer.info?.waiting ?? false)
            tint: Theme.accent
            value: transfer.info?.total > 0 ? transfer.info.bytes / transfer.info.total : 0
        }

        ListRow {
            width: parent.width
            glyph: 0xF0156
            text: "Cancel"
            detail: transfer.info?.total > 0 ? Share.size(transfer.info.bytes) + " / " + Share.size(transfer.info.total) : ""
            onClicked: transfer.cancelled()
        }
    }

    name: "share"
    shown: Share.available
    demanding: island.bar.focused && asking && !Notifs.dnd
    viewWidth: 340

    onCurrentChanged: {
        Share.viewers += current ? 1 : -1;
        if (!current) {
            root.chosen = null;
            Share.outbox = null;
            Share.locked = null;
        }
    }
    Component.onDestruction: if (current)
        Share.viewers -= 1

    onRequestChanged: if (request !== null && island.bar.focused && (Notifs.dnd || Wm.coversBar(island.bar.modelData)))
        Share.announce()

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        color: root.asking || root.transfer ? Theme.accent : Share.ready ? Theme.subtext : Theme.muted
        code: 0xF0497
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.transfer?.total > 0
        font.features: {
            "tnum": 1
        }
        text: visible ? Math.floor(100 * root.transfer.bytes / root.transfer.total) + "%" : ""
    }

    view: Column {
        id: card

        // Kept while the card fades out after the answer.
        property var last: null

        spacing: 10

        Binding on last {
            when: root.asking
            value: root.request
            restoreMode: Binding.RestoreNone
        }

        Column {
            width: parent.width
            spacing: 10
            visible: root.asking

            Label {
                width: parent.width
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
                maximumLineCount: 2
                text: card.last ? Share.title(card.last) : ""
            }

            Label {
                width: parent.width
                color: Theme.subtext
                font.pixelSize: 12
                wrapMode: Text.Wrap
                maximumLineCount: 4
                text: card.last ? Share.summary(card.last) : ""
            }

            Row {
                width: parent.width
                spacing: 8

                Choice {
                    focus: true
                    text: "Decline"
                    onClicked: Share.answer(false)
                }

                Choice {
                    strong: true
                    text: Share.textOf(card.last) !== "" ? "Copy" : "Accept"
                    onClicked: Share.answer(true)
                }
            }
        }

        Column {
            width: parent.width
            spacing: 2
            visible: !root.asking

            Switch {
                width: parent.width
                glyph: 0xF0497
                text: "Nearby sharing"
                detail: !Share.enabled ? "Off" : Share.blocked ? "LocalSend is open" : Share.ready ? "As " + Config.host : "No network"
                checked: Share.enabled
                onToggled: Share.toggle()
            }

            Transfer {
                info: Share.incoming
                text: "Receiving from " + (info?.peer ?? "")
                onCancelled: Share.cancelIncoming()
            }

            Transfer {
                info: Share.outgoing
                text: (info?.waiting ? "Waiting for " : "Sending to ") + (info?.peer ?? "")
                onCancelled: Share.cancelOutgoing()
            }

            SecretField {
                width: parent.width
                visible: Share.locked !== null
                prompt: (Share.locked?.tried ? "Wrong PIN, try again for " : "PIN for ") + (Share.locked?.device.alias ?? "")
                onSubmitted: secret => Share.send(Share.locked.device, Share.locked.content, secret)
                onCancelled: Share.locked = null
            }

            Column {
                width: parent.width
                spacing: 2
                visible: Share.ready && Share.outgoing === null && Share.locked === null

                Heading {
                    text: Share.outbox !== null ? "send " + Share.count(Share.outbox.paths.length) + " to" : "send to"
                }

                Repeater {
                    model: Share.devices.slice().sort((a, b) => a.alias.localeCompare(b.alias)).slice(0, 8)

                    ListRow {
                        required property var modelData

                        width: parent.width
                        glyph: root.deviceGlyph(modelData.deviceType)
                        text: modelData.alias
                        detail: modelData.deviceModel ?? ""
                        selected: root.chosen?.fingerprint === modelData.fingerprint
                        onClicked: root.pick(modelData)
                    }
                }

                Label {
                    width: parent.width
                    leftPadding: 10
                    topPadding: 4
                    bottomPadding: 6
                    visible: Share.devices.length === 0
                    color: Theme.muted
                    font.pixelSize: 12
                    text: "Open LocalSend on the other device"
                }

                Row {
                    x: 10
                    topPadding: 6
                    spacing: 8
                    visible: root.chosen !== null

                    Chip {
                        glyph: 0xF0214
                        text: "Choose files"
                        onToggled: {
                            Share.pickFiles(root.chosen);
                            root.island.dismiss();
                        }
                    }

                    Chip {
                        glyph: 0xF0147
                        text: "Send clipboard"
                        onToggled: {
                            Share.sendClipboard(root.chosen);
                            root.chosen = null;
                        }
                    }
                }
            }
        }
    }
}
