import QtQuick
import qs

BarItem {
    id: root

    name: "resources"
    viewWidth: 320

    component Meter: Row {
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
            width: 28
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
            color: tile.tint
            font.pixelSize: 17
            font.weight: Font.DemiBold
            font.features: {
                "tnum": 1
            }
            text: tile.value
        }

        Rectangle {
            width: tile.width
            height: 3
            radius: 1.5
            color: Theme.track
            visible: tile.level >= 0

            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, tile.level))
                height: parent.height
                radius: parent.radius
                color: tile.tint

                Behavior on width {
                    Spring {
                        quick: true
                    }
                }
            }
        }
    }

    Meter {
        glyph: 0xF061A
        value: Math.round(SysInfo.cpu * 100) + "%"
        tint: SysInfo.cpu >= 0.9 ? Theme.yellow : Theme.text
    }

    Meter {
        glyph: 0xF035B
        value: Math.round(SysInfo.memory * 100) + "%"
        tint: SysInfo.memory >= 0.9 ? Theme.yellow : Theme.text
    }

    Meter {
        visible: SysInfo.temperature >= 75
        glyph: 0xF050F
        value: Math.round(SysInfo.temperature) + "°"
        tint: SysInfo.temperature >= 85 ? Theme.red : Theme.yellow
    }

    peek: Column {
        spacing: 14

        Row {
            id: tiles

            readonly property real tileWidth: (width - spacing * 3) / 4

            width: parent.width
            spacing: 14

            Tile {
                width: tiles.tileWidth
                label: "cpu"
                value: Math.round(SysInfo.cpu * 100) + "%"
                level: SysInfo.cpu
            }

            Tile {
                width: tiles.tileWidth
                label: "memory"
                value: SysInfo.memoryUsedGb.toFixed(1) + " GB"
                level: SysInfo.memory
            }

            Tile {
                width: tiles.tileWidth
                label: "gpu"
                value: SysInfo.gpu >= 0 ? Math.round(SysInfo.gpu * 100) + "%" : "–"
                level: SysInfo.gpu
            }

            Tile {
                width: tiles.tileWidth
                label: "temp"
                value: Math.round(SysInfo.temperature) + "°"
                level: (SysInfo.temperature - 30) / 70
                tint: SysInfo.temperature >= 85 ? Theme.red : SysInfo.temperature >= 75 ? Theme.yellow : Theme.text
            }
        }

        Row {
            spacing: 16

            Text {
                color: Theme.subtext
                font.family: Theme.mono
                font.pixelSize: 11
                text: Theme.glyph(0xF0045) + " " + SysInfo.rate(SysInfo.down)
            }

            Text {
                color: Theme.subtext
                font.family: Theme.mono
                font.pixelSize: 11
                text: Theme.glyph(0xF005D) + " " + SysInfo.rate(SysInfo.up)
            }

            Text {
                color: Theme.muted
                font.family: Theme.mono
                font.pixelSize: 11
                text: SysInfo.memoryTotalGb.toFixed(0) + " GB total"
            }
        }
    }
}
