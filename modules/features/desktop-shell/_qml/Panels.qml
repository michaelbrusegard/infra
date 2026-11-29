pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Which dropdown is open, and on which screen. One at a time.
Singleton {
    id: root

    property string name: ""
    property string screen: ""

    function toggle(name, screen) {
        if (root.name === name && root.screen === screen) {
            root.close();
            return;
        }
        root.screen = screen;
        root.name = name;
    }

    function close() {
        root.name = "";
    }

    IpcHandler {
        target: "panels"

        function toggle(name: string): void {
            root.toggle(name, Hyprland.focusedMonitor?.name ?? "");
        }

        function close(): void {
            root.close();
        }
    }
}
