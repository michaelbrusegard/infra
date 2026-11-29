import QtQuick
import qs

// The temperature in the bar. Hovering shows how it feels outside today;
// clicking adds the next hours and the week.
BarItem {
    id: root

    name: "weather"
    shown: Weather.ready
    viewWidth: 330

    component Fact: Column {
        property string label
        property string value

        spacing: 1

        Text {
            color: Theme.muted
            font.family: Theme.mono
            font.pixelSize: 10
            text: parent.label
        }

        Label {
            font.pixelSize: 12
            font.weight: Font.Medium
            font.features: {
                "tnum": 1
            }
            text: parent.value
        }
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        code: Weather.glyph
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        font.pixelSize: 12
        font.weight: Font.Medium
        font.features: {
            "tnum": 1
        }
        text: Weather.temperature + "°"
    }

    peek: Column {
        spacing: 12

        Row {
            spacing: 14

            Glyph {
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 34
                code: Weather.glyph
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Label {
                    font.pixelSize: 22
                    font.weight: Font.DemiBold
                    font.features: {
                        "tnum": 1
                    }
                    text: Weather.temperature + "°"
                }

                Label {
                    color: Theme.subtext
                    font.pixelSize: 12
                    font.features: {
                        "tnum": 1
                    }
                    text: Weather.description + "  ·  " + Weather.low + "° / " + Weather.high + "°"
                }
            }
        }

        Row {
            id: facts

            readonly property real cell: (width - spacing * 3) / 4

            width: parent.width
            spacing: 12

            Fact {
                width: facts.cell
                label: "feels like"
                value: Weather.feels + "°"
            }

            Fact {
                width: facts.cell
                label: "wind"
                value: Weather.wind + " km/h " + Weather.compass(Weather.windDirection)
            }

            Fact {
                width: facts.cell
                label: "humidity"
                value: Weather.humidity + "%"
            }

            Fact {
                width: facts.cell
                label: "rain"
                value: Weather.rain + "%"
            }
        }

        Label {
            color: Theme.subtext
            font.pixelSize: 11
            font.features: {
                "tnum": 1
            }
            text: Theme.glyph(0xF059C) + " " + Qt.formatTime(Weather.sunrise, "HH:mm") + "     " + Theme.glyph(0xF059B) + " " + Qt.formatTime(Weather.sunset, "HH:mm")
        }
    }

    panel: Column {
        spacing: 12

        Row {
            id: hours

            readonly property var shown: Weather.hours.filter((h, i) => i % 2 === 0).slice(0, 6)

            width: parent.width

            Repeater {
                model: hours.shown

                Column {
                    required property var modelData
                    required property int index

                    width: hours.width / hours.shown.length
                    spacing: 4

                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        color: Theme.muted
                        font.pixelSize: 10
                        font.features: {
                            "tnum": 1
                        }
                        text: parent.index === 0 ? "now" : Qt.formatTime(new Date(parent.modelData.time), "HH")
                    }

                    Glyph {
                        anchors.horizontalCenter: parent.horizontalCenter
                        font.pixelSize: 16
                        code: Weather.glyphFor(parent.modelData.code, parent.modelData.day === 1)
                    }

                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        font.features: {
                            "tnum": 1
                        }
                        text: Math.round(parent.modelData.temperature) + "°"
                    }

                    Label {
                        anchors.horizontalCenter: parent.horizontalCenter
                        color: Theme.accent
                        font.pixelSize: 10
                        opacity: parent.modelData.rain >= 20 ? 1 : 0
                        text: parent.modelData.rain + "%"
                    }
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.line
        }

        Column {
            id: days

            readonly property int lowest: Math.min(...Weather.days.map(d => d.low))
            readonly property int highest: Math.max(...Weather.days.map(d => d.high))

            width: parent.width
            spacing: 6

            Repeater {
                model: Weather.days

                Item {
                    id: day

                    required property var modelData
                    required property int index

                    width: days.width
                    height: 20

                    Label {
                        width: 46
                        anchors.verticalCenter: parent.verticalCenter
                        font.pixelSize: 12
                        text: day.index === 0 ? "Today" : Qt.formatDate(new Date(day.modelData.date), "ddd")
                    }

                    Glyph {
                        x: 50
                        anchors.verticalCenter: parent.verticalCenter
                        width: 20
                        font.pixelSize: 14
                        code: Weather.glyphFor(day.modelData.code, true)
                    }

                    Label {
                        x: 76
                        width: 32
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.accent
                        font.pixelSize: 10
                        opacity: day.modelData.rain >= 20 ? 1 : 0
                        text: day.modelData.rain + "%"
                    }

                    Label {
                        x: 112
                        width: 30
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignRight
                        color: Theme.subtext
                        font.pixelSize: 12
                        font.features: {
                            "tnum": 1
                        }
                        text: Math.round(day.modelData.low) + "°"
                    }

                    Rectangle {
                        id: range

                        x: 150
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x - 40
                        height: 3
                        radius: 1.5
                        color: Theme.track

                        Rectangle {
                            readonly property real span: Math.max(1, days.highest - days.lowest)

                            x: parent.width * (day.modelData.low - days.lowest) / span
                            width: Math.max(4, parent.width * (day.modelData.high - day.modelData.low) / span)
                            height: parent.height
                            radius: parent.radius
                            color: Theme.text
                        }
                    }

                    Label {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 30
                        horizontalAlignment: Text.AlignRight
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        font.features: {
                            "tnum": 1
                        }
                        text: Math.round(day.modelData.high) + "°"
                    }
                }
            }
        }
    }
}
