import QtQuick

// The bar's spring. The default one bounces a little and is for the islands
// growing and shrinking under the pointer. `calm` settles without overshoot,
// for widths that follow content. `quick` is stiffer still, for levels that
// follow keys and the pointer.
SpringAnimation {
    property bool quick: false
    property bool calm: false

    spring: quick ? 7 : calm ? Theme.calmSpring : Theme.spring
    damping: quick ? 0.55 : calm ? Theme.calmDamping : Theme.damping
    epsilon: 0.2
}
