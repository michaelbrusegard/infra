pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Steps move a target straight away and the write catches up, so holding a
// key never drops a step while brightnessctl is still running.
Singleton {
    id: root

    property real value: 0
    property bool available: false
    property bool pending: false

    function step(delta) {
        root.set(root.value + delta);
        Islands.flash("display", "brightness");
    }

    function set(level) {
        root.value = Math.max(0.01, Math.min(1, level));
        if (setter.running) {
            root.pending = true;
            return;
        }
        setter.command = [Config.brightnessctl, "--class=backlight", "set", Math.round(root.value * 100) + "%"];
        setter.running = true;
    }

    function refresh() {
        if (!setter.running && !reader.running)
            reader.running = true;
    }

    Process {
        id: reader

        running: true
        command: [Config.brightnessctl, "--class=backlight", "-m"]
        stdout: StdioCollector {
            onStreamFinished: {
                const fields = text.trim().split(",");
                if (fields.length < 4 || setter.running)
                    return;
                root.available = true;
                root.value = parseInt(fields[3]) / 100;
            }
        }
    }

    Process {
        id: setter

        onExited: if (root.pending) {
            root.pending = false;
            root.set(root.value);
        }
    }

    IpcHandler {
        target: "brightness"

        function up(): void {
            root.step(0.05);
        }

        function down(): void {
            root.step(-0.05);
        }
    }
}
