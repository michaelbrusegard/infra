pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Load, memory, temperatures, GPUs and the network, from the shell's own
// sampler reading /proc and /sys every two seconds, with a minute of history
// for the graphs. The busiest programs, one program's own use and an awake
// NVIDIA GPU's figures come from samplers that run only while a view that
// shows them is open.
Singleton {
    id: root

    readonly property int span: 30

    property real cpu: 0
    property var cores: []
    property real memory: 0
    property real memoryUsedGb: 0
    property real memoryTotalGb: 0
    property real swapUsedGb: 0
    property real swapTotalGb: 0
    property real cpuTemp: -1
    property var gpus: []
    property var fans: []
    property var load: [0, 0, 0]
    property var disks: []
    property real down: 0
    property real up: 0
    property var topCpu: []
    property var topMemory: []
    property var nvidia: null
    property var app: null

    property var cpuHistory: []
    property var memoryHistory: []
    property var downHistory: []
    property var upHistory: []
    property var gpuHistory: ({})

    property bool watchProcesses: false
    property bool watchGpus: false
    property int watchPid: 0

    // The GPU the bar's slot shows: a discrete AMD card if there is one,
    // otherwise the integrated one. An NVIDIA card is never polled for it.
    readonly property var mainGpu: gpus.find(g => g.vendor === "amd" && g.kind === "discrete" && g.state === "active") ?? gpus.find(g => g.vendor === "amd" && g.state === "active") ?? null
    readonly property real gpu: mainGpu && mainGpu.busy >= 0 ? mainGpu.busy / 100 : -1
    readonly property real gpuTemp: mainGpu && mainGpu.temp >= 0 ? mainGpu.temp / 1000 : -1
    readonly property bool nvidiaAwake: gpus.some(g => g.vendor === "nvidia" && g.state === "active")

    function rate(bytes) {
        if (bytes >= 1048576)
            return (bytes / 1048576).toFixed(1) + " MB/s";
        if (bytes >= 1024)
            return Math.round(bytes / 1024) + " KB/s";
        return Math.round(bytes) + " B/s";
    }

    function size(bytes) {
        const gb = bytes / 1073741824;
        if (gb < 1)
            return Math.round(bytes / 1048576) + " MB";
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

    function push(list, value) {
        return list.concat([value]).slice(-root.span);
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
            root.cpuHistory = root.push(root.cpuHistory, root.cpu);
            root.downHistory = root.push(root.downHistory, root.down);
            root.upHistory = root.push(root.upHistory, root.up);
        }
        root.last = v;
        const [total, available, swapTotal, swapFree] = v.memory;
        root.memory = total > 0 ? 1 - available / total : 0;
        root.memoryUsedGb = (total - available) / 1048576;
        root.memoryTotalGb = total / 1048576;
        root.swapUsedGb = (swapTotal - swapFree) / 1048576;
        root.swapTotalGb = swapTotal / 1048576;
        root.memoryHistory = root.push(root.memoryHistory, root.memory);
        root.cpuTemp = v.cpuTemp >= 0 ? v.cpuTemp / 1000 : -1;
        root.gpus = v.gpus;
        const history = {};
        for (const g of v.gpus) {
            const level = g.card === root.nvidia?.card && g.state === "active" ? root.nvidia.busy / 100 : g.busy >= 0 ? g.busy / 100 : 0;
            history[g.card] = root.push(root.gpuHistory[g.card] ?? [], g.state === "active" ? level : 0);
        }
        root.gpuHistory = history;
        root.fans = v.fans;
        root.load = v.load;
        root.disks = v.disks;
    }

    property var last: null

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
            onRead: line => {
                let v;
                try {
                    v = JSON.parse(line);
                } catch (e) {
                    return;
                }
                const cores = Math.max(1, root.cores.length);
                if (v.cpu.length > 0)
                    root.topCpu = v.cpu.map(([name, percent]) => ({
                                name: root.program(name),
                                share: percent / 100 / cores
                            }));
                root.topMemory = v.memory.map(([name, bytes]) => ({
                            name: root.program(name),
                            bytes: bytes
                        }));
            }
        }
    }

    onWatchPidChanged: {
        tree.running = false;
        root.app = null;
        if (watchPid > 1) {
            tree.command = [Config.sysinfo, "tree", String(watchPid)];
            tree.running = true;
        }
    }

    Process {
        id: tree

        stdout: SplitParser {
            onRead: line => {
                try {
                    const v = JSON.parse(line);
                    root.app = {
                        share: v.cpu / 100 / Math.max(1, root.cores.length),
                        memory: v.memory,
                        count: v.count
                    };
                } catch (e) {}
            }
        }
    }

    // nvidia-smi is asked only while the GPU is already awake and the
    // resources view is open, so the bar never wakes it.
    Timer {
        interval: 2000
        repeat: true
        triggeredOnStart: true
        running: root.watchGpus && root.nvidiaAwake && Config.nvidiaSmi !== ""
        onRunningChanged: if (!running)
            root.nvidia = null
        onTriggered: if (!smi.running)
            smi.running = true
    }

    Process {
        id: smi

        command: [Config.nvidiaSmi, "--query-gpu=name,utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw,clocks.gr", "--format=csv,noheader,nounits"]
        stdout: StdioCollector {
            onStreamFinished: {
                const f = text.trim().split(",").map(s => s.trim());
                if (f.length < 7)
                    return;
                root.nvidia = {
                    card: root.gpus.find(g => g.vendor === "nvidia")?.card ?? "",
                    name: f[0].replace(/^NVIDIA (GeForce )?/, ""),
                    busy: Number(f[1]),
                    temp: Number(f[2]),
                    used: Number(f[3]) * 1048576,
                    total: Number(f[4]) * 1048576,
                    power: Number(f[5]),
                    clock: Number(f[6])
                };
            }
        }
    }
}
