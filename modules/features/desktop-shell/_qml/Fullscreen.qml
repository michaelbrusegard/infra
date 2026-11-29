import QtQuick
import Quickshell
import Quickshell.Wayland

// A fullscreen window covers the bar, so a level changed from a key would
// show nowhere. While one does, this small surface on the overlay layer shows
// the same level in a pill of its own where the item sits in the bar. It
// takes no input and no keyboard, and unmaps once the pill has faded.
PanelWindow {
    id: root

    required property var bar

    readonly property Item item: bar.flashing
    readonly property bool wanted: item !== null && Wm.coversBar(bar.modelData)
    property real at: 0

    screen: bar.modelData
    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: Theme.barBottom
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    visible: wanted || pill.opacity > 0

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "desktop-shell-flash"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    mask: Region {}

    onItemChanged: if (item) {
        root.at = item.center;
        Wm.refresh();
    }

    Rectangle {
        id: pill

        readonly property real full: Theme.pill + 12 + (root.item?.flashWidth ?? 120)

        x: Math.round(Math.max(Theme.gap, Math.min(root.width - Theme.gap - width, root.at - width / 2)))
        y: Theme.edge
        width: root.wanted ? full : Theme.pill
        height: Theme.pill
        radius: height / 2
        color: Theme.black
        border.width: 1
        border.color: Theme.line
        opacity: 0
        clip: true

        Behavior on width {
            Spring {}
        }

        Appear {
            target: pill
            shown: root.wanted
            delay: 0
        }

        Loader {
            id: level

            x: 12
            width: pill.full - 24
            height: parent.height
            active: root.item !== null || pill.opacity > 0
            sourceComponent: root.item?.flash ?? null
            onLoaded: item.showGlyph = true
        }
    }
}
