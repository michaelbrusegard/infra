pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property real value: 0
    property bool available: false
    property real keyboard: 0
    property bool pending: false

    function parse(output) {
        const fields = output.trim().split(",");
        if (fields.length < 4)
            return;
        root.available = true;
        root.value = parseInt(fields[3]) / 100;
    }

    // Steps move a target straight away and the write catches up, so holding
    // the key never drops a step while brightnessctl is still running.
    function step(delta) {
        root.set(root.value + delta);
        Osd.show("brightness");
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

    Process {
        running: true
        command: [Config.brightnessctl, "--class=backlight", "-m"]
        stdout: StdioCollector {
            onStreamFinished: root.parse(text)
        }
    }

    Process {
        id: setter

        onExited: if (root.pending) {
            root.pending = false;
            root.set(root.value);
        }
    }

    Process {
        id: keyboardReader

        command: [Config.brightnessctl, "--device=*::kbd_backlight", "-m"]
        stdout: StdioCollector {
            onStreamFinished: {
                const fields = text.trim().split(",");
                if (fields.length < 5)
                    return;
                const max = parseInt(fields[4]);
                const next = (parseInt(fields[2]) + 1) % (max + 1);
                keyboardSetter.exec([Config.brightnessctl, "--device=" + fields[0], "set", String(next)]);
                root.keyboard = max > 0 ? next / max : 0;
                Osd.show("keyboard");
            }
        }
    }

    Process {
        id: keyboardSetter
    }

    IpcHandler {
        target: "brightness"

        function up(): void {
            root.step(0.05);
        }

        function down(): void {
            root.step(-0.05);
        }

        function keyboard(): void {
            keyboardReader.running = true;
        }
    }
}
