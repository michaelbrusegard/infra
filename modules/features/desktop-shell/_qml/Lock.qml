import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Pam
import Quickshell.Services.UPower
import Quickshell.Wayland

Scope {
    id: root

    property bool locked: false
    property string secret: ""
    property bool sleeping: false
    property bool holdSleep: true
    property bool unlocking: false
    property real shutter: 0
    property bool sleepPending: false
    property bool sleepFromLid: false

    readonly property string marker: Quickshell.env("XDG_RUNTIME_DIR") + "/desktop-shell-locked"
    readonly property string sessionPath: {
        const id = Quickshell.env("XDG_SESSION_ID") ?? "";
        const escaped = id.split("").map((c, i) => /[A-Za-z0-9]/.test(c) && !(i === 0 && /[0-9]/.test(c)) ? c : "_" + c.charCodeAt(0).toString(16).padStart(2, "0")).join("");
        return "/org/freedesktop/login1/session/" + escaped;
    }

    function submit(text) {
        if (root.sleeping || pam.active) {
            loginState.reset();
            return;
        }
        root.secret = text;
        if (!pam.start())
            loginState.fail("Could not check the password");
    }

    // Fades the lock background in over the desktop, then locks. The marker
    // goes down first, so a shell that restarts mid-fade still locks.
    function requestLock() {
        if (root.unlocking) {
            root.cancelUnlock();
            return;
        }
        if (root.locked || fadeIn.running)
            return;
        root.writeMarker(true);
        fadeIn.start();
    }

    // A lock request or sleep that lands while the form fades out keeps the
    // session locked and gives the form back.
    function cancelUnlock() {
        unlock.stop();
        root.unlocking = false;
        root.secret = "";
        loginState.reset();
    }

    // Sleep waits for the lock to be up, and is dropped if it never comes,
    // so the machine never sleeps with the session open. What could have
    // changed while locking is checked again: keep awake turned on, or the
    // charger or a screen plugged in after the lid closed.
    function sleepWhenLocked() {
        if (!root.sleepPending || !lock.secure)
            return;
        root.sleepPending = false;
        sleepWait.stop();
        if (Session.keepAwake || root.sleepFromLid && !Session.lidMaySleep)
            return;
        sleeper.exec([Config.systemctl, Config.sleep]);
    }

    function writeMarker(on) {
        markerWriter.command = on ? [Config.coreutils + "/touch", root.marker] : [Config.coreutils + "/rm", "-f", root.marker];
        markerWriter.running = true;
    }

    function prepareForSleep() {
        root.sleeping = true;
        if (root.unlocking)
            root.cancelUnlock();
        root.locked = true;
        if (pam.active) {
            pam.abort();
            root.secret = "";
            loginState.reset();
        }
        if (lock.secure)
            root.holdSleep = false;
    }

    onLockedChanged: {
        if (root.locked) {
            fadeIn.stop();
            fadeOut.stop();
            root.shutter = 1;
        } else {
            fadeOut.start();
        }
        lock.locked = root.locked;
        root.writeMarker(root.locked);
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

    LoginState {
        id: loginState
    }

    Process {
        id: sleeper
    }

    Timer {
        id: sleepWait

        interval: 5000
        onTriggered: root.sleepPending = false
    }

    WlSessionLock {
        id: lock

        onSecureChanged: {
            if (secure && root.sleeping)
                root.holdSleep = false;
            root.sleepWhenLocked();
        }

        WlSessionLockSurface {
            color: Theme.black

            LoginForm {
                anchors.fill: parent
                login: loginState
                leaving: root.unlocking
                onSubmitted: secret => root.submit(secret)
            }
        }
    }

    // Hyprland refuses a lock while another locker holds the session; keep
    // asking, so the shutter never ends up covering an unlocked desktop.
    Timer {
        interval: 1000
        repeat: true
        running: root.locked && !lock.locked
        onTriggered: lock.locked = true
    }

    Variants {
        model: Quickshell.screens

        Shutter {
            level: root.shutter
            grabKeys: fadeIn.running
        }
    }

    NumberAnimation {
        id: fadeIn

        target: root
        property: "shutter"
        to: 1
        duration: 420
        easing.type: Easing.OutCubic
        onFinished: root.locked = true
    }

    NumberAnimation {
        id: fadeOut

        target: root
        property: "shutter"
        to: 0
        duration: 460
        easing.type: Easing.InOutCubic
    }

    // Lets the form fade out before the lock surfaces go away.
    Timer {
        id: unlock

        interval: 300
        onTriggered: {
            root.locked = false;
            root.unlocking = false;
            loginState.reset();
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
                loginState.reset();
            else if (result === PamResult.Success) {
                root.unlocking = true;
                unlock.start();
            } else {
                loginState.fail("Wrong password");
            }
        }

        onError: loginState.fail("Could not check the password")
    }

    // Two monitors, as one whose timeout changes can stop reporting idle.
    IdleMonitor {
        enabled: UPower.onBattery
        timeout: 300
        respectInhibitors: true
        onIsIdleChanged: if (isIdle)
            root.requestLock()
    }

    IdleMonitor {
        enabled: !UPower.onBattery
        timeout: 600
        respectInhibitors: true
        onIsIdleChanged: if (isIdle)
            root.requestLock()
    }

    // Counts from the lock coming up, however it was asked for.
    IdleMonitor {
        enabled: root.locked
        timeout: 30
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
                    root.requestLock();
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

    Connections {
        target: Session

        function onLockRequested() {
            root.requestLock();
        }

        function onSleepRequested(fromLid) {
            root.sleepPending = true;
            root.sleepFromLid = fromLid;
            sleepWait.restart();
            root.requestLock();
            root.sleepWhenLocked();
        }
    }

    IpcHandler {
        target: "lock"

        function lock(): void {
            root.requestLock();
        }
    }
}
