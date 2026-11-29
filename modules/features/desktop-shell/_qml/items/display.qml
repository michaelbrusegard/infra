import QtQuick
import qs

// Screen brightness and the keyboard backlight. Keys and scrolling move them
// at once, shown inline in the pill; the write to the hardware catches up.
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

    flash: FlashLevel {
        glyph: root.flashKind === "keyboard" ? 0xF030C : 0xF00E0
        level: root.flashKind === "keyboard" ? Brightness.keyboard : Brightness.value
        value: root.flashKind === "keyboard" ? (Brightness.keyboardLevel === 0 ? "Off" : Brightness.keyboardLevel + "/" + Brightness.keyboardMax) : Math.round(Brightness.value * 100) + "%"
        off: root.flashKind === "keyboard" && Brightness.keyboardLevel === 0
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

        VolumeRow {
            width: parent.width
            visible: Brightness.keyboardAvailable
            mutable: false
            glyph: 0xF030C
            label: "Keyboard"
            level: Brightness.keyboard
            value: Brightness.keyboardLevel === 0 ? "Off" : Brightness.keyboardLevel + " / " + Brightness.keyboardMax
            onMoved: level => Brightness.setKeyboard(Math.round(level * Brightness.keyboardMax))
        }
    }
}
