pragma Singleton

import QtQuick
import Quickshell

Singleton {
    readonly property color black: "#000000"
    readonly property color raised: "#0c0c0f"
    readonly property color line: Qt.rgba(1, 1, 1, 0.08)
    readonly property color text: Config.text
    readonly property color subtext: Config.subtext0
    readonly property color muted: Config.overlay0
    readonly property color accent: Config.accent
    readonly property color red: Config.red
    readonly property color green: Config.green
    readonly property color yellow: Config.yellow
    readonly property color focusRing: Qt.rgba(1, 1, 1, 0.55)

    readonly property string font: "Geist"
    readonly property string mono: "GeistMono Nerd Font"
    readonly property string iconFont: "GeistMono Nerd Font"

    readonly property int gap: 6
    readonly property int pill: 28
    readonly property int barHeight: gap + pill

    readonly property int fast: 160
    readonly property int smooth: 380
    readonly property real overshoot: 1.15

    function glyph(code) {
        return String.fromCodePoint(code);
    }
}
