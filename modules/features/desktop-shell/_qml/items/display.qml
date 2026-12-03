import QtQuick
import qs

// Screen brightness. Keys and scrolling move it at once, shown inline in the
// pill; the write to the hardware catches up.
BarItem {
    id: root

    name: "display"
    shown: Brightness.available
    viewWidth: 260

    onCurrentChanged: if (current)
        Brightness.refresh()
    onScrolled: steps => Brightness.step(steps * 0.05)

    Glyph {
        anchors.verticalCenter: parent.verticalCenter
        code: Brightness.value > 0.5 ? 0xF00E0 : 0xF00DE
    }

    flash: FlashLevel {
        glyph: 0xF00E0
        level: Brightness.value
        value: Math.round(Brightness.value * 100) + "%"
    }

    view: Column {
        spacing: 8

        VolumeRow {
            width: parent.width
            visible: Brightness.available
            mutable: false
            glyph: 0xF00E0
            label: "Display"
            level: Brightness.value
            onMoved: level => Brightness.set(level)
        }
    }
}
