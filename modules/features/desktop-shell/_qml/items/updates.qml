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
            copying: "Copying",
            diffing: "Diffing",
            waiting: "Waiting for your password",
            locking: "Locking",
            switching: "Switching",
            confirming: "Confirming",
            "rolling-back": "Rolling back",
            activating: "Activating",
            checking: "Checking",
            draining: "Moving pods off",
            restarting: "Restarting",
            waking: "Waking",
            rebuilding: "Waiting for storage",
            settling: "Settling",
            queued: "Queued"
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
        if (Fleet.restartHere)
            return "restart";
        return Fleet.behind > 0 ? "behind" : "current";
    }
    // The strip keeps its last face while it folds away.
    property string face: ""

    function stepText(unit) {
        if (Fleet.queued?.name === unit.name)
            return "Queued";
        if (Fleet.pending === unit.name)
            return Fleet.pendingAction === "cancel" ? "Cancelling" : "Starting";
        return root.steps[unit.run?.step] ?? "Working";
    }

    function span(iso) {
        const minutes = Math.max(1, Math.floor((clock.date - Date.parse(iso)) / 60000));
        if (minutes < 60)
            return minutes + " min";
        if (minutes < 1440)
            return Math.floor(minutes / 60) + " h";
        return Math.floor(minutes / 1440) + " d";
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

    // One plan to review: the version changes, with the full list of names a
    // click away, and the kernel note. `title` names the node it is for when
    // a cluster's nodes differ.
    component PlanBody: Column {
        id: body

        property string title
        property var plan: null
        property bool expanded: false
        property bool focusable: false
        readonly property var changes: plan?.changes ?? []
        readonly property var added: plan?.addedNames ?? []
        readonly property var removed: plan?.removedNames ?? []
        readonly property int hidden: Math.max(0, changes.length - 8) + added.length + removed.length

        signal toggled

        width: parent?.width ?? 0
        spacing: 3

        Label {
            visible: body.title !== ""
            bottomPadding: 2
            font.pixelSize: 11
            font.weight: Font.DemiBold
            text: body.title
        }

        // Expanded, the whole plan scrolls inside the card, so a long one
        // never pushes the other machines off screen.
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
                    model: body.expanded ? body.changes : body.changes.slice(0, 8)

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
                    list: body.added
                    shown: body.expanded
                }

                Names {
                    title: "removed"
                    list: body.removed
                    shown: body.expanded
                }
            }
        }

        Label {
            visible: body.hidden > 0
            color: moreHover.hovered || activeFocus ? Theme.text : Theme.muted
            font.pixelSize: 11
            font.underline: activeFocus
            text: body.expanded ? "show less" : "+" + body.hidden + " more"
            activeFocusOnTab: visible && body.focusable
            Keys.onSpacePressed: body.toggled()
            Keys.onReturnPressed: body.toggled()

            HoverHandler {
                id: moreHover

                cursorShape: Qt.PointingHandCursor
            }

            TapHandler {
                onTapped: body.toggled()
            }
        }

        Label {
            topPadding: 3
            color: Theme.subtext
            font.pixelSize: 11
            text: (body.plan?.added ?? 0) + " added  ·  " + (body.plan?.removed ?? 0) + " removed"
        }

        Label {
            width: parent.width
            visible: body.plan?.kernel ?? false
            wrapMode: Text.Wrap
            color: Config.peach
            font.pixelSize: 11
            text: "kernel changes: restart afterwards to finish"
        }
    }

    // A cluster node: its name, and a dot for where it stands.
    component Node: Row {
        id: node

        required property var modelData
        // Within the cluster's run, a node that has finished reads as done.
        property bool during: false
        readonly property string where: {
            const n = modelData;
            if (Fleet.live(n))
                return n.run.step === "queued" ? "queued" : "working";
            if (Fleet.isFailed(n))
                return "failed";
            if (during && n.run?.step === "done")
                return "done";
            if (n.state === "offline")
                return "offline";
            if (n.state === "behind" || n.plan)
                return "behind";
            return "current";
        }

        spacing: 5

        Dot {
            anchors.verticalCenter: parent.verticalCenter
            pulsing: node.where === "working"
            color: ({
                    working: Theme.accent,
                    behind: Theme.accent,
                    failed: Theme.red,
                    done: Theme.green,
                    current: Theme.muted
                })[node.where] ?? "transparent"
            border.width: color.a === 0 ? 1 : 0
            border.color: Theme.muted

            Behavior on color {
                ColorAnimation {
                    duration: Theme.fast
                }
            }
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            color: node.where === "working" ? Theme.text : node.where === "offline" ? Theme.muted : Theme.subtext
            font.pixelSize: 11
            text: node.modelData.name
        }
    }

    // One machine, or a cluster as one: its name and state, the button that
    // walks it through the update, and below them the run's progress or the
    // plan to review.
    component Host: Item {
        id: row

        required property string modelData
        readonly property var host: Fleet.unit(modelData) ?? {
            name: modelData
        }
        readonly property bool cluster: host.role === "cluster"
        readonly property var nodes: host.nodes ?? []
        readonly property var plan: host.plan ?? null
        readonly property bool checking: Fleet.refreshing
        readonly property string phase: {
            if (host.state === "offline")
                return "offline";
            if (Fleet.pending === host.name)
                return "starting";
            if (Fleet.live(host))
                return host.run.action === "restart" ? "restarting" : host.run.action;
            if (Fleet.isFailed(host))
                return "failed";
            if (Fleet.finished === host.name)
                return "done";
            if (host.state === "asleep")
                return "asleep";
            if (plan)
                return "ready";
            // Another machine restarts once there is nothing left to apply.
            if (host.rebootNeeded && (host.local || host.state !== "behind"))
                return "restart";
            if (host.state === "behind")
                return "behind";
            return "current";
        }
        readonly property bool working: ["starting", "plan", "apply", "restarting", "wake"].includes(phase)
        readonly property bool blocked: Fleet.busy && Fleet.running !== host.name && Fleet.pending !== host.name
        readonly property string refused: Fleet.refused?.name === host.name ? Fleet.refused.text : ""
        readonly property string lockedBy: host.lockedBy ?? ""
        // A switch that failed and could not switch back either leaves the
        // machine for a person to look at before anything else runs on it.
        readonly property string attention: {
            const n = cluster ? nodes.find(n => n.attention) : host.attention ? host : null;
            return n ? (cluster ? n.name + " needs a hand: " : "needs a hand: ") + n.attention : "";
        }
        // Why the machine cannot be planned, applied or restarted from here
        // right now. A cluster moves only with all of its nodes.
        readonly property string stop: {
            if (attention !== "")
                return attention;
            if (lockedBy !== "")
                return "updating from " + lockedBy;
            const away = nodes.filter(n => n.state === "offline").map(n => n.name);
            return away.length > 0 && phase !== "offline" ? away.join(" and ") + " offline" : "";
        }
        readonly property bool hasButton: ["behind", "ready", "failed", "restart", "asleep"].includes(phase)
        // What Retry does after a failure: whatever the machine needs now,
        // which is not always the action that failed.
        readonly property string retry: {
            if (host.state === "asleep")
                return "wake";
            if (plan)
                return "apply";
            if (host.state !== "behind" && host.rebootNeeded)
                return "restart";
            return "plan";
        }
        property bool armed: false
        readonly property var planned: nodes.filter(n => n.plan)
        // A failed row keeps its plans in view, since Retry applies them.
        readonly property bool showsPlans: plans.length > 0 && (phase === "ready" || phase === "failed")
        // The plans to review. A cluster's nodes show one diff when their
        // plans are the same, and each node's in turn when they are not, so
        // Apply never approves a change the card did not show. A cluster
        // that failed to plan some nodes still shows the plans it has.
        readonly property var plans: {
            if (!cluster)
                return plan ? [
                    {
                        title: "",
                        plan: plan
                    }
                ] : [];
            if (planned.length === 0)
                return [];
            const key = p => JSON.stringify([p.packages, p.added, p.removed, p.kernel, p.changes, p.addedNames, p.removedNames]);
            if (planned.every(n => key(n.plan) === key(planned[0].plan)))
                return [
                    {
                        title: "",
                        plan: planned[0].plan
                    }
                ];
            return planned.map(n => ({
                        title: n.name,
                        plan: n.plan
                    }));
        }
        // The plans stay laid out while their card fades and folds away.
        property var shownPlans: []
        // The titles of the plans whose full list is open.
        property var open: []

        onPlansChanged: if (plans.length > 0)
            shownPlans = plans
        Component.onCompleted: shownPlans = plans

        // Which node of a cluster the run is on, counted from one.
        readonly property int nodeIndex: Math.max(0, nodes.findIndex(n => n.name === host.run?.node))
        readonly property string where: cluster && host.run?.node ? host.run.node + "  ·  " + (nodeIndex + 1) + " of " + nodes.length : ""
        readonly property var stepList: {
            switch (host.run?.action) {
            case "apply":
                return host.local ? ["evaluating", "waiting", "activating", "checking"] : ["locking", "switching", "confirming", "checking", "rebuilding"];
            case "restart":
                return cluster ? ["locking", "draining", "restarting", "settling", "rebuilding"] : ["locking", "restarting", "settling", "rebuilding"];
            case "wake":
                return ["waking"];
            }
            return ["evaluating", "building", "copying", "diffing"];
        }
        // A step the list does not know holds the bar where it was.
        property real held: 0.1
        readonly property real stepValue: {
            if (phase === "starting")
                return 0.05;
            const i = stepList.indexOf(host.run?.step);
            if (i < 0)
                return held;
            const within = (i + 0.6) / stepList.length;
            return cluster ? (nodeIndex + within) / Math.max(1, nodes.length) : within;
        }
        onStepValueChanged: held = stepValue

        readonly property string line: {
            if (refused !== "" && !working)
                return refused;
            const message = host.run?.message ?? "";
            const during = (fallback => where !== "" ? where + (message ? "  ·  " + message : "") : message || fallback);
            switch (phase) {
            case "offline":
                return "offline";
            case "starting":
                if (Fleet.queued?.name === host.name)
                    return "waiting for the check to finish";
                return ({
                        cancel: "dropping the plan",
                        apply: "starting the update",
                        restart: "starting the restart",
                        wake: "waking it up"
                    })[Fleet.pendingAction] ?? "planning the update";
            case "plan":
                return during("planning the update");
            case "apply":
                return during("updating");
            case "restarting":
                return during("restarting");
            case "wake":
                return during("waking it up, which can take a couple of minutes");
            case "asleep":
                return "asleep";
            case "failed":
                return (cluster && host.run?.node ? host.run.node + ": " : "") + (message || ({
                            restart: "the restart failed",
                            wake: "it did not wake up"
                        })[host.run?.action] || "the update failed");
            case "done":
                return Fleet.finishedAction === "restart" ? "restarted" : "updated";
            case "ready":
                {
                    const counts = planned.length > 0 ? planned.map(n => n.plan.packages) : [plan.packages];
                    const low = Math.min(...counts), high = Math.max(...counts);
                    return (low === high ? low : low + "–" + high) + " packages behind";
                }
            case "restart":
                return host.local ? "restart to finish" : "new kernel on the next restart";
            case "behind":
                return "behind main";
            }
            if (host.error)
                return host.error;
            if (host.state === "unknown" || !host.state)
                return checking ? "checking…" : "not checked yet";
            return "current";
        }
        // What the last check saw: the kernel it runs and the one a restart
        // boots, uptime, its last switch, how full /nix is, failed services.
        readonly property string facts: {
            const f = host.facts;
            if (!f || phase === "offline" || phase === "asleep")
                return "";
            const tint = (color, text) => "<font color=\"" + color + "\">" + text + "</font>";
            const parts = [];
            if (f.kernel)
                parts.push(f.nextKernel ? f.kernel + " → " + f.nextKernel : f.kernel);
            if (f.upSince)
                parts.push("up " + root.span(f.upSince));
            if (f.updatedAt)
                parts.push("updated " + root.span(f.updatedAt) + " ago");
            if (f.disk > 0)
                parts.push(f.disk >= 85 ? tint(f.disk >= 95 ? Theme.red : Config.peach, "disk " + f.disk + "%") : "disk " + f.disk + "%");
            const failed = f.failed.map(u => u.replace(/\.service$/, ""));
            if (failed.length > 0)
                parts.push(tint(Theme.red, failed.length > 2 ? failed.length + " services failed" : failed.join(", ") + " failed"));
            return parts.join("  ·  ");
        }
        readonly property color lineColor: {
            if (attention !== "" || refused !== "" && !working)
                return Theme.red;
            if (stop !== "" && !working)
                return Theme.subtext;
            if (phase === "failed" || phase === "current" && host.error)
                return Theme.red;
            if (phase === "done")
                return Theme.green;
            if (phase === "restart" && host.local)
                return Config.peach;
            return Theme.subtext;
        }
        // Which nodes one shared diff stands for.
        readonly property string scope: {
            if (!cluster || shownPlans.length !== 1 || planned.length === 0)
                return "";
            if (planned.length === nodes.length)
                return "same on all " + nodes.length + " nodes";
            return "on " + planned.map(n => n.name).join(" and ");
        }

        onPhaseChanged: {
            armed = false;
            open = [];
            if (!working)
                held = 0.1;
        }

        width: parent?.width ?? 0
        // The name and line, which grow when a long line wraps.
        readonly property real head: Math.max(46, info.y + info.implicitHeight + 6)

        height: head + nodeLine.height + detail.height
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
            id: info

            x: 10
            y: 7
            width: row.width - x - actions.target - 18
            spacing: 2

            Row {
                width: parent.width
                spacing: 6

                Label {
                    id: title

                    width: Math.min(implicitWidth, parent.width - (here.visible ? here.implicitWidth + 6 : 0))
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    text: row.host.name
                }

                Label {
                    id: here

                    anchors.baseline: title.baseline
                    visible: row.host.local ?? false
                    color: Theme.muted
                    font.pixelSize: 11
                    text: "this machine"
                }
            }

            Swap {
                width: parent.width
                wrapMode: row.attention !== "" ? Text.Wrap : Text.NoWrap
                maximumLineCount: 3
                color: row.lineColor
                font.pixelSize: 11
                value: row.stop !== "" && (row.attention !== "" || !row.working) ? row.stop : row.line + (row.blocked && row.hasButton ? "  ·  after " + (Fleet.running || Fleet.pending) : "")

                Behavior on color {
                    ColorAnimation {
                        duration: Theme.fast
                    }
                }
            }

            Label {
                width: parent.width
                visible: text !== ""
                textFormat: Text.StyledText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                color: Theme.muted
                font.pixelSize: 10
                text: row.facts
            }
        }

        Row {
            id: actions

            readonly property real target: main.target + (cancel.target > 0 ? cancel.target + 6 : 0) + (alsoRestart.target > 0 ? alsoRestart.target + 6 : 0)

            anchors.right: parent.right
            anchors.rightMargin: 6
            y: 10
            spacing: 6
            layoutDirection: Qt.RightToLeft

            Pill {
                id: main

                enabled: !row.blocked && row.stop === ""
                interactive: row.hasButton
                text: {
                    switch (row.phase) {
                    case "behind":
                        return "Update";
                    case "ready":
                        return "Apply";
                    case "failed":
                        return row.retry === "plan" ? "Plan again" : "Retry";
                    case "restart":
                        return row.armed ? "Click again to restart" : row.cluster ? "Restart one at a time" : "Restart";
                    case "asleep":
                        return "Wake";
                    case "starting":
                    case "plan":
                    case "apply":
                    case "restarting":
                    case "wake":
                        return root.stepText(row.host);
                    }
                    return "";
                }
                glyph: row.working ? 0xF0772 : row.phase === "done" ? 0xF012C : 0
                spinning: row.working
                tint: {
                    switch (row.phase) {
                    case "behind":
                    case "asleep":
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
                    case "asleep":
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
                    case "asleep":
                        Fleet.wake(row.host.name);
                        break;
                    case "failed":
                        if (row.retry === "wake")
                            Fleet.wake(row.host.name);
                        else if (row.retry === "restart")
                            Fleet.restart(row.host.name);
                        else if (row.retry === "apply")
                            Fleet.apply(row.host.name);
                        else
                            Fleet.plan(row.host.name);
                        break;
                    case "restart":
                        if (!row.armed)
                            row.armed = true;
                        else if (row.host.local)
                            Fleet.reboot();
                        else
                            Fleet.restart(row.host.name);
                        break;
                    }
                }
            }

            Pill {
                id: cancel

                enabled: !row.blocked && row.lockedBy === ""
                text: row.phase === "ready" || row.phase === "failed" && row.plans.length > 0 ? "Cancel" : ""
                tint: Theme.subtext
                fill: "transparent"
                onClicked: Fleet.cancel(row.host.name)
            }

            // Every push to main leaves the machines behind, so a pending
            // restart is offered beside the update instead of after it.
            Pill {
                id: alsoRestart

                readonly property bool shown: !row.host.local && row.host.rebootNeeded && (row.phase === "behind" || row.phase === "ready")

                enabled: !row.blocked && row.stop === ""
                text: shown ? (row.armed ? "Click again" : "Restart") : ""
                tint: row.armed ? Theme.black : Config.peach
                fill: row.armed ? Config.peach : Qt.alpha(Config.peach, 0.16)
                onClicked: {
                    if (!row.armed)
                        row.armed = true;
                    else
                        Fleet.restart(row.host.name);
                }
            }
        }

        Row {
            id: nodeLine

            x: 10
            y: row.head - 2
            height: row.cluster ? 22 : 0
            spacing: 12
            visible: row.cluster

            Repeater {
                model: row.nodes

                Node {
                    anchors.verticalCenter: parent?.verticalCenter
                    during: row.working
                }
            }
        }

        // Laid out at its final size and revealed by the row growing, so the
        // diff never reflows while it springs open.
        Item {
            id: detail

            readonly property real target: row.working ? progress.height + 10 : row.showsPlans ? diff.implicitHeight + 6 : 0

            y: row.head + nodeLine.height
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

                implicitHeight: diffColumn.implicitHeight + 20
                width: parent.width
                height: implicitHeight
                radius: 14
                color: Qt.rgba(1, 1, 1, 0.045)
                opacity: 0
                visible: opacity > 0

                Appear {
                    target: diff
                    shown: row.showsPlans
                }

                Column {
                    id: diffColumn

                    x: 12
                    y: 10
                    width: parent.width - 24
                    spacing: 3

                    Column {
                        width: parent.width
                        spacing: 12

                        Repeater {
                            model: row.shownPlans

                            PlanBody {
                                required property var modelData

                                title: modelData.title
                                plan: modelData.plan
                                expanded: row.open.includes(modelData.title)
                                focusable: row.showsPlans
                                onToggled: row.open = expanded ? row.open.filter(t => t !== modelData.title) : row.open.concat([modelData.title])
                            }
                        }
                    }

                    Label {
                        width: parent.width
                        visible: row.scope !== ""
                        wrapMode: Text.Wrap
                        color: Theme.subtext
                        font.pixelSize: 11
                        text: row.scope
                    }

                    Label {
                        width: parent.width
                        visible: row.host.role === "router" && row.attention === ""
                        wrapMode: Text.Wrap
                        color: Theme.muted
                        font.pixelSize: 11
                        text: "rolls back by itself if this machine cannot reach it again within 90 s"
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
                id: runningText

                anchors.verticalCenter: parent.verticalCenter
                width: runningRoom.advanceWidth
                font.pixelSize: 12
                text: Fleet.active ? Fleet.active.name + "  ·  " + root.stepText(Fleet.active).toLowerCase().replace("waiting for your password", "password") : ""
            }

            // The island is never narrower than the strip, so the pill keeps
            // one width whichever machine runs: the longest name and step
            // today. A longer name elides, here and on the other faces.
            TextMetrics {
                id: runningRoom

                font: runningText.font
                text: "macchiato  ·  waiting for storage"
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
                width: Math.min(implicitWidth, runningRoom.advanceWidth)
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
                text: "restart"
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
                width: Math.min(implicitWidth, runningRoom.advanceWidth)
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

        // The bar's window ends 720 px below it, so past this the machines
        // scroll instead of running off the island.
        Scroller {
            id: machines

            width: parent.width
            height: Math.min(groups.implicitHeight, 600)
            contentHeight: groups.implicitHeight

            Column {
                id: groups

                width: machines.width
                spacing: 2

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
    }
}
