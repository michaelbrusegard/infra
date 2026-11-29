import QtQuick

Text {
    property int code

    color: Theme.text
    font.family: Theme.iconFont
    font.pixelSize: 14
    text: Theme.glyph(code)
}
