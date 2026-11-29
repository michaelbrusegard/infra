import QtQuick

// The one-line view of a level that just changed: its icon, a thin bar and
// the value. Without a level it shows a label and the value instead.
Item {
    id: root

    property int glyph
    property real level: -1
    property string label
    property string value
    property bool off: false

    Glyph {
        id: icon

        anchors.verticalCenter: parent.verticalCenter
        width: 18
        horizontalAlignment: Text.AlignHCenter
        color: root.off ? Theme.muted : Theme.text
        code: root.glyph
    }

    Meter {
        anchors.verticalCenter: parent.verticalCenter
        x: icon.width + 10
        width: parent.width - x - number.width - 10
        visible: root.level >= 0
        value: root.level
        tint: root.off ? Theme.muted : Theme.text
    }

    Label {
        anchors.verticalCenter: parent.verticalCenter
        x: icon.width + 10
        width: parent.width - x - number.width - 10
        visible: root.level < 0
        font.pixelSize: 12
        font.weight: Font.Medium
        text: root.label
    }

    Label {
        id: number

        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 40
        horizontalAlignment: Text.AlignRight
        color: root.off ? Theme.muted : Theme.subtext
        font.pixelSize: 12
        font.weight: Font.DemiBold
        font.features: {
            "tnum": 1
        }
        text: root.value
    }
}
