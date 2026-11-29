import QtQuick

// A form delegate's `leading`/`trailing` item, shown by [shown] (set that instead of the item's `visible`).
//
// Kirigami Addons 1.15's FormDelegateLayout puts such an item under a LayoutItemProxy, its new parent,
// with `visible: target && target.visible`. That reads the item's effective visibility, which the proxy
// itself decides, so once anything above the row is hidden (a card on another tab, a section before the
// daemon is up) the item stays hidden until the row is rebuilt. This binds the proxy to [shown] instead.
// Older Kirigami Addons place the item directly; there only the item's own `visible` is bound.
QtObject {
    id: root

    required property Item item
    property bool shown: true

    property Connections _parentWatch: Connections {
        target: root.item
        function onParentChanged() { root.apply(); }
    }

    Component.onCompleted: {
        item.visible = Qt.binding(function () { return root.shown; });
        apply();
    }

    function apply() {
        var p = item ? item.parent : null;
        if (p && String(p).indexOf("LayoutItemProxy") >= 0)
            p.visible = Qt.binding(function () { return root.shown; });
    }
}
