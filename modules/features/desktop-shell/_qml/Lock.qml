import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Pam
import Quickshell.Wayland

Scope {
    id: root

    property bool locked: false
    property string secret: ""
    property bool sleeping: false
    property bool holdSleep: true
    property var form: null

    readonly property string marker: Quickshell.env("XDG_RUNTIME_DIR") + "/desktop-shell-locked"
    readonly property string sessionPath: {
        const id = Quickshell.env("XDG_SESSION_ID") ?? "";
        const escaped = id.split("").map((c, i) => /[A-Za-z0-9]/.test(c) && !(i === 0 && /[0-9]/.test(c)) ? c : "_" + c.charCodeAt(0).toString(16).padStart(2, "0")).join("");
        return "/org/freedesktop/login1/session/" + escaped;
    }

    function submit(text, from) {
        if (root.sleeping || pam.active) {
            from.reset();
            return;
        }
        root.form = from;
        root.secret = text;
        if (!pam.start())
            from.fail("Could not check the password");
    }

    function prepareForSleep() {
        root.sleeping = true;
        root.locked = true;
        if (pam.active) {
            pam.abort();
            root.secret = "";
            root.form?.reset();
        }
        if (lock.secure)
            root.holdSleep = false;
    }

    onLockedChanged: {
        markerWriter.command = root.locked ? [Config.coreutils + "/touch", root.marker] : [Config.coreutils + "/rm", "-f", root.marker];
        markerWriter.running = true;
    }

    onHoldSleepChanged: inhibitor.running = root.holdSleep

    // The marker outlives a restart of the shell, so a session that was locked
    // when it went down locks again instead of waking up unlocked.
    Process {
        running: true
        command: [Config.coreutils + "/test", "-e", root.marker]
        onExited: code => {
            if (code === 0)
                root.locked = true;
        }
    }

    Process {
        id: markerWriter
    }

    WlSessionLock {
        id: lock

        locked: root.locked

        onSecureChanged: if (secure && root.sleeping)
            root.holdSleep = false

        WlSessionLockSurface {
            color: Theme.black

            Item {
                id: surface

                anchors.fill: parent
                opacity: 0

                Component.onCompleted: opacity = 1

                Behavior on opacity {
                    NumberAnimation {
                        duration: Theme.smooth
                        easing.type: Easing.OutCubic
                    }
                }

                Backdrop {
                    anchors.fill: parent
                    blurred: true
                }

                LoginForm {
                    id: loginForm

                    anchors.fill: parent
                    onSubmitted: secret => root.submit(secret, loginForm)
                }
            }
        }
    }

    PamContext {
        id: pam

        config: "desktop-shell"

        onPamMessage: {
            if (responseRequired) {
                respond(root.secret);
                root.secret = "";
            }
        }

        onCompleted: result => {
            if (root.sleeping)
                root.form?.reset();
            else if (result === PamResult.Success) {
                root.locked = false;
                root.form?.reset();
            } else {
                root.form?.fail("Wrong password");
            }
        }

        onError: root.form?.fail("Could not check the password")
    }

    IdleMonitor {
        timeout: 300
        respectInhibitors: true
        onIsIdleChanged: if (isIdle)
            root.locked = true
    }

    IdleMonitor {
        timeout: 330
        respectInhibitors: true
        onIsIdleChanged: Hyprland.dispatch(isIdle ? 'hl.dsp.dpms({ action = "off" })' : 'hl.dsp.dpms({ action = "on" })')
    }

    // Holding a logind delay inhibitor lets the screen lock before the
    // machine sleeps: it is released once the lock is secure. Both processes
    // come back if they die, or sleep would no longer wait for the lock.
    Process {
        id: inhibitor

        running: true
        command: [Config.systemdInhibit, "--what=sleep", "--mode=delay", "--who=desktop-shell", "--why=Lock the screen before sleep", Config.coreutils + "/sleep", "infinity"]
        onExited: respawn.restart()
    }

    Process {
        id: logind

        running: true
        command: [Config.gdbus, "monitor", "--system", "--dest", "org.freedesktop.login1"]
        onExited: respawn.restart()
        stdout: SplitParser {
            onRead: line => {
                if (line.includes("Manager.PrepareForSleep (true")) {
                    root.prepareForSleep();
                } else if (line.includes("Manager.PrepareForSleep (false")) {
                    root.sleeping = false;
                    root.holdSleep = true;
                } else if (line.startsWith(root.sessionPath + ": org.freedesktop.login1.Session.Lock ")) {
                    root.locked = true;
                }
            }
        }
    }

    Timer {
        id: respawn

        interval: 1000
        onTriggered: {
            logind.running = true;
            if (root.holdSleep)
                inhibitor.running = true;
        }
    }

    IpcHandler {
        target: "lock"

        function lock(): void {
            root.locked = true;
        }
    }
}
