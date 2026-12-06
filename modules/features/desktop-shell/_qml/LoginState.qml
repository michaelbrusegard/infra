import QtQuick

// One password field shared by the login form on every screen: only one
// screen has the keyboard, and the others show what is typed into it.
QtObject {
    id: root

    property string text: ""
    property bool busy: false
    property string message: ""

    signal failed

    function fail(text) {
        root.message = text;
        root.busy = false;
        root.text = "";
        root.failed();
    }

    function reset() {
        root.message = "";
        root.busy = false;
        root.text = "";
    }

    onTextChanged: if (text !== "")
        root.message = ""
}
