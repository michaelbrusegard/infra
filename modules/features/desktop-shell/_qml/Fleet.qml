pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The machines' update state as the fleet CLI records it, and the commands
// that move a machine along. The CLI rewrites status.json as a run advances,
// so the bar only reads the file and starts commands detached.
Singleton {
    id: root

    readonly property bool enabled: Config.fleet !== ""
    readonly property string path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/fleet/status.json"

    property var status: null
    readonly property var hosts: status?.hosts ?? []
    readonly property string running: status?.running ?? ""
    readonly property string checkedAt: status?.checkedAt ?? ""
    readonly property string error: status?.error ?? ""
    readonly property string rev: status?.rev ?? ""

    // A command the bar started, until the CLI's next write shows its effect,
    // so the button answers the click at once.
    property string pending: ""
    property string pendingAction: ""
    property string pendingSnapshot: ""
    property bool refreshAsked: false

    // A host whose update just finished, while its check mark shows.
    property string finished: ""
    property var wasApplying: ({})

    readonly property bool busy: running !== "" || pending !== ""
    readonly property bool refreshing: refreshAsked || hosts.some(h => live(h) && h.run.action === "refresh")
    readonly property int behind: hosts.filter(h => h.state === "behind" || h.plan).length
    readonly property var active: hosts.find(h => h.name === pending || live(h) && h.run.action !== "refresh") ?? null
    readonly property var failed: hosts.find(h => isFailed(h)) ?? null
    readonly property var restart: hosts.find(h => h.rebootNeeded && h.local) ?? hosts.find(h => h.rebootNeeded) ?? null

    readonly property var groups: {
        const out = [];
        for (const h of hosts) {
            let group = out.find(g => g.role === h.role);
            if (!group) {
                group = {
                    role: h.role,
                    label: roleLabel(h.role),
                    names: []
                };
                out.push(group);
            }
            group.names.push(h.name);
        }
        return out;
    }

    function roleLabel(role) {
        return ({
                workstation: "this laptop",
                mac: "mac",
                server: "servers",
                cluster: "cluster"
            })[role] ?? role;
    }

    function host(name) {
        return hosts.find(h => h.name === name) ?? null;
    }

    function live(h) {
        return !!h?.run && !h.run.finishedAt && h.run.step !== "done" && h.run.step !== "failed";
    }

    function isFailed(h) {
        return !!h?.run && h.run.action !== "refresh" && (h.run.step === "failed" || h.run.ok === false);
    }

    function snapshot(h) {
        return JSON.stringify([h?.run ?? null, h?.plan ?? null]);
    }

    function read(text) {
        let next;
        try {
            next = JSON.parse(text);
        } catch (e) {
            return;
        }
        const applying = {};
        for (const h of next.hosts ?? []) {
            const now = live(h) && h.run.action === "apply";
            if (root.wasApplying[h.name] && !now && h.run?.step === "done") {
                root.finished = h.name;
                settle.restart();
            }
            applying[h.name] = now;
        }
        root.wasApplying = applying;
        if (root.refreshAsked && next.checkedAt !== root.checkedAt)
            root.refreshAsked = false;
        root.status = next;
        if (root.pending !== "" && root.snapshot(root.host(root.pending)) !== root.pendingSnapshot)
            root.pending = "";
    }

    function run(action, name, command) {
        if (!root.enabled)
            return;
        root.pending = name;
        root.pendingAction = action;
        root.pendingSnapshot = root.snapshot(root.host(name));
        giveUp.restart();
        Quickshell.execDetached([Config.fleet].concat(command));
    }

    function plan(name) {
        root.run("plan", name, ["start", "plan", name]);
    }

    // The rev and target the card showed, so only the reviewed plan applies.
    function apply(name) {
        const plan = root.host(name)?.plan;
        if (plan)
            root.run("apply", name, ["start", "apply", name, plan.rev, plan.target]);
    }

    function cancel(name) {
        root.run("cancel", name, ["cancel", name]);
    }

    function refresh() {
        if (!root.enabled || root.refreshing)
            return;
        root.refreshAsked = true;
        giveUpRefresh.restart();
        Quickshell.execDetached([Config.fleet, "start", "refresh"]);
    }

    function refreshIfStale() {
        if (root.busy || root.status === null)
            return;
        const checked = Date.parse(root.checkedAt);
        if (isNaN(checked) || Date.now() - checked > 5 * 60 * 1000)
            root.refresh();
    }

    function reboot() {
        Quickshell.execDetached([Config.systemctl, "reboot"]);
    }

    FileView {
        path: root.enabled ? root.path : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.read(text())
        onLoadFailed: root.status = null
    }

    Timer {
        id: settle

        interval: 2600
        onTriggered: root.finished = ""
    }

    // A command that never got as far as the file leaves the buttons usable.
    Timer {
        id: giveUp

        interval: 20000
        onTriggered: root.pending = ""
    }

    Timer {
        id: giveUpRefresh

        interval: 120000
        onTriggered: root.refreshAsked = false
    }
}
