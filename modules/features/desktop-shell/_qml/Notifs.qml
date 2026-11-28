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

    function invokeCurrent() {
        const notification = root.current;
        if (notification === null)
            return;
        const action = notification.actions.find(a => a.identifier === "default") ?? notification.actions[0];
        action?.invoke();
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
            notification.tracked = true;
            if (root.dnd && notification.urgency !== NotificationUrgency.Critical)
                return;
            root.push(notification);
        }
    }

    IpcHandler {
        target: "notifications"

        function toggleDnd(): void {
            root.dnd = !root.dnd;
            Osd.show("dnd");
        }

        function dismiss(): void {
            root.dismissCurrent();
        }
    }
}
