import QtQuick

// The wallpaper fading into OLED black, shared by the lock screen and the
// shutter that fades it in over the desktop, so the two meet without a seam.
Item {
    Backdrop {
        anchors.fill: parent
    }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.rgba(0, 0, 0, 0.15)
            }

            GradientStop {
                position: 0.4
                color: Qt.rgba(0, 0, 0, 0.25)
            }

            GradientStop {
                position: 0.78
                color: Qt.rgba(0, 0, 0, 0.92)
            }

            GradientStop {
                position: 1
                color: Theme.black
            }
        }
    }
}
