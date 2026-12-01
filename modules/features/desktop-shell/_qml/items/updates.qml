import QtQuick
import Quickshell
import qs

// Which machines are behind main, and updating them one at a time: plan,
// review the diff, apply. The strip shows only what needs attention.
BarItem {
    id: root

    readonly property var steps: ({
            evaluating: "Evaluating",
            building: "Building",
            diffing: "Diffing",
            waiting: "Waiting for your password",
            activating: "Activating",
            checking: "Checking"
        })
    readonly property string mode: {
        if (!Fleet.enabled || Fleet.status === null)
            return "";
        if (Fleet.active)
            return "running";
        if (Fleet.finished !== "")
            return "done";
        if (Fleet.failed || Fleet.error !== "")
            return "failed";
        if (Fleet.restart)
            return "restart";
        return Fleet.behind > 0 ? "behind" : "current";
    }
    // The strip keeps its last face while it folds away.
    property string face: ""

    function stepText(host) {
        if (Fleet.pending === host.name)
            return Fleet.pendingAction === "cancel" ? "Cancelling" : "Starting";
        return root.steps[host.run?.step] ?? "Working";
    }

    function ago(iso) {
        const minutes = Math.floor((clock.date - Date.parse(iso)) / 60000);
        if (isNaN(minutes))
            return "not checked yet";
        if (minutes < 1)
            return "checked just now";
        if (minutes < 60)
            return "checked " + minutes + " min ago";
        if (minutes < 1440)
            return "checked " + Math.floor(minutes / 60) + " h ago";
        return "checked " + Math.floor(minutes / 1440) + " d ago";
    }

    name: "updates"
    shown: mode !== ""
    viewWidth: 380

    onModeChanged: if (mode !== "")
        face = mode
    Component.onCompleted: face = mode
    onCurrentChanged: if (current)
        Fleet.refreshIfStale()

    SystemClock {
        id: clock

        enabled: root.current
        precision: SystemClock.Minutes
    }

    // Text that cross-fades when it changes: out quickly, then in, so the two
    // never show at once.
    component Swap: Label {
        id: swap

        property string value

        Component.onCompleted: text = value
        onValueChanged: change.restart()

        SequentialAnimation {
            id: change

            NumberAnimation {
                target: swap
                property: "opacity"
                to: 0
                duration: Theme.fadeOut
            }

            ScriptAction {
                script: swap.text = swap.value
            }

            NumberAnimation {
                target: swap
                property: "opacity"
                to: 1
                duration: Theme.fadeIn
                easing.type: Easing.OutCubic
            }
        }
    }

    component Spinner: Glyph {
        id: spinner

        property bool spinning: true

        font.pixelSize: 12
        code: 0xF0772
        onSpinningChanged: if (!spinning)
            rotation = 0

        RotationAnimation on rotation {
            running: spinner.spinning
            loops: Animation.Infinite
            from: 0
            to: 360
            duration: 900
        }
    }

    component Dot: Rectangle {
        id: dot

        property bool pulsing: false

        width: 7
        height: 7
        radius: 3.5
        onPulsingChanged: if (!pulsing)
            opacity = 1

        SequentialAnimation on opacity {
            running: dot.pulsing
            loops: Animation.Infinite

            NumberAnimation {
                to: 0.35
                duration: 700
                easing.type: Easing.InOutSine
            }

            NumberAnimation {
                to: 1
                duration: 700
                easing.type: Easing.InOutSine
            }
        }
    }

    // One of the strip's faces, faded in while it is the current one.
    component Face: Row {
        id: faceRow

        required property string kind

        anchors.verticalCenter: parent.verticalCenter
        spacing: 6
        opacity: 0

        Appear {
            target: faceRow
            shown: root.face === faceRow.kind
        }
    }

    // A button that morphs: its width springs to fit what it says, its colour
    // eases, and its words cross-fade. Empty, it folds to nothing.
    component Pill: Rectangle {
        id: pill

        property string text
        property int glyph: 0
        property bool spinning: false
        property color tint: Theme.text
        property color fill: Theme.track
        property bool interactive: true
        readonly property bool empty: text === "" && glyph === 0
        readonly property real target: empty ? 0 : (glyph !== 0 ? 14 + (text !== "" ? 6 : 0) : 0) + metrics.advanceWidth + (text !== "" ? 26 : 14)

        signal clicked

        width: target
        height: 26
        radius: 13
        clip: true
        color: interactive && enabled && (hover.hovered || activeFocus) ? Qt.lighter(fill, 1.5) : fill
        border.width: activeFocus ? 1 : 0
        border.color: Theme.focusRing
        opacity: empty ? 0 : enabled ? 1 : 0.4
        activeFocusOnTab: visible && interactive && enabled && !empty
        visible: width > 0.5
        Keys.onSpacePressed: pill.clicked()
        Keys.onReturnPressed: pill.clicked()

        Behavior on width {
            Spring {}
        }

        Behavior on color {
            ColorAnimation {
                duration: Theme.fast
            }
        }

        Behavior on opacity {
            Fade {}
        }

        TextMetrics {
            id: metrics

            font: label.font
            text: pill.text
        }

        Row {
            id: inside

            property int glyph: pill.glyph
            property bool spinning: pill.spinning

            anchors.centerIn: parent
            spacing: 6

            Spinner {
                anchors.verticalCenter: parent.verticalCenter
                visible: inside.glyph !== 0
                width: 14
                horizontalAlignment: Text.AlignHCenter
                color: pill.tint
                spinning: inside.spinning
                code: inside.glyph
            }

            Swap {
                id: label

                anchors.verticalCenter: parent.verticalCenter
                visible: text !== ""
                color: pill.tint
                font.pixelSize: 12
                font.weight: Font.Medium
                value: pill.text
            }
        }

        HoverHandler {
            id: hover

            enabled: pill.interactive
            cursorShape: pill.interactive && pill.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        }

        TapHandler {
            enabled: pill.interactive && pill.enabled && !pill.empty
            onTapped: pill.clicked()
        }
    }

    // How far a run has got: a thin bar that steps forward, with a sheen
    // running along it so a long step still reads as moving.
    component Progress: Rectangle {
        id: progress

        property real value: 0

        height: 2
        radius: 1
        color: Theme.track
        clip: true

        Rectangle {
            id: fill

            width: progress.width * Math.max(0.04, Math.min(1, progress.value))
            height: parent.height
            radius: parent.radius
            color: Theme.accent
            clip: true

            Behavior on width {
                Spring {
                    calm: true
                }
            }

            Rectangle {
                id: sheen

                width: 48
                height: parent.height
                gradient: Gradient {
                    orientation: Gradient.Horizontal

                    GradientStop {
                        position: 0
                        color: Qt.rgba(1, 1, 1, 0)
                    }

                    GradientStop {
                        position: 0.5
                        color: Qt.rgba(1, 1, 1, 0.6)
                    }

                    GradientStop {
                        position: 1
                        color: Qt.rgba(1, 1, 1, 0)
                    }
                }

                NumberAnimation on x {
                    running: progress.visible
                    loops: Animation.Infinite
                    from: -sheen.width
                    to: progress.width
                    duration: 1400
                    easing.type: Easing.InOutSine
                }
            }
        }
    }

    // The names of the packages a plan adds or removes, shown once its list
    // is expanded.
    component Names: Column {
        id: names

        property string title
        property var list: []
        property bool shown: false

        width: parent?.width ?? 0
        topPadding: 4
        spacing: 1
        visible: shown && list.length > 0

        Label {
            color: Theme.subtext
            font.pixelSize: 11
            text: names.title + " (" + names.list.length + ")"
        }

        Label {
            width: names.width
            wrapMode: Text.Wrap
            color: Theme.muted
            font.family: Theme.mono
            font.pixelSize: 11
            text: names.list.join("  ")
        }
    }

    // One machine: its name and state, the button that walks it through the
    // update, and below them the run's progress or the plan to review.
    component Host: Item {
        id: row

        required property string modelData
        readonly property var host: Fleet.host(modelData) ?? {
            name: modelData
        }
        readonly property var plan: host.plan ?? null
        readonly property bool checking: Fleet.live(host) && host.run?.action === "refresh"
        readonly property string phase: {
            if (host.state === "offline")
                return "offline";
            if (Fleet.pending === host.name)
                return "starting";
            if (Fleet.live(host) && host.run?.action !== "refresh")
                return host.run.action;
            if (Fleet.isFailed(host))
                return "failed";
            if (Fleet.finished === host.name)
                return "done";
            if (plan)
                return "ready";
            if (host.local && host.rebootNeeded)
                return "restart";
            if (host.state === "behind")
                return "behind";
            return "current";
        }
        readonly property bool working: phase === "starting" || phase === "plan" || phase === "apply"
        readonly property bool blocked: Fleet.busy && Fleet.running !== host.name && Fleet.pending !== host.name
        readonly property bool hasButton: ["behind", "ready", "failed", "restart"].includes(phase)
        property bool armed: false
        // The plan stays laid out while its card fades and folds away.
        property var shownPlan: null

        onPlanChanged: if (plan)
            shownPlan = plan
        Component.onCompleted: shownPlan = plan

        readonly property var stepList: host.run?.action === "apply" ? ["evaluating", "waiting", "activating", "checking"] : ["evaluating", "building", "diffing"]
        readonly property real stepValue: {
            if (phase === "starting")
                return 0.05;
            const i = stepList.indexOf(host.run?.step);
            return i < 0 ? 0.1 : (i + 0.6) / stepList.length;
        }

        readonly property string line: {
            switch (phase) {
            case "offline":
                return "offline";
            case "starting":
                return Fleet.pendingAction === "cancel" ? "dropping the plan" : Fleet.pendingAction === "apply" ? "starting the update" : "planning the update";
            case "plan":
                return host.run?.message || "planning the update";
            case "apply":
                return host.run?.message || "updating";
            case "failed":
                return host.run?.message || "the update failed";
            case "done":
                return "updated";
            case "ready":
                return plan.packages + " packages behind";
            case "restart":
                return "restart to finish";
            case "behind":
                return checking ? "checking…" : "behind main";
            }
            if (checking)
                return "checking…";
            if (host.error)
                return host.error;
            if (host.state === "unknown" || !host.state)
                return "not checked yet";
            return host.rebootNeeded ? "restart to finish" : "current";
        }
        readonly property color lineColor: {
            if (phase === "failed" || phase === "current" && host.error && !checking)
                return Theme.red;
            if (phase === "done")
                return Theme.green;
            if (phase === "restart" || phase === "current" && host.rebootNeeded)
                return Config.peach;
            return Theme.subtext;
        }

        onPhaseChanged: {
            armed = false;
            diff.expanded = false;
        }

        width: parent?.width ?? 0
        height: 46 + detail.height
        opacity: phase === "offline" ? 0.5 : 1

        Behavior on opacity {
            Fade {}
        }

        Timer {
            id: disarm

            interval: 3000
            running: row.armed
            onTriggered: row.armed = false
        }

        Column {
            x: 10
            y: 7
            width: row.width - x - actions.target - 18
            spacing: 2

            Label {
                width: parent.width
                font.pixelSize: 13
                font.weight: Font.DemiBold
                text: row.host.name
            }

            Swap {
                width: parent.width
                color: row.lineColor
                font.pixelSize: 11
                value: row.line + (row.blocked && row.hasButton ? "  ·  after " + (Fleet.running || Fleet.pending) : "")

                Behavior on color {
                    ColorAnimation {
                        duration: Theme.fast
                    }
                }
            }
        }

        Row {
            id: actions

            readonly property real target: main.target + (cancel.target > 0 ? cancel.target + 6 : 0)

            anchors.right: parent.right
            anchors.rightMargin: 6
            y: 10
            spacing: cancel.width > 0.5 ? 6 : 0
            layoutDirection: Qt.RightToLeft

            Pill {
                id: main

                enabled: !row.blocked
                interactive: row.hasButton
                text: {
                    switch (row.phase) {
                    case "behind":
                        return "Update";
                    case "ready":
                        return "Apply";
                    case "failed":
                        return "Retry";
                    case "restart":
                        return row.armed ? "Click again to restart" : "Restart";
                    case "starting":
                    case "plan":
                    case "apply":
                        return root.stepText(row.host);
                    }
                    return "";
                }
                glyph: row.working ? 0xF0772 : row.phase === "done" ? 0xF012C : 0
                spinning: row.working
                tint: {
                    switch (row.phase) {
                    case "behind":
                        return Theme.accent;
                    case "ready":
                        return Theme.black;
                    case "restart":
                        return row.armed ? Theme.black : Config.peach;
                    case "done":
                        return Theme.green;
                    case "failed":
                        return Theme.text;
                    }
                    return Theme.subtext;
                }
                fill: {
                    switch (row.phase) {
                    case "behind":
                        return Qt.alpha(Theme.accent, 0.16);
                    case "ready":
                        return Theme.accent;
                    case "restart":
                        return row.armed ? Config.peach : Qt.alpha(Config.peach, 0.16);
                    case "done":
                        return Qt.alpha(Theme.green, 0.16);
                    case "failed":
                        return Theme.track;
                    }
                    return "transparent";
                }
                onClicked: {
                    switch (row.phase) {
                    case "behind":
                        Fleet.plan(row.host.name);
                        break;
                    case "ready":
                        Fleet.apply(row.host.name);
                        break;
                    case "failed":
                        if (row.host.run?.action === "apply" && row.plan)
                            Fleet.apply(row.host.name);
                        else
                            Fleet.plan(row.host.name);
                        break;
                    case "restart":
                        if (row.armed)
                            Fleet.reboot();
                        else
                            row.armed = true;
                        break;
                    }
                }
            }

            Pill {
                id: cancel

                enabled: !row.blocked
                text: row.phase === "ready" ? "Cancel" : ""
                tint: Theme.subtext
                fill: "transparent"
                onClicked: Fleet.cancel(row.host.name)
            }
        }

        // Laid out at its final size and revealed by the row growing, so the
        // diff never reflows while it springs open.
        Item {
            id: detail

            readonly property real target: row.working ? progress.height + 10 : row.phase === "ready" ? diff.implicitHeight + 6 : 0

            y: 46
            width: row.width
            height: target
            clip: true

            Behavior on height {
                Spring {
                    calm: true
                }
            }

            Progress {
                id: progress

                x: 10
                y: 0
                width: parent.width - 20
                value: row.stepValue
                opacity: 0
                visible: opacity > 0

                Appear {
                    target: progress
                    shown: row.working
                }
            }

            Rectangle {
                id: diff

                readonly property var changes: row.shownPlan?.changes ?? []
                readonly property var added: row.shownPlan?.addedNames ?? []
                readonly property var removed: row.shownPlan?.removedNames ?? []
                readonly property int hidden: Math.max(0, changes.length - 8) + added.length + removed.length
                property bool expanded: false

                implicitHeight: diffColumn.implicitHeight + 20
                width: parent.width
                height: implicitHeight
                radius: 14
                color: Qt.rgba(1, 1, 1, 0.045)
                opacity: 0
                visible: opacity > 0

                Appear {
                    target: diff
                    shown: row.phase === "ready"
                }

                Column {
                    id: diffColumn

                    x: 12
                    y: 10
                    width: parent.width - 24
                    spacing: 3

                    // Expanded, the whole plan scrolls inside the card, so a
                    // long one never pushes the other machines off screen.
                    Flickable {
                        id: list

                        width: parent.width
                        height: Math.min(contentHeight, 260)
                        contentHeight: listColumn.implicitHeight
                        clip: true
                        interactive: contentHeight > height
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: listColumn

                            width: list.width
                            spacing: 3

                            Repeater {
                                model: diff.expanded ? diff.changes : diff.changes.slice(0, 8)

                                Row {
                                    required property var modelData

                                    width: listColumn.width
                                    spacing: 6

                                    Label {
                                        width: Math.min(implicitWidth, listColumn.width * 0.45)
                                        elide: Text.ElideNone
                                        wrapMode: Text.WrapAnywhere
                                        font.family: Theme.mono
                                        font.pixelSize: 11
                                        text: parent.modelData.name
                                    }

                                    Label {
                                        width: Math.min(implicitWidth, listColumn.width * 0.55 - 6)
                                        elide: Text.ElideNone
                                        wrapMode: Text.WrapAnywhere
                                        color: Theme.muted
                                        font.family: Theme.mono
                                        font.pixelSize: 11
                                        text: (parent.modelData.from ?? "new") + " → " + (parent.modelData.to ?? "removed")
                                    }
                                }
                            }

                            Names {
                                title: "added"
                                list: diff.added
                                shown: diff.expanded
                            }

                            Names {
                                title: "removed"
                                list: diff.removed
                                shown: diff.expanded
                            }
                        }
                    }

                    Label {
                        id: more

                        visible: diff.hidden > 0
                        color: moreHover.hovered || activeFocus ? Theme.text : Theme.muted
                        font.pixelSize: 11
                        font.underline: activeFocus
                        text: diff.expanded ? "show less" : "+" + diff.hidden + " more"
                        activeFocusOnTab: visible && row.phase === "ready"
                        Keys.onSpacePressed: diff.expanded = !diff.expanded
                        Keys.onReturnPressed: diff.expanded = !diff.expanded

                        HoverHandler {
                            id: moreHover

                            cursorShape: Qt.PointingHandCursor
                        }

                        TapHandler {
                            onTapped: diff.expanded = !diff.expanded
                        }
                    }

                    Label {
                        topPadding: 3
                        color: Theme.subtext
                        font.pixelSize: 11
                        text: (row.shownPlan?.added ?? 0) + " added  ·  " + (row.shownPlan?.removed ?? 0) + " removed"
                    }

                    Label {
                        width: parent.width
                        visible: row.shownPlan?.kernel ?? false
                        wrapMode: Text.Wrap
                        color: Config.peach
                        font.pixelSize: 11
                        text: "kernel changes: restart afterwards to finish"
                    }
                }
            }
        }
    }

    Item {
        anchors.verticalCenter: parent.verticalCenter
        implicitWidth: ({
                behind: behindFace,
                running: runningFace,
                failed: failedFace,
                restart: restartFace,
                done: doneFace,
                current: currentFace
            })[root.face]?.implicitWidth ?? 0
        implicitHeight: Theme.pill

        Face {
            id: currentFace

            kind: "current"

            Glyph {
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.muted
                font.pixelSize: 13
                code: 0xF005D
            }
        }

        Face {
            id: behindFace

            kind: "behind"

            Glyph {
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.accent
                font.pixelSize: 13
                code: 0xF005D
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 12
                font.weight: Font.DemiBold
                font.features: {
                    "tnum": 1
                }
                text: Fleet.behind
            }
        }

        Face {
            id: runningFace

            kind: "running"

            Dot {
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.accent
                pulsing: root.face === "running"
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 12
                text: Fleet.active ? Fleet.active.name + "  ·  " + root.stepText(Fleet.active).toLowerCase().replace("waiting for your password", "password") : ""
            }
        }

        Face {
            id: failedFace

            kind: "failed"

            Dot {
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.red
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 12
                text: Fleet.failed?.name ?? "updates"
            }
        }

        Face {
            id: restartFace

            kind: "restart"

            Glyph {
                anchors.verticalCenter: parent.verticalCenter
                color: Config.peach
                font.pixelSize: 13
                code: 0xF0709
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                color: Config.peach
                font.pixelSize: 12
                text: Fleet.restart?.local ? "restart" : (Fleet.restart?.name ?? "") + "  ·  restart"
            }
        }

        Face {
            id: doneFace

            kind: "done"

            Glyph {
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.green
                font.pixelSize: 13
                code: 0xF012C
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 12
                text: Fleet.finished
            }
        }
    }

    view: Column {
        spacing: 2

        Item {
            width: parent.width
            height: 26

            Label {
                x: 4
                anchors.verticalCenter: parent.verticalCenter
                font.pixelSize: 14
                font.weight: Font.DemiBold
                text: "Updates"
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                Swap {
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.muted
                    font.pixelSize: 11
                    value: Fleet.refreshing ? "checking for updates" : root.ago(Fleet.checkedAt) + (Fleet.rev ? "  ·  " + Fleet.rev.slice(0, 7) : "")
                }

                Rectangle {
                    id: refresh

                    width: 24
                    height: 24
                    radius: 12
                    color: refreshHover.hovered || activeFocus ? Theme.hover : "transparent"
                    border.width: activeFocus ? 1 : 0
                    border.color: Theme.focusRing
                    activeFocusOnTab: true
                    Keys.onSpacePressed: Fleet.refresh()
                    Keys.onReturnPressed: Fleet.refresh()

                    Glyph {
                        anchors.centerIn: parent
                        color: Fleet.refreshing ? Theme.accent : refreshHover.hovered ? Theme.text : Theme.muted
                        font.pixelSize: 13
                        code: 0xF0450

                        RotationAnimation on rotation {
                            running: Fleet.refreshing
                            loops: Animation.Infinite
                            from: 0
                            to: 360
                            duration: 900
                        }
                    }

                    HoverHandler {
                        id: refreshHover

                        cursorShape: Qt.PointingHandCursor
                    }

                    TapHandler {
                        onTapped: Fleet.refresh()
                    }
                }
            }
        }

        Label {
            x: 4
            width: parent.width - 8
            visible: Fleet.error !== ""
            wrapMode: Text.Wrap
            maximumLineCount: 3
            color: Theme.red
            font.pixelSize: 11
            text: Fleet.error
        }

        Repeater {
            model: ScriptModel {
                objectProp: "role"
                values: Fleet.groups
            }

            Column {
                id: group

                required property var modelData
                readonly property var live: Fleet.groups.find(g => g.role === modelData.role) ?? modelData

                width: parent.width

                Heading {
                    text: group.live.label
                }

                Repeater {
                    model: ScriptModel {
                        values: group.live.names
                    }

                    Host {}
                }
            }
        }
    }
}
