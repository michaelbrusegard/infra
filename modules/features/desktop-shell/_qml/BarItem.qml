import QtQuick

// One thing in the bar. Its children are the compact view in the island's
// strip. Hovering shows `peek` under the strip; clicking pins it and adds
// `panel` below, until a click elsewhere or Escape. `demanding` holds the
// island on this item, `poke()` shows it for a moment, and an item that is not
// `shown` folds out of the strip.
Item {
    id: root

    required property Item island
    property string name
    property bool shown: true
    property bool demanding: false
    property bool pinOnClick: true
    property int viewWidth: 280
    property Component peek
    property Component panel
    default property alias content: compact.data

    readonly property bool current: island.current === root
    readonly property bool pinned: current && island.pinned
    readonly property real center: island.stripLeft + (parent ? parent.x : 0) + width / 2
    readonly property alias stage: stage
    property bool born: false

    signal tapped(int button)
    signal scrolled(real steps)

    function poke() {
        island.poke(root);
    }

    width: born && shown ? compact.implicitWidth + Theme.itemPad * 2 : 0
    height: Theme.pill
    visible: width > 0.5
    clip: true

    // Views are made the first time they are needed and kept, so showing
    // them again costs nothing.
    onCurrentChanged: if (current)
        peekLoader.made = true
    onPinnedChanged: if (pinned)
        panelLoader.made = true

    Component.onCompleted: {
        born = true;
        island.register(root);
    }
    Component.onDestruction: island.unregister(root)

    Behavior on width {
        Spring {}
    }

    HoverHandler {
        onHoveredChanged: root.island.hover(root, hovered)
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            root.tapped(mouse.button);
            if (root.pinOnClick)
                root.island.toggle(root);
        }
        onWheel: wheel => root.scrolled(wheel.angleDelta.y / 120)
    }

    Row {
        id: compact

        anchors.centerIn: parent
        spacing: 6
        opacity: !root.shown ? 0 : root.island.current && !root.current ? 0.45 : 1

        Behavior on opacity {
            Fade {}
        }
    }

    // The expansion lives in the island's canvas, which the island's shape
    // clips. It lays out at its final width, so the shape reveals it as it
    // grows instead of the text reflowing every frame.
    FocusScope {
        id: stage

        readonly property real targetHeight: 6 + peekHolder.height + panelHolder.height + Theme.pad
        readonly property bool wanted: root.current

        // Up and down walk the controls like Tab and Shift+Tab.
        function walk(forward) {
            const from = stage.Window.window?.activeFocusItem ?? stage;
            const next = from.nextItemInFocusChain(forward);
            if (next)
                next.forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
        }

        parent: root.island.canvas
        x: root.island.stageX(root)
        y: Theme.gap + Theme.pill
        width: root.island.stageWidth(root)
        height: targetHeight
        opacity: 0
        visible: opacity > 0
        transform: Translate {
            y: stage.wanted ? 0 : -6

            Behavior on y {
                Spring {}
            }
        }

        Appear {
            target: stage
            shown: stage.wanted
        }

        Keys.onEscapePressed: root.island.close()
        Keys.onLeftPressed: root.island.bar.step(root, -1)
        Keys.onRightPressed: root.island.bar.step(root, 1)
        Keys.onUpPressed: stage.walk(false)
        Keys.onDownPressed: stage.walk(true)

        Item {
            id: peekHolder

            x: Theme.pad
            y: 6
            width: stage.width - Theme.pad * 2
            height: peekLoader.height

            Loader {
                id: peekLoader

                property bool made: false

                width: parent.width
                focus: !root.pinned || !root.panel
                active: made
                sourceComponent: root.peek
            }
        }

        // Height goes to zero at once when the panel closes, so the shape
        // starts shrinking while the panel fades inside it.
        Item {
            id: panelHolder

            x: Theme.pad
            y: peekHolder.y + peekHolder.height
            width: peekHolder.width
            height: root.pinned && root.panel ? panelLoader.height + 12 : 0
            opacity: 0
            visible: opacity > 0

            Appear {
                target: panelHolder
                shown: root.pinned
                delay: 0
            }

            Rectangle {
                y: 5
                width: parent.width
                height: 1
                color: Theme.line
            }

            Loader {
                id: panelLoader

                property bool made: false

                y: 12
                width: parent.width
                focus: root.pinned
                active: made
                sourceComponent: root.panel
            }
        }
    }
}
