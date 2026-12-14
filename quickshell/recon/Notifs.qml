pragma Singleton
import Quickshell
import Quickshell.Services.Notifications
import QtQuick

// Notification server. Only one shell can own org.freedesktop.Notifications,
// so stop veil/permen (or mako/swaync) before relying on this.
Singleton {
    id: ns
    property ListModel popups: ListModel {}
    property var history: []
    property int unread: 0
    property var live: ({})

    function push(title, body, critical, appName, sticky) {
        const id = Date.now() + Math.random();
        const ttl = sticky ? 0 : critical ? 9000 : 5000;   // 0 = stays until dismissed
        const rec = { id: id, title: title || "", body: body || "", critical: !!critical, app: appName || "", ttl: ttl, time: Qt.formatDateTime(new Date(), "HH:mm") };
        history = [rec].concat(history).slice(0, 30);
        if (!Ops.ccOpen) unread++;
        if (Ops.dnd && !critical) return id;
        popups.insert(0, rec);
        while (popups.count > 4) popups.remove(popups.count - 1);
        if (ttl > 0) expire.createObject(ns, { nid: id, interval: ttl });
        return id;
    }
    function drop(id) {
        for (let i = 0; i < popups.count; i++) if (popups.get(i).id === id) { popups.remove(i); break; }
        const n = live[id]; if (n) { n.dismiss(); const l = Object.assign({}, live); delete l[id]; live = l; }
    }
    function clear() { history = []; unread = 0; popups.clear(); }

    Component {
        id: expire
        Timer { property real nid; running: true; onTriggered: { ns.drop(nid); destroy(); } }
    }

    NotificationServer {
        keepOnReload: false
        bodySupported: true
        actionsSupported: false
        onNotification: n => {
            n.tracked = true;
            const id = ns.push(n.summary, n.body, n.urgency === NotificationUrgency.Critical, n.appName);
            const l = Object.assign({}, ns.live); l[id] = n; ns.live = l;
        }
    }
}
