import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Greetd
import Quickshell.Wayland

ShellRoot {
    id: root

    property string secret: ""
    property var form: null

    function submit(text, from) {
        if (Greetd.state !== GreetdState.Inactive) {
            from.reset();
            return;
        }
        root.form = from;
        root.secret = text;
        Greetd.createSession(Config.user);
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
            root.form?.fail("Wrong password");
        }

        function onError(error) {
            root.form?.fail("Could not sign in");
            Greetd.cancelSession();
        }

        function onReadyToLaunch() {
            Greetd.launch(Config.session, ["XDG_SESSION_TYPE=wayland", "XDG_CURRENT_DESKTOP=Hyprland", "XDG_SESSION_DESKTOP=Hyprland"], true);
        }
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

            Item {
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
                    visible: window.focused
                    onVisibleChanged: if (visible)
                        reset()
                    onSubmitted: secret => root.submit(secret, loginForm)
                }
            }
        }
    }
}
