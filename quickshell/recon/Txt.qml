import QtQuick

Text {
    color: Theme.fg
    font.family: Theme.font
    font.pixelSize: Theme.size
    verticalAlignment: Text.AlignVCenter
    elide: Text.ElideRight
    // Theme switches and state changes crossfade instead of snapping.
    Behavior on color { ColorAnimation { duration: Theme.slow; easing.type: Theme.ease } }
}
