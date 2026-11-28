pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

Singleton {
    id: root

    readonly property var players: Mpris.players.values
    readonly property MprisPlayer player: players.find(p => p.isPlaying) ?? players[0] ?? null
    readonly property bool active: player !== null && player.trackTitle !== ""

    IpcHandler {
        target: "media"

        function playPause(): void {
            root.player?.togglePlaying();
        }

        function next(): void {
            root.player?.next();
        }

        function previous(): void {
            root.player?.previous();
        }
    }
}
