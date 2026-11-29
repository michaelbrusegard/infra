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

            Grid {
                columns: 2
                columnSpacing: 12
                rowSpacing: 8

                Fact {
                    width: (now.width - 12) / 2
                    label: "feels like"
                    value: Weather.feels + "°"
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
                            color: Theme.muted
                            font.pixelSize: 10
                            font.features: {
                                "tnum": 1
                            }
                            text: parent.index === 0 ? "now" : Qt.formatTime(new Date(parent.modelData.time), "HH")
                        }

                        Glyph {
                            anchors.horizontalCenter: parent.horizontalCenter
                            font.pixelSize: 15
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
                            color: Theme.muted
                            font.pixelSize: 10
                            text: parent.index === 0 ? "today" : Qt.formatDate(new Date(parent.modelData.date), "ddd").toLowerCase()
                        }

                        Glyph {
                            anchors.horizontalCenter: parent.horizontalCenter
                            font.pixelSize: 15
                            code: Weather.glyphFor(parent.modelData.code, true)
                        }

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            font.features: {
                                "tnum": 1
                            }
                            text: Math.round(parent.modelData.high) + "°"
                        }

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: Theme.subtext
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
