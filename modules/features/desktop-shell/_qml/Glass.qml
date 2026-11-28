import QtQuick

// A slab of black glass over a Backdrop's captured texture. It needs to know
// where it sits on that backdrop, so anything that moves it without changing
// its own or its parent's position goes in `track`.
Item {
    id: root

    required property Backdrop backdrop

    property real radius: height / 2
    property real bezel: Math.min(height / 2, 14)
    property real thickness: 7
    property real frost: 3.2
    property real darkness: 0.74
    property real shine: 0.55
    property real shadow: 0
    property color rimColor: "white"
    property var track: null

    readonly property real pad: shadow > 0 ? 24 : 1
    readonly property point origin: {
        root.x;
        root.y;
        root.width;
        root.height;
        root.track;
        root.parent?.x;
        root.parent?.y;
        return root.mapToItem(root.backdrop, -root.pad, -root.pad);
    }

    Behavior on rimColor {
        ColorAnimation {
            duration: 240
        }
    }

    ShaderEffect {
        x: -root.pad
        y: -root.pad
        width: root.width + root.pad * 2
        height: root.height + root.pad * 2

        property var source: root.backdrop.texture
        property size itemSize: Qt.size(width, height)
        property size glassSize: Qt.size(root.width, root.height)
        property size sourceSize: Qt.size(root.backdrop.width, root.backdrop.height)
        property point sourceOffset: root.origin
        property real pad: root.pad
        property real radius: root.radius
        property real bezel: root.bezel
        property real thickness: root.thickness
        property real frost: root.frost
        property real darkness: root.darkness
        property real shine: root.shine
        property real shadow: root.shadow
        property color rimColor: root.rimColor

        fragmentShader: "shaders/glass.frag.qsb"
    }
}
