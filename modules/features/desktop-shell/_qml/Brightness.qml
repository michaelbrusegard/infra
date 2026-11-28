pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property real value: 0
    property bool available: false

    function parse(output) {
        const fields = output.trim().split(",");
        if (fields.length < 4)
            return;
        root.available = true;
        root.value = parseInt(fields[3]) / 100;
    }

    function step(change) {
        setter.command = [Config.brightnessctl, "--class=backlight", "-m", "set", change];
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

        stdout: StdioCollector {
            onStreamFinished: {
                root.parse(text);
                Osd.show("brightness");
            }
        }
    }

    IpcHandler {
        target: "brightness"

        function up(): void {
            root.step("5%+");
        }

        function down(): void {
            root.step("5%-");
        }
    }
}
