import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import qs

// The output level, which a volume key or a scroll over the icon shows at
// once. Opens into the outputs, the microphone and a level for each app that
// is playing or recording.
BarItem {
    id: root

    readonly property var sinks: Pipewire.nodes.values.filter(n => n.audio && n.isSink && !n.isStream)
    readonly property var sources: Pipewire.nodes.values.filter(n => n.audio && !n.isSink && !n.isStream)
    readonly property var streams: Pipewire.nodes.values.filter(n => n.audio && n.isStream && n.properties["stream.monitor"] !== "true")

    function label(node) {
        return node ? node.description || node.nickname || node.name : "";
    }

    function appName(node) {
        const p = node.properties;
        return p["application.name"] || node.description || node.name;
    }

    function appIcon(node) {
        const p = node.properties;
        if (p["application.icon-name"])
            return Quickshell.iconPath(p["application.icon-name"], true);
        DesktopEntries.applications.values;
        const entry = DesktopEntries.heuristicLookup(p["application.process.binary"] || appName(node));
        return entry ? Quickshell.iconPath(entry.icon, true) : "";
    }

    function level(node) {
        const v = node.audio?.volume ?? 0;
        return isNaN(v) ? 0 : v;
    }

    function outputGlyph(muted, volume) {
        if (muted)
            return 0xF0581;
        if (volume > 0.66)
            return 0xF057E;
        if (volume > 0.33)
            return 0xF0580;
        return 0xF057F;
    }

    name: "sound"
    shown: Audio.sink !== null
    viewWidth: 600

    onScrolled: steps => Audio.step(steps * 0.03)

    PwObjectTracker {
        objects: root.current ? root.streams.concat(root.sources) : []
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        color: Audio.muted ? Theme.muted : Theme.text
        code: root.outputGlyph(Audio.muted, Audio.volume)
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        visible: Audio.micMuted
        color: Theme.muted
        font.pixelSize: 13
        code: 0xF036D
    }

    flash: FlashLevel {
        glyph: root.flashKind === "mic" ? (Audio.micMuted ? 0xF036D : 0xF036C) : root.outputGlyph(Audio.muted, Audio.volume)
        level: root.flashKind === "mic" ? -1 : Audio.muted ? 0 : Audio.volume
        label: "Microphone"
        value: root.flashKind === "mic" ? (Audio.micMuted ? "Off" : "On") : Audio.muted ? "Muted" : Math.round(Audio.volume * 100) + "%"
        off: root.flashKind === "mic" ? Audio.micMuted : Audio.muted
    }

    view: Row {
        spacing: 24

        Column {
            width: (parent.width - 24) / 2
            spacing: 2

            Heading {
                text: "output"
            }

            VolumeRow {
                width: parent.width
                bottomPadding: 4
                glyph: root.outputGlyph(Audio.muted, Audio.volume)
                label: root.label(Audio.sink)
                level: Audio.volume
                muted: Audio.muted
                onMoved: level => Audio.setVolume(level)
                onToggled: Audio.toggleMute()
            }

            Repeater {
                model: root.sinks

                ListRow {
                    required property var modelData

                    readonly property string kind: modelData.description.toLowerCase()

                    width: parent.width
                    glyph: kind.includes("hdmi") ? 0xF0379 : kind.includes("head") ? 0xF02CB : 0xF04C3
                    text: root.label(modelData)
                    selected: Pipewire.defaultAudioSink === modelData
                    onClicked: Pipewire.preferredDefaultAudioSink = modelData
                }
            }
        }

        Column {
            width: (parent.width - 24) / 2
            spacing: 2

            Heading {
                visible: Audio.source !== null
                text: "microphone"
            }

            VolumeRow {
                width: parent.width
                visible: Audio.source !== null
                bottomPadding: 4
                glyph: Audio.micMuted ? 0xF036D : 0xF036C
                label: root.label(Audio.source)
                level: Audio.micVolume
                muted: Audio.micMuted
                onMoved: level => Audio.setMicVolume(level)
                onToggled: Audio.toggleMicMute()
            }

            Repeater {
                model: root.sources.length > 1 ? root.sources : []

                ListRow {
                    required property var modelData

                    width: parent.width
                    glyph: 0xF036C
                    text: root.label(modelData)
                    selected: Pipewire.defaultAudioSource === modelData
                    onClicked: Pipewire.preferredDefaultAudioSource = modelData
                }
            }

            Heading {
                visible: root.streams.length > 0
                text: "apps"
            }

            Repeater {
                model: ScriptModel {
                    values: root.streams
                }

                Item {
                    id: stream

                    required property var modelData
                    property bool born: false

                    width: parent.width
                    height: born ? row.implicitHeight + 8 : 0
                    opacity: born ? 1 : 0
                    clip: true
                    Component.onCompleted: born = true

                    Behavior on height {
                        Spring {
                            calm: true
                        }
                    }

                    Behavior on opacity {
                        Fade {}
                    }

                    VolumeRow {
                        id: row

                        y: 4
                        width: parent.width
                        icon: root.appIcon(stream.modelData)
                        glyph: stream.modelData.isSink ? 0xF075A : 0xF036C
                        label: root.appName(stream.modelData) + (stream.modelData.isSink ? "" : " (recording)")
                        detail: stream.modelData.properties["media.name"] ?? ""
                        level: root.level(stream.modelData)
                        muted: stream.modelData.audio?.muted ?? false
                        onMoved: level => {
                            stream.modelData.audio.muted = false;
                            stream.modelData.audio.volume = level;
                        }
                        onToggled: stream.modelData.audio.muted = !stream.modelData.audio.muted
                    }
                }
            }
        }
    }
}
