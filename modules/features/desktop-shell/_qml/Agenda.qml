pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The next day of events and the open tasks with a due time, from the
// calendars vdirsyncer keeps in sync. A task's due time is its reminder: the
// notification can tick it off on the server or snooze it here. A task due on
// a date alone reminds at 09:00 that day, as the phone does.
Singleton {
    id: root

    property var events: []
    property var tasks: []
    property var snoozed: []
    property var fired: ({})
    property bool primed: false
    property real now: Date.now()

    readonly property bool available: Config.agenda !== ""
    readonly property var next: {
        const soon = root.now + 15 * 60000;
        return root.events.find(e => !e.allDay && Date.parse(e.start) > root.now - 60000 && Date.parse(e.start) <= soon) ?? null;
    }

    function refresh() {
        if (root.available && !upcoming.running)
            upcoming.running = true;
    }

    function remind(uid, title, due) {
        const process = notifier.createObject(root, {
            uid: uid
        });
        process.exec([Config.notifySend, "-a", "Reminders", "-u", "critical", "--hint=string:x-shell-glyph:F00F0", "--hint=string:x-shell-tone:accent", "--action=done=Done", "--action=snooze=Snooze 10 min", "--wait", title, Qt.formatTime(due, "HH:mm")]);
    }

    // Each task fires once per due time, also when it syncs in after that
    // time. Reminders already more than 15 minutes overdue when the shell
    // starts are left alone.
    function check() {
        root.now = Date.now();
        if (!root.primed)
            return;
        for (const task of root.tasks) {
            const due = new Date(task.due);
            const key = task.uid + "@" + task.due;
            if (due.getTime() <= root.now && !root.fired[key]) {
                root.fired[key] = true;
                root.remind(task.uid, task.title, due);
            }
        }
        const ready = root.snoozed.filter(s => s.at <= root.now);
        root.snoozed = root.snoozed.filter(s => s.at > root.now);
        for (const s of ready)
            root.remind(s.uid, s.title, new Date(s.due));
    }

    Component {
        id: notifier

        Process {
            id: process

            property string uid

            stdout: SplitParser {
                onRead: answer => {
                    const task = root.tasks.find(t => t.uid === process.uid);
                    if (answer === "done") {
                        complete.exec([Config.agenda, "done", process.uid]);
                    } else if (answer === "snooze" && task) {
                        root.snoozed = root.snoozed.concat([
                            {
                                uid: task.uid,
                                title: task.title,
                                due: task.due,
                                at: Date.now() + 10 * 60000
                            }
                        ]);
                    }
                }
            }

            onExited: process.destroy()
        }
    }

    Process {
        id: complete

        onExited: {
            sync.exec([Config.systemctl, "--user", "start", "--no-block", "vdirsyncer.service"]);
            root.refresh();
        }
    }

    Process {
        id: sync
    }

    Process {
        id: upcoming

        command: [Config.agenda, "upcoming"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text);
                    root.events = data.events;
                    root.tasks = data.tasks;
                    if (!root.primed) {
                        const cutoff = Date.now() - 15 * 60000;
                        for (const task of data.tasks)
                            if (Date.parse(task.due) <= cutoff)
                                root.fired[task.uid + "@" + task.due] = true;
                        root.primed = true;
                    }
                    root.check();
                } catch (e) {}
            }
        }
    }

    Timer {
        interval: 5 * 60000
        repeat: true
        running: root.available
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Timer {
        interval: 30000
        repeat: true
        running: root.available
        onTriggered: root.check()
    }

    IpcHandler {
        target: "agenda"

        function refresh(): void {
            root.refresh();
        }
    }
}
