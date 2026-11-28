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
        blurMax: 48
        autoPaddingEnabled: false
    }
}
