pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Steps move a target straight away and the write catches up, so holding a
// key never drops a step while brightnessctl is still running. The keyboard
// backlight works the same way from the level read at start.
Singleton {
    id: root

    property real value: 0
    property bool available: false
    property bool pending: false

    property string keyboardDevice: ""
    property int keyboardLevel: 0
    property int keyboardMax: 0
    property bool keyboardPending: false
    readonly property bool keyboardAvailable: keyboardMax > 0
    readonly property real keyboard: keyboardMax > 0 ? keyboardLevel / keyboardMax : 0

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

    function setKeyboard(level) {
        if (!root.keyboardAvailable)
            return;
        root.keyboardLevel = Math.max(0, Math.min(root.keyboardMax, level));
        if (keyboardSetter.running) {
            root.keyboardPending = true;
            return;
        }
        keyboardSetter.command = [Config.brightnessctl, "--device=" + root.keyboardDevice, "set", String(root.keyboardLevel)];
        keyboardSetter.running = true;
    }

    function cycleKeyboard() {
        root.setKeyboard((root.keyboardLevel + 1) % (root.keyboardMax + 1));
        Islands.flash("display", "keyboard");
    }

    function refresh() {
        if (!setter.running && !reader.running)
            reader.running = true;
        if (!keyboardSetter.running && !keyboardReader.running)
            keyboardReader.running = true;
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

    Process {
        id: keyboardReader

        running: true
        command: [Config.brightnessctl, "--device=*::kbd_backlight", "-m"]
        stdout: StdioCollector {
            onStreamFinished: {
                const fields = text.trim().split(",");
                if (fields.length < 5 || keyboardSetter.running)
                    return;
                root.keyboardDevice = fields[0];
                root.keyboardLevel = parseInt(fields[2]);
                root.keyboardMax = parseInt(fields[4]);
            }
        }
    }

    Process {
        id: keyboardSetter

        onExited: if (root.keyboardPending) {
            root.keyboardPending = false;
            root.setKeyboard(root.keyboardLevel);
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

        function keyboard(): void {
            root.cycleKeyboard();
        }
    }
}
