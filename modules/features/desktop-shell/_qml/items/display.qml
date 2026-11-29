import QtQuick
import qs

// Screen brightness and the keyboard backlight. Keys and scrolling move them
// at once; the write to the hardware catches up.
BarItem {
    id: root

    name: "display"
    shown: Brightness.available || Brightness.keyboardAvailable
    viewWidth: 260

    onCurrentChanged: if (current)
        Brightness.refresh()
    onScrolled: steps => Brightness.step(steps * 0.05)

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        code: Brightness.value > 0.5 ? 0xF00E0 : 0xF00DE
    }

    peek: Column {
        spacing: 8

        Item {
            width: parent.width
            height: 16
            visible: Brightness.available

            Label {
                x: 4
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.subtext
                font.pixelSize: 12
                text: "Display"
            }

            Label {
                anchors.right: parent.right
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 12
                font.weight: Font.DemiBold
                font.features: {
                    "tnum": 1
                }
                text: Math.round(Brightness.value * 100) + "%"
            }
        }

        Slider {
            width: parent.width
            visible: Brightness.available
            glyph: 0xF00E0
            value: Brightness.value
            onMoved: level => Brightness.set(level)
        }

        Item {
            width: parent.width
            height: 16
            visible: Brightness.keyboardAvailable

            Label {
                x: 4
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.subtext
                font.pixelSize: 12
                text: "Keyboard"
            }

            Label {
                anchors.right: parent.right
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 12
                font.weight: Font.DemiBold
                font.features: {
                    "tnum": 1
                }
                text: Brightness.keyboardLevel === 0 ? "Off" : Brightness.keyboardLevel + " / " + Brightness.keyboardMax
            }
        }

        Slider {
            width: parent.width
            visible: Brightness.keyboardAvailable
            glyph: 0xF030C
            value: Brightness.keyboard
            onMoved: level => Brightness.setKeyboard(Math.round(level * Brightness.keyboardMax))
        }
    }
}
