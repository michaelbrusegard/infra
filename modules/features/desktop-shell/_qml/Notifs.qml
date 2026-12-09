pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications

Singleton {
    id: root

    property bool dnd: false
    property var queue: []
    property Notification current: null
    property var history: []
    property int unseen: 0
    property var leaving: []

    // History by app, newest first.
    readonly property var groups: {
        const byApp = [];
        for (const entry of root.history) {
            const app = entry.appName || "Other";
            let group = byApp.find(g => g.app === app);
            if (!group) {
                group = {
                    app: app,
                    entries: []
                };
                byApp.push(group);
            }
            group.entries.push(entry);
        }
        return byApp;
    }

    // Sync chatter from the OpenCloud client, which has no setting to turn
    // it off. It sends as "OpenCloud Desktop"; its conflicts and errors still
    // come through, except under Ardia Sync: Ardia churns those files every
    // few seconds and keeps its own sync state, so per-file errors there are
    // noise.
    function quiet(notification) {
        const app = notification.appName + " " + notification.desktopEntry;
        if (notification.urgency === NotificationUrgency.Critical || !/opencloud/i.test(app))
            return false;
        if (notification.body.startsWith("»Ardia Sync/"))
            return true;
        const text = notification.summary + " " + notification.body;
        if (/conflict|could not|error|failed|clash|\blow\b/i.test(text))
            return false;
        return notification.summary === "Sync Activity" || /ha(s|ve) been (added|removed|updated|downloaded|uploaded)/i.test(text);
    }

    // History keeps plain copies: a notification object goes away once it closes.
    function archive(notification) {
        if (notification.transient)
            return;
        const image = notification.image.startsWith("/") || notification.image.startsWith("file:") ? notification.image : "";
        const entry = {
            key: Date.now() + Math.random(),
            appName: notification.appName,
            appIcon: notification.appIcon,
            desktopEntry: notification.desktopEntry,
            image: image,
            glyph: notification.hints["x-shell-glyph"] ?? "",
            tone: notification.hints["x-shell-tone"] ?? "",
            summary: notification.summary,
            body: notification.body,
            time: new Date()
        };
        root.history = [entry, ...root.history].slice(0, 50);
        root.unseen += 1;
    }

    // Entries leave in two steps: they are marked, which the rows fold away,
    // and drop out of the history once that has played.
    function remove(keys) {
        root.leaving = root.leaving.concat(keys);
        drop.restart();
    }

    function clear() {
        root.remove(root.history.map(e => e.key));
        root.unseen = 0;
    }

    // A warning that stopped being true, such as low battery once the charger
    // is in, leaves the screen and the history.
    function withdraw(app) {
        for (const notification of [root.current, ...root.queue])
            if (notification?.appName === app)
                notification.dismiss();
        root.remove(root.history.filter(e => e.appName === app).map(e => e.key));
    }

    function expireCurrent() {
        const notification = root.current;
        if (notification === null)
            return;
        root.archive(notification);
        notification.expire();
    }

    function push(notification) {
        notification.closed.connect(() => root.forget(notification));
        root.queue = [...root.queue, notification];
        if (root.current === null)
            root.advance();
    }

    function forget(notification) {
        root.queue = root.queue.filter(n => n !== notification);
        if (root.current === notification)
            root.advance();
    }

    function advance() {
        root.current = root.queue.length > 0 ? root.queue[0] : null;
        root.queue = root.queue.slice(1);
    }

    function dismissCurrent() {
        const notification = root.current;
        root.advance();
        notification?.dismiss();
    }

    function invokeAction(action) {
        const notification = root.current;
        action.invoke();
        if (root.current === notification)
            root.dismissCurrent();
    }

    function invokeCurrent() {
        const notification = root.current;
        if (notification === null)
            return;
        notification.actions.find(a => a.identifier === "default")?.invoke();
        if (root.current === notification)
            root.dismissCurrent();
    }

    NotificationServer {
        keepOnReload: false
        actionsSupported: true
        imageSupported: true
        bodySupported: true
        persistenceSupported: true

        onNotification: notification => {
            if (root.quiet(notification))
                return;
            if (root.dnd && notification.urgency !== NotificationUrgency.Critical) {
                root.archive(notification);
                return;
            }
            notification.tracked = true;
            root.push(notification);
        }
    }

    Timer {
        id: drop

        interval: 320
        onTriggered: {
            root.history = root.history.filter(e => !root.leaving.includes(e.key));
            root.leaving = [];
        }
    }

    IpcHandler {
        target: "notifications"

        function toggleDnd(): void {
            root.dnd = !root.dnd;
            Islands.flash("notifications", "dnd");
        }

        function dismiss(): void {
            root.dismissCurrent();
        }

        function clear(): void {
            root.clear();
        }
    }
}
