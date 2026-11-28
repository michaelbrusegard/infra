pragma Singleton

import QtQuick
import Quickshell

Singleton {
    property string kind: ""
    property int serial: 0

    function show(what) {
        kind = what;
        serial += 1;
    }
}
