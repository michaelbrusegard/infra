pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Polkit

Singleton {
    id: root

    property bool keepAwake: false

    readonly property alias polkit: agent

    PolkitAgent {
        id: agent
    }

    IpcHandler {
        target: "session"

        function toggleKeepAwake(): void {
            root.keepAwake = !root.keepAwake;
        }
    }
}
