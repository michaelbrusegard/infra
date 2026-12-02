pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// One timer at a time, started from the launcher and shown in the bar.
Singleton {
    id: root

    property real end: 0
    property real length: 0
    property string label: ""
    property real now: Date.now()

    readonly property bool running: end > 0
    readonly property real remaining: Math.max(0, end - now)

    // "25m", "1h30m", "90s", "1:30" or a bare number of minutes.
    function parse(text) {
        const value = text.trim().toLowerCase();
        const clock = value.match(/^(\d+):(\d{1,2})$/);
        if (clock)
            return (Number(clock[1]) * 60 + Number(clock[2])) * 1000;
        if (/^\d+(\.\d+)?$/.test(value))
            return Number(value) * 60000;
        const units = {
            h: 3600000,
            m: 60000,
            s: 1000
        };
        const pattern = /(\d+(?:\.\d+)?)\s*(h|m|s)/g;
        let total = 0;
        let part;
        while ((part = pattern.exec(value)) !== null)
            total += Number(part[1]) * units[part[2]];
        return total;
    }

    function format(ms) {
        const seconds = Math.ceil(ms / 1000);
        const h = Math.floor(seconds / 3600);
        const m = Math.floor(seconds % 3600 / 60);
        const s = seconds % 60;
        const tail = String(m).padStart(h > 0 ? 2 : 1, "0") + ":" + String(s).padStart(2, "0");
        return h > 0 ? h + ":" + tail : tail;
    }

    Timer {
        interval: 250
        repeat: true
        running: root.running
        onTriggered: {
            root.now = Date.now();
            if (root.remaining > 0)
                return;
            done.exec([Config.notifySend, "-a", "Timer", "-u", "critical", "--hint=string:x-shell-glyph:F051B", "--hint=string:x-shell-tone:accent", "Time's up", root.label]);
            root.end = 0;
        }
    }

    Process {
        id: done
    }

    IpcHandler {
        target: "timer"

        function start(duration: string, label: string): void {
            const length = root.parse(duration);
            if (length <= 0)
                return;
            root.now = Date.now();
            root.label = label;
            root.length = length;
            root.end = root.now + length;
        }

        function cancel(): void {
            root.end = 0;
        }
    }
}
