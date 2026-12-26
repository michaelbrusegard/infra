pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking

// Files and text to and from nearby devices, over the protocol the LocalSend
// app speaks. A helper does the talking: it takes a JSON command per line and
// answers with events.
Singleton {
    id: root

    readonly property bool available: Config.share !== ""
    readonly property bool enabled: saved.enabled
    property bool ready: false
    // Another program holds LocalSend's port, so the helper cannot start.
    property bool blocked: false
    property var devices: []

    // Offers waiting for an answer, oldest first.
    property var requests: []
    readonly property var request: requests[0] ?? null
    property var accepted: ({})

    // The transfers under way, null when there is none. The helper sends one
    // at a time.
    property var incoming: null
    property var outgoing: null
    readonly property bool busy: incoming !== null || outgoing !== null

    // The files the file manager handed over, until a device is picked.
    property var outbox: null

    // The send a device refused until it gets its PIN: the device, the content
    // and whether a PIN was tried.
    property var locked: null

    // How many cards are open. Devices are looked for only while one is.
    property int viewers: 0

    readonly property string network: Networking.devices.values.filter(d => d.connected).map(d => d.name + " " + (d.networks?.values.find(n => n.connected)?.name ?? "")).sort().join("\n")

    function toggle() {
        saved.enabled = !saved.enabled;
    }

    function command(message) {
        helper.write(JSON.stringify(message) + "\n");
    }

    function count(n) {
        return n === 1 ? "1 file" : n + " files";
    }

    function size(bytes) {
        return bytes < 1048576 ? Math.ceil(bytes / 1024) + " KB" : SysInfo.size(bytes);
    }

    function textOf(request) {
        return request?.files.length === 1 ? request.files[0].preview ?? "" : "";
    }

    function title(request) {
        return request.sender + " wants to send " + (root.textOf(request) !== "" ? "text" : root.count(request.files.length));
    }

    function summary(request) {
        const text = root.textOf(request);
        if (text !== "")
            return text;
        const names = request.files.slice(0, 3).map(f => f.name).join(", ");
        const more = request.files.length - 3;
        return names + (more > 0 ? " and " + more + " more" : "") + "  ·  " + root.size(request.total);
    }

    function answer(accept) {
        const request = root.request;
        if (request === null)
            return;
        if (accept)
            root.accepted[request.requestId] = request;
        root.drop(request.requestId);
        root.command({
            command: accept ? "accept" : "decline",
            request_id: request.requestId
        });
    }

    function drop(id) {
        root.requests = root.requests.filter(r => r.requestId !== id);
    }

    function send(device, content, pin) {
        root.locked = null;
        if (!root.ready || root.outgoing !== null) {
            root.failed("Could not send", root.ready ? "Another transfer is under way" : "Nearby sharing is not running");
            return;
        }
        const id = String(Date.now());
        root.outgoing = {
            id: id,
            peer: device.alias,
            device: device,
            content: content,
            waiting: true,
            bytes: 0,
            total: 0
        };
        root.command(Object.assign({
            command: content.paths ? "send_files" : "send_text",
            transfer_id: id,
            device: device
        }, content, pin ? {
            pin: pin
        } : {}));
    }

    function pickFiles(device) {
        root.collect(device, [Config.shareFiles]);
    }

    function sendClipboard(device) {
        root.collect(device, [Config.shareClipboard]);
    }

    function collect(device, command) {
        collector.device = device;
        collector.exec(command);
    }

    function cancelIncoming() {
        root.command({
            command: "cancel_incoming",
            session_id: root.incoming.id
        });
        root.incoming = null;
    }

    function cancelOutgoing() {
        root.command({
            command: "cancel_outgoing",
            transfer_id: root.outgoing.id
        });
    }

    function look() {
        if (root.ready)
            root.command({
                command: root.viewers > 0 ? "discovery_start" : "discovery_stop"
            });
    }

    // The first line is ours and never a device's, so a name cannot pass for an
    // option; notify-send unescapes the second.
    function note(glyph, tone, title, body) {
        return [Config.notifySend, "-a", "Nearby", "--hint=string:x-shell-glyph:" + glyph, "--hint=string:x-shell-tone:" + tone, "--", title, body.replace(/\\/g, "\\\\")];
    }

    function notify(title, body) {
        Quickshell.execDetached(root.note("F0497", "", title, body));
    }

    function failed(title, body) {
        Quickshell.execDetached(root.note("F05D6", "red", title, body));
    }

    // For when the card cannot show: a fullscreen window or do not disturb.
    function announce() {
        root.notify("Something to receive", root.title(root.request));
    }

    function received(transfer) {
        const command = root.note("F0497", "green", "Received " + root.count(transfer.paths.length), "From " + transfer.peer);
        command.splice(1, 0, "--action=default=Show in folder");
        saver.paths = transfer.paths.slice(0, 50);
        saver.exec(command);
    }

    function update(name, changes) {
        root[name] = Object.assign({}, root[name], changes);
    }

    function handle(event) {
        const mine = event.sessionId !== undefined ? root.incoming?.id === event.sessionId : root.outgoing?.id === event.transferId;
        switch (event.event) {
        case "startup_failed":
            root.blocked = event.code === "receiver_port_in_use";
            break;
        case "ready":
            root.blocked = false;
            root.ready = true;
            if (root.viewers > 0)
                root.look();
            break;
        case "peer_snapshot":
            root.devices = event.devices;
            break;
        case "device":
            root.devices = root.devices.filter(d => d.fingerprint !== event.device.fingerprint).concat([event.device]);
            break;
        case "incoming_request":
            root.requests = root.requests.concat([event]);
            break;
        case "incoming_expired":
            root.drop(event.requestId);
            delete root.accepted[event.requestId];
            break;
        case "incoming_accepted":
            {
                const request = root.accepted[event.requestId];
                delete root.accepted[event.requestId];
                if (request && event.sessionId)
                    root.incoming = {
                        id: event.sessionId,
                        peer: request.sender,
                        bytes: 0,
                        total: request.total,
                        paths: []
                    };
                break;
            }
        case "incoming_text":
            copier.text = event.text;
            copier.stdinEnabled = true;
            copier.running = true;
            root.notify("Copied text", "From " + event.sender);
            break;
        case "incoming_progress":
            if (mine)
                root.update("incoming", {
                    bytes: event.bytes,
                    total: event.total
                });
            break;
        case "file_received":
            if (mine)
                root.incoming.paths.push(event.path);
            break;
        case "incoming_done":
            if (mine) {
                root.received(root.incoming);
                root.incoming = null;
            }
            break;
        case "incoming_cancelled":
            if (mine) {
                root.notify("Transfer cancelled", "From " + root.incoming.peer);
                root.incoming = null;
            }
            break;
        case "incoming_failed":
            if (mine) {
                root.failed("Could not receive", event.message);
                root.incoming = null;
            }
            break;
        case "outgoing_accepted":
            if (mine)
                root.update("outgoing", {
                    waiting: false,
                    total: event.total
                });
            break;
        case "outgoing_progress":
            if (mine)
                root.update("outgoing", {
                    waiting: false,
                    bytes: event.bytes,
                    total: event.total
                });
            break;
        case "outgoing_done":
            if (mine) {
                root.notify("Sent", "To " + root.outgoing.peer);
                root.outgoing = null;
            }
            break;
        case "outgoing_cancelled":
            if (mine)
                root.outgoing = null;
            break;
        case "outgoing_failed":
            if (mine) {
                root.failed("Could not send", event.code === "declined" ? root.outgoing.peer + " declined" : event.message);
                root.outgoing = null;
            }
            break;
        case "outgoing_pin_required":
        case "outgoing_invalid_pin":
            if (mine) {
                root.locked = {
                    device: root.outgoing.device,
                    content: root.outgoing.content,
                    tried: event.event === "outgoing_invalid_pin"
                };
                root.outgoing = null;
                Islands.requested("share", false);
            }
            break;
        case "error":
            console.warn("nearby helper:", event.message);
            break;
        }
    }

    onViewersChanged: if (viewers < 2)
        look()
    onEnabledChanged: helper.running = available && enabled
    onNetworkChanged: moved.restart()
    Component.onCompleted: helper.running = available && enabled

    FileView {
        path: root.available ? Config.shareState + "/share.json" : ""
        blockLoading: true
        printErrors: false
        onAdapterUpdated: writeAdapter()

        JsonAdapter {
            id: saved

            property bool enabled: true
        }
    }

    Process {
        id: helper

        command: [Config.share]
        environment: ({
                XDG_STATE_HOME: Config.shareState
            })
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => root.handle(JSON.parse(line))
        }
        // It traces every peer it hears from.
        stderr: SplitParser {
            onRead: line => console.debug("nearby helper:", line)
        }
        onExited: {
            if (root.busy)
                root.failed("Transfer interrupted", "Nearby sharing stopped");
            root.ready = false;
            root.devices = [];
            root.requests = [];
            root.accepted = {};
            root.incoming = null;
            root.outgoing = null;
            if (root.enabled)
                respawn.restart();
        }
    }

    // It also exits while there is no network to listen on.
    Timer {
        id: respawn

        interval: 5000
        onTriggered: helper.running = root.enabled
    }

    // It picks its interfaces and addresses when it starts, so another network
    // needs another start, once nothing is being sent or answered.
    Timer {
        id: moved

        interval: 3000
        onTriggered: {
            if (root.busy || root.request !== null)
                moved.restart();
            else
                helper.running = false;
        }
    }

    Process {
        id: collector

        property var device: null

        stdout: StdioCollector {
            onStreamFinished: if (text !== "")
                root.send(collector.device, JSON.parse(text))
        }
        onExited: code => {
            if (code !== 0)
                root.failed("Could not send", "There is nothing to send");
        }
    }

    Process {
        id: copier

        property string text: ""

        command: [Config.wlCopy]
        onStarted: {
            write(text);
            stdinEnabled = false;
        }
    }

    // Prints the action once the notification is clicked.
    Process {
        id: saver

        property var paths: []

        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim() !== "default")
                    return;
                const uris = saver.paths.map(p => "'file://" + p.split("/").map(encodeURIComponent).join("/").replace(/'/g, "%27") + "'");
                Quickshell.execDetached([Config.gdbus, "call", "--session", "--dest", "org.freedesktop.FileManager1", "--object-path", "/org/freedesktop/FileManager1", "--method", "org.freedesktop.FileManager1.ShowItems", "[" + uris.join(",") + "]", ""]);
            }
        }
    }

    IpcHandler {
        target: "share"

        // Takes `{"paths": [...]}` and asks which device to send to. A bare
        // list would not arrive: `qs ipc` splits it into arguments itself.
        function send(content: string): void {
            root.outbox = JSON.parse(content);
            Islands.requested("share", false);
        }
    }
}
