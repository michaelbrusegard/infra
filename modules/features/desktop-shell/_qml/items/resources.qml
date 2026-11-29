import QtQuick
import qs

// CPU, memory and GPU in fixed slots that show usage, CPU and GPU switching
// to their temperature while they run hot, so the island never changes width. Hovering shows a minute of
// history for the CPU, memory, the network and every GPU, the cores, the
// disks and the programs using the most CPU and memory.
BarItem {
    id: root

    function heat(t) {
        return t >= 90 ? Theme.red : t >= 80 ? Theme.yellow : Theme.text;
    }

    function degrees(t) {
        return t >= 0 ? Math.round(t) + "°" : "–";
    }

    function watts(microwatts) {
        return microwatts >= 0 ? (microwatts / 1000000).toFixed(1) + " W" : "";
    }

    function gpuName(g) {
        if (g.vendor === "nvidia")
            return SysInfo.nvidia?.name ?? "NVIDIA";
        if (g.vendor === "intel")
            return "Intel graphics";
        return g.kind === "integrated" ? "Radeon, integrated" : "Radeon";
    }

    name: "resources"
    viewWidth: 720

    onCurrentChanged: {
        SysInfo.watchProcesses = current;
        SysInfo.watchGpus = current;
    }

    // One reading in the strip, which cross-fades to the temperature in the
    // same width once it passes 80°, and back below 75°, so it doesn't flicker
    // around the threshold.
    component Slot: Row {
        id: slot

        property int glyph
        property string usage
        property real celsius: -1
        property bool hot: false
        property color usageTint: Theme.text

        onCelsiusChanged: hot = hot ? celsius >= 75 : celsius >= 80

        anchors.verticalCenter: parent?.verticalCenter
        spacing: 4

        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.subtext
            font.pixelSize: 13
            code: slot.glyph
        }

        Item {
            anchors.verticalCenter: parent.verticalCenter
            width: 32
            height: 16

            Label {
                anchors.verticalCenter: parent.verticalCenter
                opacity: slot.hot ? 0 : 1
                color: slot.usageTint
                font.pixelSize: 12
                font.weight: Font.Medium
                font.features: {
                    "tnum": 1
                }
                text: slot.usage

                Behavior on opacity {
                    NumberAnimation {
                        duration: 400
                        easing.type: Easing.InOutQuad
                    }
                }
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                opacity: slot.hot ? 1 : 0
                color: root.heat(slot.celsius)
                font.pixelSize: 12
                font.weight: Font.Medium
                font.features: {
                    "tnum": 1
                }
                text: root.degrees(slot.celsius)

                Behavior on opacity {
                    NumberAnimation {
                        duration: 400
                        easing.type: Easing.InOutQuad
                    }
                }
            }
        }
    }

    component Caption: Text {
        color: Theme.muted
        font.family: Theme.mono
        font.pixelSize: 10
    }

    component Figure: Label {
        font.pixelSize: 16
        font.weight: Font.DemiBold
        font.features: {
            "tnum": 1
        }
    }

    component Detail: Label {
        color: Theme.subtext
        font.pixelSize: 11
        font.features: {
            "tnum": 1
        }
    }

    component Program: Item {
        id: program

        property string label
        property string value
        property real level: 0

        height: 20

        Label {
            width: parent.width - amount.width - 8
            font.pixelSize: 12
            text: program.label
        }

        Label {
            id: amount

            anchors.right: parent.right
            color: Theme.subtext
            font.pixelSize: 11
            font.features: {
                "tnum": 1
            }
            text: program.value
        }

        Meter {
            anchors.bottom: parent.bottom
            width: parent.width
            implicitHeight: 2
            value: program.level
            tint: Theme.accent
        }
    }

    Slot {
        glyph: 0xF061A
        usage: Math.round(SysInfo.cpu * 100) + "%"
        celsius: SysInfo.cpuTemp
        usageTint: SysInfo.cpu >= 0.9 ? Theme.yellow : Theme.text
    }

    Slot {
        glyph: 0xF035B
        usage: Math.round(SysInfo.memory * 100) + "%"
        usageTint: SysInfo.memory >= 0.95 ? Theme.red : SysInfo.memory >= 0.85 ? Theme.yellow : Theme.text
    }

    Slot {
        visible: SysInfo.mainGpu !== null
        glyph: 0xF08AE
        usage: Math.round(Math.max(0, SysInfo.gpu) * 100) + "%"
        celsius: SysInfo.gpuTemp
    }

    view: Column {
        id: board

        readonly property real third: (width - 40) / 3

        spacing: 16

        Row {
            spacing: 20

            Column {
                width: board.third
                spacing: 4

                Caption {
                    text: "cpu"
                }

                Figure {
                    color: SysInfo.cpu >= 0.9 ? Theme.yellow : Theme.text
                    text: Math.round(SysInfo.cpu * 100) + "%"
                }

                Graph {
                    width: parent.width
                    height: 44
                    values: SysInfo.cpuHistory
                }

                Row {
                    id: cores

                    width: parent.width
                    height: 18
                    spacing: 2

                    Repeater {
                        model: SysInfo.cores.length

                        Rectangle {
                            required property int index

                            anchors.bottom: parent.bottom
                            width: (cores.width - cores.spacing * (SysInfo.cores.length - 1)) / SysInfo.cores.length
                            height: cores.height
                            radius: 1.5
                            color: Theme.track

                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: Math.max(2, parent.height * (SysInfo.cores[parent.index] ?? 0))
                                radius: 1.5
                                color: (SysInfo.cores[parent.index] ?? 0) >= 0.9 ? Theme.yellow : Theme.text

                                Behavior on height {
                                    Spring {
                                        quick: true
                                    }
                                }
                            }
                        }
                    }
                }

                Detail {
                    width: parent.width
                    text: {
                        const apu = SysInfo.gpus.find(g => g.kind === "integrated" && g.powerLabel === "PPT");
                        return root.degrees(SysInfo.cpuTemp) + (apu ? "  ·  " + root.watts(apu.power) + " package" : "") + "  ·  load " + Number(SysInfo.load[0]).toFixed(1);
                    }
                }
            }

            Column {
                width: board.third
                spacing: 4

                Caption {
                    text: "memory"
                }

                Figure {
                    text: SysInfo.memoryUsedGb.toFixed(1) + " / " + Math.round(SysInfo.memoryTotalGb) + " GB"
                }

                Graph {
                    width: parent.width
                    height: 44
                    values: SysInfo.memoryHistory
                    tint: Theme.accent
                }

                Meter {
                    width: parent.width
                    visible: SysInfo.swapTotalGb > 0
                    value: SysInfo.swapTotalGb > 0 ? SysInfo.swapUsedGb / SysInfo.swapTotalGb : 0
                    tint: Theme.subtext
                }

                Detail {
                    width: parent.width
                    text: SysInfo.swapTotalGb > 0 ? "swap " + SysInfo.swapUsedGb.toFixed(1) + " / " + Math.round(SysInfo.swapTotalGb) + " GB" : "no swap"
                }
            }

            Column {
                width: board.third
                spacing: 4

                Caption {
                    text: "network"
                }

                Figure {
                    text: Theme.glyph(0xF0045) + " " + SysInfo.rate(SysInfo.down)
                }

                Item {
                    width: parent.width
                    height: 44

                    Graph {
                        anchors.fill: parent
                        ceiling: 0
                        values: SysInfo.downHistory
                        tint: Theme.accent
                    }

                    Graph {
                        anchors.fill: parent
                        ceiling: 0
                        values: SysInfo.upHistory
                        tint: Theme.subtext
                    }
                }

                Detail {
                    width: parent.width
                    text: Theme.glyph(0xF005D) + " " + SysInfo.rate(SysInfo.up)
                }
            }
        }

        Row {
            id: gpus

            spacing: 20

            Repeater {
                model: SysInfo.gpus

                Column {
                    id: gpu

                    required property var modelData
                    readonly property bool asleep: modelData.state !== "active"
                    readonly property var smi: modelData.vendor === "nvidia" ? SysInfo.nvidia : null
                    readonly property real busy: smi ? smi.busy / 100 : modelData.busy >= 0 ? modelData.busy / 100 : -1

                    width: (board.width - 20 * (SysInfo.gpus.length - 1)) / SysInfo.gpus.length
                    spacing: 4

                    Caption {
                        width: parent.width
                        elide: Text.ElideRight
                        text: root.gpuName(gpu.modelData).toLowerCase()
                    }

                    Figure {
                        color: gpu.asleep ? Theme.muted : Theme.text
                        text: gpu.asleep ? Theme.glyph(0xF04B2) + " asleep" : gpu.busy >= 0 ? Math.round(gpu.busy * 100) + "%" : "awake"
                    }

                    Graph {
                        width: parent.width
                        height: 36
                        values: SysInfo.gpuHistory[gpu.modelData.card] ?? []
                        tint: gpu.asleep ? Theme.muted : Theme.text
                    }

                    Detail {
                        width: parent.width
                        text: {
                            const g = gpu.modelData;
                            if (gpu.asleep)
                                return "Not woken to read it";
                            if (gpu.smi)
                                return gpu.smi.temp + "°  ·  " + gpu.smi.power.toFixed(1) + " W  ·  " + gpu.smi.clock + " MHz  ·  vram " + SysInfo.size(gpu.smi.used) + " / " + SysInfo.size(gpu.smi.total);
                            if (g.vendor === "nvidia")
                                return "Awake";
                            const parts = [];
                            if (g.temp >= 0)
                                parts.push(root.degrees(g.temp / 1000));
                            if (g.power >= 0 && g.powerLabel !== "PPT")
                                parts.push(root.watts(g.power));
                            if (g.clock > 0)
                                parts.push(Math.round(g.clock / 1000000) + " MHz");
                            if (g.vram && g.vram[1] > 0)
                                parts.push("vram " + SysInfo.size(g.vram[0]) + " / " + SysInfo.size(g.vram[1]));
                            if (g.gtt && g.gtt[1] > 0)
                                parts.push("gtt " + SysInfo.size(g.gtt[0]));
                            return parts.join("  ·  ");
                        }
                    }
                }
            }
        }

        Row {
            spacing: 20

            Column {
                width: board.third
                spacing: 3

                Caption {
                    text: "by cpu"
                }

                Repeater {
                    model: 5

                    Program {
                        required property int index
                        readonly property var entry: SysInfo.topCpu[index]

                        width: parent.width
                        opacity: entry ? 1 : 0
                        label: entry?.name ?? ""
                        value: entry ? Math.round(entry.share * 100) + "%" : ""
                        level: entry?.share ?? 0
                    }
                }
            }

            Column {
                width: board.third
                spacing: 3

                Caption {
                    text: "by memory"
                }

                Repeater {
                    model: 5

                    Program {
                        required property int index
                        readonly property var entry: SysInfo.topMemory[index]

                        width: parent.width
                        opacity: entry ? 1 : 0
                        label: entry?.name ?? ""
                        value: entry ? SysInfo.size(entry.bytes) : ""
                        level: entry ? entry.bytes / (SysInfo.memoryTotalGb * 1073741824) : 0
                    }
                }
            }

            Column {
                width: board.third
                spacing: 6

                Caption {
                    text: "disks"
                }

                Repeater {
                    model: SysInfo.disks

                    Column {
                        required property var modelData

                        width: parent.width
                        spacing: 3

                        Detail {
                            width: parent.width
                            text: (parent.modelData[0] === "/" ? "/ (memory)" : parent.modelData[0]) + "  ·  " + SysInfo.size(parent.modelData[1]) + " of " + SysInfo.size(parent.modelData[2])
                        }

                        Meter {
                            width: parent.width
                            value: parent.modelData[1] / parent.modelData[2]
                        }
                    }
                }

                Caption {
                    topPadding: 4
                    visible: SysInfo.fans.length > 0
                    text: "fans"
                }

                Detail {
                    visible: SysInfo.fans.length > 0
                    text: SysInfo.fans.join(" / ") + " rpm"
                }
            }
        }
    }
}
