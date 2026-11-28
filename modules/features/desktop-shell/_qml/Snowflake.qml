import QtQuick

// The fully drawn NixOS snowflake from the boot splash, as white line art.
Item {
    id: root

    implicitWidth: 260
    implicitHeight: 260

    Image {
        id: art

        anchors.fill: parent
        source: "file://" + Config.snowflake
        sourceSize.width: 520
        sourceSize.height: 520
        smooth: true
        mipmap: true
        visible: false
    }

    ShaderEffect {
        anchors.fill: parent

        property var source: art

        fragmentShader: "shaders/luma.frag.qsb"
    }
}
