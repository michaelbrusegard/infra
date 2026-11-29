import QtQuick

// The bar's spring. `quick` is for levels that follow keys and the pointer:
// stiffer and without overshoot.
SpringAnimation {
    property bool quick: false

    spring: quick ? 7 : Theme.spring
    damping: quick ? 0.55 : Theme.damping
    epsilon: 0.2
}
