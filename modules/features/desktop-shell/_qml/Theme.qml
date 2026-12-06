pragma Singleton

import QtQuick
import Quickshell

Singleton {
    readonly property color black: "#000000"
    readonly property color raised: "#0c0c0f"
    readonly property color line: Qt.rgba(1, 1, 1, 0.08)
    readonly property color hover: Qt.rgba(1, 1, 1, 0.07)
    readonly property color track: Qt.rgba(1, 1, 1, 0.1)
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

    // The windows' outer gap, so the islands line up with the windows' edges.
    // Above and below, a full gap read larger than the gap between windows
    // next to the 28 px pill, so the islands sit a pixel tighter there. The
    // bar reserves only what Hyprland's outer gap does not already add.
    readonly property int gap: Config.gap
    readonly property int edge: gap - 1
    readonly property int pill: 28
    readonly property int barBottom: edge + pill
    // How far below the bar an island can grow: the bar's window ends there.
    readonly property int islandRoom: 720
    readonly property int reserve: barBottom + edge - gap
    readonly property int radius: 22
    readonly property int pad: 14
    readonly property int itemPad: 8

    // One motion language for the bar. Sizes and positions spring, and a
    // spring retargeted mid-flight keeps its velocity, so moving between items
    // glides instead of restarting. Content cross-fades: the outgoing view
    // is gone before the incoming one arrives, so text never doubles.
    readonly property real spring: 3.5
    readonly property real damping: 0.32
    readonly property real calmSpring: 4.5
    readonly property real calmDamping: 0.5
    readonly property int fadeIn: 200
    readonly property int fadeOut: 80
    readonly property int fadeGap: 80
    readonly property int peekDelay: 90
    readonly property int leaveDelay: 350
    readonly property int alertTime: 1600
    readonly property int flashTime: 1300
    readonly property int settleTime: 900

    readonly property int fast: 160
    readonly property int smooth: 380
    readonly property real overshoot: 1.15

    function glyph(code) {
        return String.fromCodePoint(code);
    }
}
