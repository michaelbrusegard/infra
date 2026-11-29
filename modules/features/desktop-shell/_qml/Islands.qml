pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Reaches the bar items by name: services poke an item to show a change, and
// keys open one.
Singleton {
    id: root

    signal requested(string name, bool toggle)
    signal closeRequested
    signal poked(string name)
    signal flashed(string name, string kind)

    function poke(name) {
        root.poked(name);
    }

    function flash(name, kind) {
        root.flashed(name, kind);
    }

    IpcHandler {
        target: "bar"

        function toggle(name: string): void {
            root.requested(name, true);
        }

        function open(name: string): void {
            root.requested(name, false);
        }

        function close(): void {
            root.closeRequested();
        }
    }
}
