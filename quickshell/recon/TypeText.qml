import QtQuick

// Text that types itself in when `full` changes, with a block caret while typing.
// Instant when motion is off.
Txt {
    id: tt
    property string full: ""
    property int shown: full.length
    property int speed: 26              // ms per character
    readonly property bool typing: shown < full.length
    text: full.substring(0, shown) + (typing ? "▌" : "")

    function play() {
        if (!Theme.motion || full.length === 0) { shown = full.length; return; }
        shown = 0; ticker.restart();
    }
    onFullChanged: play()
    Timer {
        id: ticker
        interval: tt.speed; repeat: true
        onTriggered: { tt.shown++; if (tt.shown >= tt.full.length) stop(); }
    }
}
