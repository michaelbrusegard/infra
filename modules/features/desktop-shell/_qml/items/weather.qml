import QtQuick
import qs

// The temperature in the bar. Hovering shows how it feels outside, the next
// hours and the week side by side.
BarItem {
    id: root

    name: "weather"
    shown: Weather.ready
    viewWidth: 660

    component Fact: Column {
        property string label
        property string value
        property color tint: Theme.text

        spacing: 1

        Text {
            color: Theme.muted
            font.family: Theme.mono
            font.pixelSize: 10
            text: parent.label
        }

        Label {
            color: parent.tint
            font.pixelSize: 12
            font.weight: Font.Medium
            font.features: {
                "tnum": 1
            }
            text: parent.value
        }
    }

    component Sun: Row {
        property int glyph
        property date time
        property color tint

        spacing: 5

        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            color: parent.tint
            font.pixelSize: 13
            code: parent.glyph
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.subtext
            font.pixelSize: 11
            font.features: {
                "tnum": 1
            }
            text: Qt.formatTime(parent.time, "HH:mm")
        }
    }

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        color: Weather.tint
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

    view: Row {
        id: board

        spacing: 24

        Column {
            id: now

            width: 210
            spacing: 12

            Row {
                spacing: 12

                Glyph {
                    anchors.verticalCenter: parent.verticalCenter
                    color: Weather.tint
                    font.pixelSize: 34
                    code: Weather.glyph
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 1

                    Label {
                        color: Weather.warmth(Weather.temperature)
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

            Grid {
                columns: 2
                columnSpacing: 12
                rowSpacing: 8

                Fact {
                    width: (now.width - 12) / 2
                    label: "feels like"
                    value: Weather.feels + "°"
                    tint: Weather.warmth(Weather.feels)
                }

                Fact {
                    width: (now.width - 12) / 2
                    label: "wind"
                    value: Weather.wind + " km/h " + Weather.compass(Weather.windDirection)
                }

                Fact {
                    width: (now.width - 12) / 2
                    label: "humidity"
                    value: Weather.humidity + "%"
                }

                Fact {
                    width: (now.width - 12) / 2
                    label: "rain"
                    value: Weather.rain + "%"
                    tint: Weather.rain >= 20 ? Config.blue : Theme.text
                }
            }

            Row {
                spacing: 16

                Sun {
                    glyph: 0xF059C
                    time: Weather.sunrise
                    tint: Config.yellow
                }

                Sun {
                    glyph: 0xF059B
                    time: Weather.sunset
                    tint: Config.peach
                }
            }
        }

        Rectangle {
            width: 1
            height: now.height
            color: Theme.line
        }

        Column {
            id: ahead

            width: board.width - now.width - 1 - board.spacing * 2
            spacing: 12

            Row {
                id: hours

                readonly property var shown: Weather.hours.slice(0, 8)

                width: parent.width

                Repeater {
                    model: hours.shown

                    Column {
                        required property var modelData
                        required property int index

                        width: hours.width / hours.shown.length
                        spacing: 3

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: parent.index === 0 ? Theme.accent : Theme.muted
                            font.pixelSize: 10
                            font.features: {
                                "tnum": 1
                            }
                            text: parent.index === 0 ? "now" : Qt.formatTime(new Date(parent.modelData.time), "HH")
                        }

                        Glyph {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: Weather.tintFor(parent.modelData.code, parent.modelData.day === 1)
                            font.pixelSize: 15
                            code: Weather.glyphFor(parent.modelData.code, parent.modelData.day === 1)
                        }

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: Weather.warmth(parent.modelData.temperature)
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            font.features: {
                                "tnum": 1
                            }
                            text: Math.round(parent.modelData.temperature) + "°"
                        }

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: Config.blue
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

            Row {
                id: days

                width: parent.width

                Repeater {
                    model: Weather.days

                    Column {
                        required property var modelData
                        required property int index

                        width: days.width / Weather.days.length
                        spacing: 3

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: parent.index === 0 ? Theme.accent : Theme.muted
                            font.pixelSize: 10
                            text: parent.index === 0 ? "today" : Qt.formatDate(new Date(parent.modelData.date), "ddd").toLowerCase()
                        }

                        Glyph {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: Weather.tintFor(parent.modelData.code, true)
                            font.pixelSize: 15
                            code: Weather.glyphFor(parent.modelData.code, true)
                        }

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: Weather.warmth(parent.modelData.high)
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            font.features: {
                                "tnum": 1
                            }
                            text: Math.round(parent.modelData.high) + "°"
                        }

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: Weather.warmth(parent.modelData.low)
                            opacity: 0.6
                            font.pixelSize: 11
                            font.features: {
                                "tnum": 1
                            }
                            text: Math.round(parent.modelData.low) + "°"
                        }
                    }
                }
            }
        }
    }
}
