import QtQuick
import qs

// Load and memory in the bar. Hovering shows CPU, memory, GPU and network
// with their temperatures; clicking adds every core, the disks, the fans and
// the programs using the most CPU and memory.
BarItem {
    id: root

    readonly property bool hot: SysInfo.cpuTemp >= 85

    function heat(t) {
        return t >= 90 ? Theme.red : t >= 80 ? Theme.yellow : Theme.text;
    }

    function degrees(t) {
        return t >= 0 ? Math.round(t) + "°" : "–";
    }

    name: "resources"
    viewWidth: 380

    onPinnedChanged: SysInfo.watchProcesses = pinned

    component Reading: Row {
        property int glyph
        property string value
        property color tint: Theme.text

        anchors.verticalCenter: parent?.verticalCenter
        spacing: 4

        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.subtext
            font.pixelSize: 13
            code: parent.glyph
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            width: 32
            color: parent.tint
            font.pixelSize: 12
            font.weight: Font.Medium
            font.features: {
                "tnum": 1
            }
            text: parent.value
        }
    }

    component Tile: Column {
        id: tile

        property string label
        property string value
        property string detail
        property real level: -1
        property color tint: Theme.text

        spacing: 3

        Text {
            color: Theme.muted
            font.family: Theme.mono
            font.pixelSize: 10
            text: tile.label
        }

        Label {
            width: tile.width
            color: tile.tint
            font.pixelSize: 16
            font.weight: Font.DemiBold
            font.features: {
                "tnum": 1
            }
            text: tile.value
        }

        Meter {
            width: tile.width
            visible: tile.level >= 0
            value: tile.level
            tint: tile.tint
        }

        Label {
            width: tile.width
            color: Theme.subtext
            font.pixelSize: 11
            font.features: {
                "tnum": 1
            }
            text: tile.detail
        }
    }

    component Program: Item {
        id: program

        property string label
        property string value
        property real level: 0

        height: 22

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

    Reading {
        glyph: 0xF061A
        value: Math.round(SysInfo.cpu * 100) + "%"
        tint: SysInfo.cpu >= 0.9 ? Theme.yellow : Theme.text
    }

    Reading {
        glyph: 0xF035B
        value: Math.round(SysInfo.memory * 100) + "%"
        tint: SysInfo.memory >= 0.9 ? Theme.yellow : Theme.text
    }

    Reading {
        visible: root.hot
        glyph: 0xF050F
        value: root.degrees(SysInfo.cpuTemp)
        tint: root.heat(SysInfo.cpuTemp)
    }

    peek: Grid {
        id: tiles

        readonly property real tileWidth: (width - columnSpacing) / 2

        columns: 2
        columnSpacing: 20
        rowSpacing: 14

        Tile {
            width: tiles.tileWidth
            label: "cpu"
            value: Math.round(SysInfo.cpu * 100) + "%"
            level: SysInfo.cpu
            detail: root.degrees(SysInfo.cpuTemp) + "  ·  load " + Number(SysInfo.load[0]).toFixed(1)
            tint: SysInfo.cpu >= 0.9 ? Theme.yellow : Theme.text
        }

        Tile {
            width: tiles.tileWidth
            label: "memory"
            value: SysInfo.memoryUsedGb.toFixed(1) + " / " + Math.round(SysInfo.memoryTotalGb) + " GB"
            level: SysInfo.memory
            detail: SysInfo.swapTotalGb > 0 ? "swap " + SysInfo.swapUsedGb.toFixed(1) + " / " + Math.round(SysInfo.swapTotalGb) + " GB" : "no swap"
        }

        Tile {
            width: tiles.tileWidth
            label: "integrated gpu"
            value: SysInfo.gpu >= 0 ? Math.round(SysInfo.gpu * 100) + "%" : "–"
            level: SysInfo.gpu
            detail: root.degrees(SysInfo.gpuTemp) + (SysInfo.discrete === "none" ? "" : "  ·  nvidia " + (SysInfo.discrete === "suspended" ? "asleep" : "awake"))
        }

        Tile {
            width: tiles.tileWidth
            label: "network"
            value: Theme.glyph(0xF0045) + " " + SysInfo.rate(SysInfo.down)
            detail: Theme.glyph(0xF005D) + " " + SysInfo.rate(SysInfo.up)
        }
    }

    panel: Column {
        spacing: 12

        Column {
            width: parent.width
            spacing: 4

            Text {
                color: Theme.muted
                font.family: Theme.mono
                font.pixelSize: 10
                text: SysInfo.cores.length + " cores"
            }

            Row {
                id: cores

                width: parent.width
                height: 26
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

            Label {
                width: parent.width
                color: Theme.subtext
                font.pixelSize: 11
                font.features: {
                    "tnum": 1
                }
                text: "load " + SysInfo.load.map(l => Number(l).toFixed(1)).join(" ") + (SysInfo.fans.length > 0 ? "  ·  fans " + SysInfo.fans.join(" / ") + " rpm" : "") + (SysInfo.vramTotalGb > 0 ? "  ·  vram " + SysInfo.vramUsedGb.toFixed(1) + " / " + SysInfo.vramTotalGb.toFixed(1) + " GB" : "")
            }
        }

        Row {
            width: parent.width
            spacing: 20

            Repeater {
                model: SysInfo.disks

                Column {
                    required property var modelData

                    width: (parent.width - 20) / 2
                    spacing: 3

                    Text {
                        color: Theme.muted
                        font.family: Theme.mono
                        font.pixelSize: 10
                        text: parent.modelData[0] === "/" ? "/ (memory)" : parent.modelData[0]
                    }

                    Meter {
                        width: parent.width
                        value: parent.modelData[1] / parent.modelData[2]
                    }

                    Label {
                        color: Theme.subtext
                        font.pixelSize: 11
                        font.features: {
                            "tnum": 1
                        }
                        text: SysInfo.size(parent.modelData[1]) + " of " + SysInfo.size(parent.modelData[2])
                    }
                }
            }
        }

        Row {
            width: parent.width
            spacing: 20

            Column {
                width: (parent.width - 20) / 2
                spacing: 4

                Text {
                    color: Theme.muted
                    font.family: Theme.mono
                    font.pixelSize: 10
                    text: "by cpu"
                }

                Repeater {
                    model: 6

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
                width: (parent.width - 20) / 2
                spacing: 4

                Text {
                    color: Theme.muted
                    font.family: Theme.mono
                    font.pixelSize: 10
                    text: "by memory"
                }

                Repeater {
                    model: 6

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
        }
    }
}
