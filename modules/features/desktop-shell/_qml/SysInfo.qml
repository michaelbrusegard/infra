pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property real cpu: 0
    property real memory: 0
    property real memoryUsedGb: 0
    property real memoryTotalGb: 0
    property real temperature: 0
    property real gpu: -1
    property real down: 0
    property real up: 0

    property var last: null

    function rate(bytes) {
        if (bytes >= 1048576)
            return (bytes / 1048576).toFixed(1) + " MB/s";
        if (bytes >= 1024)
            return Math.round(bytes / 1024) + " KB/s";
        return Math.round(bytes) + " B/s";
    }

    function read(line) {
        const v = line.trim().split(/\s+/).map(Number);
        if (v.length < 8 || v.some(isNaN))
            return;
        const [total, idle, memTotal, memAvailable, temp, gpu, rx, tx] = v;
        if (root.last) {
            const dt = total - root.last.total;
            root.cpu = dt > 0 ? Math.max(0, Math.min(1, 1 - (idle - root.last.idle) / dt)) : 0;
            root.down = Math.max(0, (rx - root.last.rx) / 2);
            root.up = Math.max(0, (tx - root.last.tx) / 2);
        }
        root.last = {
            total,
            idle,
            rx,
            tx
        };
        root.memory = memTotal > 0 ? 1 - memAvailable / memTotal : 0;
        root.memoryUsedGb = (memTotal - memAvailable) / 1048576;
        root.memoryTotalGb = memTotal / 1048576;
        root.temperature = temp / 1000;
        root.gpu = gpu / 100;
    }

    Process {
        id: sampler

        running: true
        command: [Config.sysinfo]
        onExited: restart.start()
        stdout: SplitParser {
            onRead: line => root.read(line)
        }
    }

    Timer {
        id: restart

        interval: 2000
        onTriggered: sampler.running = true
    }
}
