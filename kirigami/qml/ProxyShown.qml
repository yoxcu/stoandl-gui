import QtQuick

// A form delegate's `leading`/`trailing` item, shown by [shown] (set that instead of the item's `visible`), for
// the delegates that place it through Kirigami Addons' FormDelegateLayout (FormTextDelegate, FormSwitchDelegate,
// FormButtonDelegate, …; FormHeader places its trailing item directly and needs none).
//
// Kirigami Addons 1.15 puts the item under a LayoutItemProxy with `visible: target && target.visible`. That reads
// the item's effective visibility, which the proxy itself decides: the proxy takes the item (becomes its parent)
// only while visible, and the item only counts as visible once it has a visible parent. So a row created while
// anything above it is hidden (Apps & Faces before its tab is first shown) never shows the item, and one hidden
// later (a card on another tab) loses it for good. This binds every proxy of [row] whose target is [item] to
// [shown] instead, also after a target change (a delegate that switches its trailing item between two).
// The parentless item is why the proxy is looked up through [row], not through the item's parent.
// Older Kirigami Addons place the item directly: there no proxy is found and only the item's `visible` is bound.
QtObject {
    id: root

    required property Item item
    /** The delegate whose leading or trailing item [item] is. */
    required property Item row
    property bool shown: true

    property var _proxies: []

    property Connections _parentWatch: Connections {
        target: root.item
        function onParentChanged() { root.apply(); }
    }

    Component.onCompleted: {
        item.visible = Qt.binding(function () { return root.shown; });
        apply();
        if (_proxies.length === 0)
            Qt.callLater(apply); // the row's contentItem may come after us
    }

    function isProxy(o) { return o !== null && o !== undefined && String(o).indexOf("LayoutItemProxy") >= 0; }

    function collect(it, depth, out) {
        if (!it || depth < 0) return;
        var kids = it.children;
        for (var i = 0; i < kids.length; ++i) {
            if (isProxy(kids[i])) out.push(kids[i]);
            else collect(kids[i], depth - 1, out);
        }
    }

    function apply() {
        var found = [];
        if (isProxy(item.parent)) found.push(item.parent);
        if (row) collect(row.contentItem, 2, found);
        for (var i = 0; i < found.length; ++i) {
            var p = found[i];
            if (_proxies.indexOf(p) < 0) {
                _proxies.push(p);
                p.targetChanged.connect(function () { root.bind(); });
            }
        }
        bind();
    }

    function bind() {
        for (var i = 0; i < _proxies.length; ++i) {
            var p = _proxies[i];
            if (p.target === item)
                p.visible = Qt.binding(function () { return root.shown; });
        }
    }
}
