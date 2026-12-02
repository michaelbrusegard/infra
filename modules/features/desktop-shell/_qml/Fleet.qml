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
    // Hosts, with each cluster's nodes folded into one entry named after the
    // cluster, since a cluster is planned, applied and restarted as one.
    readonly property var units: unitsOf(hosts)

    // A command the bar started, until the CLI's next write shows its effect,
    // so the button answers the click at once.
    property string pending: ""
    property string pendingAction: ""
    property string pendingSnapshot: ""
    property bool refreshAsked: false
    // fleet runs one thing at a time and turns away a command started while
    // a check runs, so a click during a check waits here for it to finish.
    property var queued: null
    // Why fleet turned down the last command, shown in that machine's row.
    property var refused: null

    // A host or cluster whose update or restart just finished, while its
    // check mark shows.
    property string finished: ""
    property string finishedAction: ""
    property var wasApplying: ({})

    readonly property bool busy: running !== "" || pending !== ""
    readonly property bool refreshing: refreshAsked || (status?.refreshing ?? false)
    readonly property int behind: units.filter(u => u.state === "behind" || u.plan).length
    readonly property var active: units.find(u => u.name === pending || live(u)) ?? null
    readonly property var failed: units.find(u => isFailed(u) || u.attention) ?? null
    // Only this machine's pending restart takes over the bar. Another's
    // waits in its row: it finishes a kernel update, which is rarely urgent.
    readonly property bool restartHere: units.some(u => u.rebootNeeded && u.local)

    readonly property var groups: {
        const known = [
            {
                role: "workstation",
                label: "workstations"
            },
            {
                role: "server",
                label: "servers"
            },
            {
                role: "router",
                label: "routers"
            },
            {
                role: "cluster",
                label: "cluster"
            }
        ];
        for (const u of units)
            if (!known.some(g => g.role === u.role))
                known.push({
                    role: u.role,
                    label: u.role
                });
        return known.map(g => {
            const members = units.filter(u => u.role === g.role);
            return {
                role: g.role,
                label: g.label,
                names: members.filter(u => u.local).concat(members.filter(u => !u.local)).map(u => u.name)
            };
        }).filter(g => g.names.length > 0);
    }

    function host(name) {
        return hosts.find(h => h.name === name) ?? null;
    }

    function unit(name) {
        return units.find(u => u.name === name) ?? null;
    }

    function nodesIn(list, cluster) {
        return list.filter(h => h.cluster === cluster).sort((a, b) => a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
    }

    function nodes(cluster) {
        return nodesIn(hosts, cluster);
    }

    // The machines a name stands for: a cluster's nodes, or the one host.
    function members(name) {
        const list = nodes(name);
        if (list.length > 0)
            return list;
        const h = host(name);
        return h ? [h] : [];
    }

    function unitsOf(list) {
        const out = [];
        for (const h of list) {
            if (!h.cluster)
                out.push(h);
            else if (!out.some(u => u.name === h.cluster))
                out.push(clusterUnit(h.cluster, nodesIn(list, h.cluster)));
        }
        return out;
    }

    // A cluster in the shape of a host. Its run is the node being worked on,
    // or the one that failed, and its plan is the first node's, since the
    // nodes share one configuration. Nodes that are current get no plan.
    function clusterUnit(name, nodes) {
        const states = nodes.map(n => n.state);
        const planned = nodes.filter(n => n.plan);
        const working = nodes.find(n => live(n) && n.run.step !== "queued") ?? nodes.find(n => live(n));
        const source = working ?? nodes.find(n => isFailed(n)) ?? nodes.filter(n => n.run).pop();
        return {
            name: name,
            role: "cluster",
            local: false,
            nodes: nodes,
            state: states.every(s => s === "offline") ? "offline" : states.includes("behind") ? "behind" : states.some(s => s === "unknown" || !s) ? "unknown" : "current",
            error: nodes.find(n => n.error)?.error ?? null,
            lockedBy: nodes.find(n => n.lockedBy)?.lockedBy ?? null,
            attention: nodes.find(n => n.attention)?.attention ?? null,
            rebootNeeded: nodes.some(n => n.rebootNeeded),
            facts: clusterFacts(nodes),
            plan: planned.length > 0 && nodes.every(n => n.plan || n.state !== "behind") ? planned[0].plan : null,
            run: source ? Object.assign({
                node: source.name
            }, source.run) : null
        };
    }

    // One line for the cluster: each kernel once, the latest boot and switch,
    // the fullest disk, and every failed service with its node.
    function clusterFacts(nodes) {
        const known = nodes.filter(n => n.facts);
        if (known.length === 0)
            return null;
        const all = known.map(n => n.facts);
        const latest = key => all.map(f => f[key]).filter(t => t).sort().pop() ?? null;
        return {
            kernel: [...new Set(all.map(f => f.kernel).filter(k => k))].join(" / "),
            nextKernel: all.find(f => f.nextKernel)?.nextKernel ?? "",
            upSince: latest("upSince"),
            updatedAt: latest("updatedAt"),
            disk: Math.max(...all.map(f => f.disk)),
            failed: [].concat(...known.map(n => n.facts.failed.map(u => n.name + " " + u)))
        };
    }

    function live(h) {
        return !!h?.run && !h.run.finishedAt && h.run.step !== "done" && h.run.step !== "failed";
    }

    function isFailed(h) {
        return !!h?.run && (h.run.step === "failed" || h.run.ok === false);
    }

    function snapshot(name) {
        return JSON.stringify(members(name).map(h => [h.run ?? null, h.plan ?? null]));
    }

    function read(text) {
        let next;
        try {
            next = JSON.parse(text);
        } catch (e) {
            return;
        }
        const applying = {};
        for (const u of unitsOf(next.hosts ?? [])) {
            const now = live(u) && (u.run.action === "apply" || u.run.action === "restart") ? u.run.action : "";
            if (root.wasApplying[u.name] && !now && u.run?.step === "done") {
                root.finished = u.name;
                root.finishedAction = root.wasApplying[u.name];
                settle.restart();
            }
            applying[u.name] = now;
        }
        root.wasApplying = applying;
        if (root.refreshAsked && next.checkedAt !== root.checkedAt)
            root.refreshAsked = false;
        root.status = next;
        if (root.pending !== "" && root.queued === null && root.snapshot(root.pending) !== root.pendingSnapshot)
            root.pending = "";
    }

    function run(action, name, command) {
        if (!root.enabled || starter.running || retry.running)
            return;
        root.refused = null;
        root.pending = name;
        root.pendingAction = action;
        if (root.refreshing && action !== "cancel") {
            root.queued = {
                action: action,
                name: name,
                command: command
            };
            queueLimit.restart();
            return;
        }
        root.start(name, command);
    }

    function start(name, command) {
        root.pendingSnapshot = root.snapshot(name);
        giveUp.restart();
        starter.target = name;
        starter.tries = 0;
        starter.command = [Config.fleet].concat(command);
        starter.running = true;
    }

    // The queued click runs as clicked, so an apply still names the plan
    // that was reviewed, and fleet refuses it if the check replaced it.
    onRefreshingChanged: if (!refreshing && queued !== null)
        startQueued()

    function startQueued() {
        const q = root.queued;
        root.queued = null;
        queueLimit.stop();
        root.start(q.name, q.command);
    }

    function plan(name) {
        root.run("plan", name, ["start", "plan", name]);
    }

    // The rev and targets the card showed, so only the reviewed plan applies.
    // A cluster's targets are its planned nodes', in node order.
    function apply(name) {
        if (!root.unit(name)?.plan)
            return;
        const plans = root.members(name).map(h => h.plan).filter(p => p);
        root.run("apply", name, ["start", "apply", name, plans[0].rev, plans.map(p => p.target).join(",")]);
    }

    // A machine other than this one, or a cluster one node at a time.
    function restart(name) {
        root.run("restart", name, ["start", "restart", name]);
    }

    function wake(name) {
        root.run("wake", name, ["start", "wake", name]);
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
        Quickshell.execDetached([Config.fleet, "reboot"]);
    }

    Process {
        id: starter

        property string target: ""
        property int tries: 0

        stderr: StdioCollector {
            id: why
        }
        onExited: code => {
            if (code === 0)
                return;
            // 75 is fleet's "busy". A check that has just finished still
            // holds the lock for a moment, so the click tries again.
            if (code === 75 && starter.tries < 10) {
                starter.tries++;
                retry.restart();
                return;
            }
            const line = why.text.split("\n").find(l => l.startsWith("fleet: ")) ?? "";
            root.refused = {
                name: starter.target,
                text: line.replace(/^fleet: /, "") || "fleet exited with " + code
            };
            if (root.pending === starter.target)
                root.pending = "";
        }
    }

    FileView {
        path: root.enabled ? root.path : ""
        // An async read in flight drops a reload of the same file, which
        // lost the last of two quick writes.
        blockAllReads: true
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

    Timer {
        id: retry

        interval: 1000
        onTriggered: starter.running = true
    }

    // A command that never got as far as the file leaves the buttons usable.
    Timer {
        id: giveUp

        interval: 20000
        onTriggered: root.pending = ""
    }

    // A check whose worker died never says it finished; fleet clears that
    // up itself once the queued command reaches it.
    Timer {
        id: queueLimit

        interval: 180000
        onTriggered: if (root.queued !== null)
            root.startQueued()
    }

    Timer {
        id: giveUpRefresh

        interval: 120000
        onTriggered: root.refreshAsked = false
    }
}
