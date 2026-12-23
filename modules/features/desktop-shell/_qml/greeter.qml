import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Greetd
import Quickshell.Wayland

ShellRoot {
    id: root

    property string secret: ""
    property bool launching: false

    function submit(text) {
        if (Greetd.state !== GreetdState.Inactive) {
            loginState.reset();
            return;
        }
        root.secret = text;
        Greetd.createSession(Config.user);
    }

    LoginState {
        id: loginState
    }

    Connections {
        target: Greetd

        function onAuthMessage(message, error, responseRequired, echoResponse) {
            if (!responseRequired)
                return;
            Greetd.respond(root.secret);
            root.secret = "";
        }

        function onAuthFailure(message) {
            loginState.fail("Wrong password");
        }

        function onError(error) {
            loginState.fail("Could not sign in");
            Greetd.cancelSession();
        }

        function onReadyToLaunch() {
            root.launching = true;
            launch.start();
        }
    }

    // Lets the form fade out before the session takes over.
    Timer {
        id: launch

        interval: 300
        onTriggered: Greetd.launch(Config.session, ["XDG_SESSION_TYPE=wayland", "XDG_CURRENT_DESKTOP=Hyprland", "XDG_SESSION_DESKTOP=Hyprland"], true)
    }

    IdleMonitor {
        timeout: 60
        onIsIdleChanged: Hyprland.dispatch(isIdle ? 'hl.dsp.dpms({ action = "off" })' : 'hl.dsp.dpms({ action = "on" })')
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: window

            required property ShellScreen modelData
            readonly property bool focused: Hyprland.focusedMonitor?.name === modelData.name

            screen: modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusionMode: ExclusionMode.Ignore
            color: Theme.black

            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "desktop-shell-greeter"
            WlrLayershell.keyboardFocus: focused ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            LoginForm {
                anchors.fill: parent
                login: loginState
                intro: "boot"
                leaving: root.launching
                onSubmitted: secret => root.submit(secret)
            }
        }
    }
}
