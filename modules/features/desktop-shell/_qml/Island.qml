import QtQuick
import Quickshell
import Quickshell.Services.SystemTray

// One region of the bar: a black pill holding its items, which grows into
// the expansion of the item that is hovered, pinned, demanding or poked.
Item {
    id: root

    required property var bar
    required property string side
    required property var names

    property var items: []
    property Item active: null
    property Item alerting: null

    readonly property bool pinned: bar.openItem !== null && bar.openItem.island === root
    readonly property Item demanding: items.find(i => i.demanding) ?? null
    readonly property Item current: pinned ? bar.openItem : demanding ?? alerting ?? active
    readonly property bool inside: hover.hovered
    readonly property alias strip: strip
    readonly property alias canvas: canvas
    readonly property alias shape: shape

    readonly property real stripLeft: side === "left" ? Theme.gap : side === "right" ? width - Theme.gap - strip.width : Math.round((width - strip.width) / 2)
    readonly property real stripRight: stripLeft + strip.width

    function register(item) {
        root.items = root.items.concat([item]);
    }

    function unregister(item) {
        root.items = root.items.filter(i => i !== item);
        if (root.active === item)
            root.active = null;
        if (root.alerting === item)
            root.alerting = null;
        if (root.bar.openItem === item)
            root.bar.openItem = null;
    }

    // An expansion fills the island: it is at least as wide as the strip and
    // covers it. The left island grows rightwards, the right one leftwards,
    // the middle one from its centre.
    function stageWidth(item) {
        return Math.max(item.viewWidth + Theme.pad * 2, strip.width);
    }

    function stageX(item) {
        const w = stageWidth(item);
        if (side === "left")
            return stripLeft;
        if (side === "right")
            return stripRight - w;
        return Math.round(stripLeft + strip.width / 2 - w / 2);
    }

    // Moving onto an item waits a beat, so the pointer passing over the bar
    // does not open it, and sliding across neighbours does not flicker.
    function hover(item, on) {
        if (!on) {
            if (intent.item === item)
                intent.stop();
            return;
        }
        intent.item = item;
        intent.interval = root.current ? Theme.peekDelay / 2 : Theme.peekDelay;
        intent.restart();
    }

    function pin(item) {
        root.active = item;
        root.alerting = null;
        root.bar.openItem = item;
    }

    function toggle(item) {
        if (root.bar.openItem === item)
            root.bar.openItem = null;
        else
            root.pin(item);
    }

    function close() {
        if (root.pinned)
            root.bar.openItem = null;
        if (!root.inside)
            root.active = null;
    }

    // After a menu entry runs: collapse even with the pointer still inside.
    function dismiss() {
        if (root.pinned)
            root.bar.openItem = null;
        root.alerting = null;
        root.active = null;
    }

    function poke(item) {
        if (root.pinned || !root.bar.focused)
            return;
        root.alerting = item;
        alert.restart();
    }

    anchors.fill: parent

    onInsideChanged: {
        if (inside) {
            leave.stop();
            if (root.alerting && !root.active)
                root.active = root.alerting;
        } else if (!root.pinned) {
            intent.stop();
            leave.restart();
        }
    }
    onPinnedChanged: if (!pinned && !inside)
        leave.restart()

    Timer {
        id: intent

        property Item item: null

        onTriggered: {
            root.alerting = null;
            root.active = item;
            if (root.pinned && root.bar.openItem !== item && !root.bar.openItem.demanding)
                root.bar.openItem = item;
        }
    }

    Timer {
        id: leave

        interval: Theme.leaveDelay
        onTriggered: if (!root.inside && !root.pinned)
            root.active = null
    }

    Timer {
        id: alert

        interval: Theme.alertTime
        onTriggered: {
            if (root.inside && !root.active)
                root.active = root.alerting;
            root.alerting = null;
        }
    }

    // The shape follows the strip exactly, which already eases as items come
    // and go, and springs out to the current expansion around it.
    QtObject {
        id: box

        readonly property Item target: root.current
        property real left: target ? root.stageX(target) : root.stripLeft
        property real right: target ? root.stageX(target) + root.stageWidth(target) : root.stripRight
        property real bottom: target ? target.stage.y + target.stage.targetHeight : Theme.gap + Theme.pill

        Behavior on left {
            Spring {}
        }

        Behavior on right {
            Spring {}
        }

        Behavior on bottom {
            Spring {}
        }
    }

    // Everything sits inside the shape so its hover covers the whole island.
    // The strip and the canvas keep bar coordinates while the shape moves.
    Rectangle {
        id: shape

        x: Math.min(root.stripLeft, box.left)
        y: Theme.gap
        width: Math.max(root.stripRight, box.right) - x
        height: Math.max(Theme.gap + Theme.pill, box.bottom) - y
        radius: Math.min(height / 2, Theme.radius)
        visible: strip.width > strip.leftPadding + strip.rightPadding + 0.5 || root.current !== null
        color: Theme.black
        border.width: 1
        border.color: Theme.line

        HoverHandler {
            id: hover
        }

        Item {
            id: clip

            x: 1
            y: 1
            width: shape.width - 2
            height: shape.height - 2
            clip: true

            Item {
                id: canvas

                x: -shape.x - 1
                y: -shape.y - 1
                width: root.width
                height: root.height
            }
        }

        Row {
            id: strip

            x: root.stripLeft - shape.x
            leftPadding: 4
            rightPadding: 4

            Repeater {
                model: ScriptModel {
                    values: Array.from(root.names).reduce((all, n) => all.concat(n === "tray" ? SystemTray.items.values : [n]), [])
                }

                Loader {
                    required property var modelData

                    Component.onCompleted: {
                        const tray = typeof modelData !== "string";
                        const props = {
                            island: root
                        };
                        if (tray)
                            props.entry = modelData;
                        setSource("items/" + (tray ? "tray" : modelData) + ".qml", props);
                    }
                }
            }
        }
    }
}
