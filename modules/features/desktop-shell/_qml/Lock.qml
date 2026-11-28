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

    function submit(text, from) {
        root.form = from;
        root.secret = text;
        pam.start();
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
            if (result === PamResult.Success) {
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
    // machine sleeps: it is released once the lock is secure.
    Process {
        running: root.holdSleep
        command: [Config.systemdInhibit, "--what=sleep", "--mode=delay", "--who=desktop-shell", "--why=Lock the screen before sleep", Config.sleep, "infinity"]
    }

    Process {
        running: true
        command: [Config.gdbus, "monitor", "--system", "--dest", "org.freedesktop.login1", "--object-path", "/org/freedesktop/login1"]
        stdout: SplitParser {
            onRead: line => {
                if (line.includes("PrepareForSleep (true")) {
                    root.sleeping = true;
                    root.locked = true;
                    if (lock.secure)
                        root.holdSleep = false;
                } else if (line.includes("PrepareForSleep (false")) {
                    root.sleeping = false;
                    root.holdSleep = true;
                }
            }
        }
    }

    IpcHandler {
        target: "lock"

        function lock(): void {
            root.locked = true;
        }
    }
}
