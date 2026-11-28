pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Singleton {
    id: root

    readonly property PwNode sink: Pipewire.defaultAudioSink
    readonly property PwNode source: Pipewire.defaultAudioSource
    readonly property real volume: sink?.audio?.volume ?? 0
    readonly property bool muted: sink?.audio?.muted ?? false
    readonly property bool micMuted: source?.audio?.muted ?? false

    function step(delta) {
        if (!sink?.audio)
            return;
        sink.audio.muted = false;
        sink.audio.volume = Math.max(0, Math.min(1, sink.audio.volume + delta));
        Osd.show("volume");
    }

    function setVolume(level) {
        if (!sink?.audio)
            return;
        sink.audio.muted = false;
        sink.audio.volume = Math.max(0, Math.min(1, level));
    }

    function toggleMute() {
        if (!sink?.audio)
            return;
        sink.audio.muted = !sink.audio.muted;
        Osd.show("volume");
    }

    function toggleMicMute() {
        if (!source?.audio)
            return;
        source.audio.muted = !source.audio.muted;
        Osd.show("mic");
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
