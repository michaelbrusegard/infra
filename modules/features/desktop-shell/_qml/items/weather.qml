import QtQuick
import qs

BarItem {
    id: root

    name: "weather"
    shown: Weather.ready
    viewWidth: 220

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

    peek: Row {
        spacing: 14

        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            font.pixelSize: 30
            code: Weather.glyph
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Label {
                font.pixelSize: 20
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
}
