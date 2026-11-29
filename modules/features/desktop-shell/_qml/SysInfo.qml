pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Load, memory, temperatures and the network, from the shell's own sampler
// reading /proc and /sys every two seconds. The busiest programs come from a
// second sampler that runs only while `watchProcesses` is set.
Singleton {
    id: root

    property real cpu: 0
    property var cores: []
    property real memory: 0
    property real memoryUsedGb: 0
    property real memoryTotalGb: 0
    property real swapUsedGb: 0
    property real swapTotalGb: 0
    property real cpuTemp: -1
    property real gpuTemp: -1
    property real gpu: -1
    property real vramUsedGb: 0
    property real vramTotalGb: 0
    property var fans: []
    property string discrete: "none"
    property var load: [0, 0, 0]
    property var disks: []
    property real down: 0
    property real up: 0
    property var topCpu: []
    property var topMemory: []
    property bool watchProcesses: false

    readonly property real temperature: cpuTemp
    property var last: null

    function rate(bytes) {
        if (bytes >= 1048576)
            return (bytes / 1048576).toFixed(1) + " MB/s";
        if (bytes >= 1024)
            return Math.round(bytes / 1024) + " KB/s";
        return Math.round(bytes) + " B/s";
    }

    function size(bytes) {
        const gb = bytes / 1073741824;
        return gb >= 100 ? Math.round(gb) + " GB" : gb.toFixed(1) + " GB";
    }

    // Nix wraps programs, which shows in their process names.
    function program(name) {
        return name.replace(/^\./, "").replace(/-wrap(p(ed?)?)?$/, "");
    }

    function busy(pair, before) {
        const total = pair[0] - before[0];
        return total > 0 ? Math.max(0, Math.min(1, 1 - (pair[1] - before[1]) / total)) : 0;
    }

    function read(line) {
        let v;
        try {
            v = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (root.last) {
            root.cpu = root.busy(v.cpu, root.last.cpu);
            root.cores = v.cores.map((c, i) => root.last.cores[i] ? root.busy(c, root.last.cores[i]) : 0);
            root.down = Math.max(0, (v.net[0] - root.last.net[0]) / 2);
            root.up = Math.max(0, (v.net[1] - root.last.net[1]) / 2);
        }
        root.last = v;
        const [total, available, swapTotal, swapFree] = v.memory;
        root.memory = total > 0 ? 1 - available / total : 0;
        root.memoryUsedGb = (total - available) / 1048576;
        root.memoryTotalGb = total / 1048576;
        root.swapUsedGb = (swapTotal - swapFree) / 1048576;
        root.swapTotalGb = swapTotal / 1048576;
        root.cpuTemp = v.cpuTemp >= 0 ? v.cpuTemp / 1000 : -1;
        root.gpuTemp = v.gpuTemp >= 0 ? v.gpuTemp / 1000 : -1;
        root.gpu = v.gpu >= 0 ? v.gpu / 100 : -1;
        root.vramUsedGb = v.vram[0] / 1073741824;
        root.vramTotalGb = v.vram[1] / 1073741824;
        root.fans = v.fans;
        root.discrete = v.discrete;
        root.load = v.load;
        root.disks = v.disks;
    }

    function readProcesses(line) {
        let v;
        try {
            v = JSON.parse(line);
        } catch (e) {
            return;
        }
        const cores = Math.max(1, root.cores.length);
        root.topCpu = v.cpu.map(([name, percent]) => ({
                    name: root.program(name),
                    share: percent / 100 / cores
                }));
        root.topMemory = v.memory.map(([name, bytes]) => ({
                    name: root.program(name),
                    bytes: bytes
                }));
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

    Process {
        running: root.watchProcesses
        command: [Config.sysinfo, "processes"]
        stdout: SplitParser {
            onRead: line => root.readProcesses(line)
        }
    }
}
