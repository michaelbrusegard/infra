import QtQuick

// The wallpaper, cropped to fill the screen. With `capture` it is also drawn
// into a mipmapped texture for Glass to bend; with `shown` off it is only
// drawn there, which is how the bar gets the wallpaper under its pills.
Item {
    id: root

    property bool shown: true
    property bool capture: false
    property real screenHeight: height
    readonly property alias texture: captured

    clip: true

    Item {
        id: content

        width: root.width
        height: root.height
        clip: true

        Image {
            width: root.width
            height: root.screenHeight
            source: "file://" + Config.wallpaper
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
        }
    }

    ShaderEffectSource {
        id: captured

        anchors.fill: content
        sourceItem: root.capture ? content : null
        hideSource: !root.shown
        mipmap: true
        visible: false
    }
}
