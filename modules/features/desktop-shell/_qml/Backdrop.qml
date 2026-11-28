import QtQuick
import QtQuick.Effects

Item {
    id: root

    property bool blurred: false

    Image {
        id: wallpaper

        anchors.fill: parent
        source: "file://" + Config.wallpaper
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: true
        visible: !root.blurred
    }

    MultiEffect {
        anchors.fill: wallpaper
        source: wallpaper
        visible: root.blurred
        blurEnabled: true
        blur: 1
        blurMax: 64
        autoPaddingEnabled: false
    }

    Rectangle {
        anchors.fill: parent
        visible: root.blurred
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.rgba(0, 0, 0, 0.35)
            }
            GradientStop {
                position: 1
                color: Qt.rgba(0, 0, 0, 0.65)
            }
        }
    }
}
