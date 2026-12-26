pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Bluetooth pairing. BlueZ asks an agent to show or compare a code, which
// Quickshell cannot be itself, so a helper passes the questions on.
Singleton {
    id: root

    // The open question: its kind ("type", "compare" or "allow"), the
    // device's name and the code. Null when there is none.
    property var request: null

    function answer(accepted) {
        agent.write(accepted ? "yes\n" : "no\n");
    }

    Process {
        id: agent

        running: Config.bluetoothAgent !== ""
        command: [Config.bluetoothAgent]
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                const request = JSON.parse(line);
                root.request = request.kind ? request : null;
            }
        }
        onExited: {
            root.request = null;
            respawn.restart();
        }
    }

    // It exits when BlueZ restarts, and registers again with the new one.
    Timer {
        id: respawn

        interval: 5000
        onTriggered: agent.running = true
    }
}
