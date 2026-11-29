pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

// Volume changes show at once: the bar reads the level asked for until
// PipeWire has had a moment to report it back.
Singleton {
    id: root

    readonly property PwNode sink: Pipewire.defaultAudioSink
    readonly property PwNode source: Pipewire.defaultAudioSource
    readonly property real reported: {
        const v = sink?.audio?.volume ?? 0;
        return isNaN(v) ? 0 : v;
    }
    readonly property bool reportedMuted: sink?.audio?.muted ?? false
    readonly property bool micMuted: source?.audio?.muted ?? false
    readonly property real micVolume: {
        const v = source?.audio?.volume ?? 0;
        return isNaN(v) ? 0 : v;
    }

    property real asked: -1
    property int askedMuted: -1

    readonly property real volume: asked >= 0 ? asked : reported
    readonly property bool muted: askedMuted >= 0 ? askedMuted === 1 : reportedMuted

    function setVolume(level) {
        if (!sink?.audio)
            return;
        root.asked = Math.max(0, Math.min(1, Math.round(level * 100) / 100));
        root.askedMuted = 0;
        sink.audio.muted = false;
        sink.audio.volume = root.asked;
        settle.restart();
    }

    function step(delta) {
        root.setVolume(root.volume + delta);
        Islands.flash("sound", "volume");
    }

    function toggleMute() {
        if (!sink?.audio)
            return;
        root.askedMuted = root.muted ? 0 : 1;
        sink.audio.muted = root.askedMuted === 1;
        settle.restart();
        Islands.flash("sound", "volume");
    }

    function setMicVolume(level) {
        if (!source?.audio)
            return;
        source.audio.muted = false;
        source.audio.volume = Math.max(0, Math.min(1, level));
    }

    function toggleMicMute() {
        if (!source?.audio)
            return;
        source.audio.muted = !source.audio.muted;
        Islands.flash("sound", "mic");
    }

    Timer {
        id: settle

        interval: 600
        onTriggered: {
            root.asked = -1;
            root.askedMuted = -1;
        }
    }

    PwObjectTracker {
        objects: [root.sink, root.source]
    }

    IpcHandler {
        target: "audio"

        function up(): void {
            root.step(0.03);
        }

        function down(): void {
            root.step(-0.03);
        }

        function mute(): void {
            root.toggleMute();
        }

        function micmute(): void {
            root.toggleMicMute();
        }
    }
}
