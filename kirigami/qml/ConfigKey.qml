import QtQml
import org.stoandl.gui

// One stoandl.conf switch shown away from Settings: an empty state's offer to turn it on ("No plugins" →
// plugins.enabled), or a row on another page (Watch preferences' Night backlight follows the sun, Apps & Faces'
// Preferred plugins, which edits a list key through `value` and setValue()). Its label,
// description, help and what it makes stoandl contact come from the daemon's (cached) schema, its value from
// GetConfig, so it names exactly the key and the hosts the Settings row does. Follows ConfigChanged for the key.
QtObject {
    id: k

    /** The schema key, e.g. "plugins.enabled". */
    property string key: ""
    /** Its schema label ("Plugins"), description, help, and the egress column (a noun phrase after
     *  "Contacts"; "" = none). */
    property string label: ""
    property string desc: ""
    property string help: ""
    property string egress: ""
    /** The value is known (read from a daemon that has the key) and on. */
    property bool known: false
    property bool isOn: false
    /** The stored value as GetConfig gives it (a list key's encoded list, ConfList.js). */
    property string value: ""

    /** "Contacts …." or that nothing leaves this device, for the offer's description. */
    readonly property string egressText: k.egress !== "" ? "Contacts " + k.egress + "." : "Nothing leaves this device."

    function reload() {
        if (!StoandlClient.daemonUp) {
            k.known = false;
            return;
        }
        StoandlClient.fetch(k, [["configSchema"], ["getConfig"]], function (r) {
            var row = (r[0] || []).find(function (f) { return f.key === k.key; });
            var value = ((r[1] && r[1].values) || {})[k.key];
            k.label = row ? row.label : k.key;
            k.desc = row ? row.desc : "";
            k.help = row ? row.help : "";
            k.egress = row ? row.egress : "";
            k.known = row !== undefined && value !== undefined;
            k.isOn = value === "true";
            k.value = value !== undefined ? value : "";
        });
    }

    function turnOn() {
        var r = k.set(true);
        applicationWindow().showPassiveNotification(r.ok ? k.label + " is on" : "Could not turn " + k.label + " on: " + (r.tail || r.kind));
        return r;
    }

    /** Write the switch; a stored value shows at once (isOn), then GetConfig, re-read, has the last word. */
    function set(on) {
        var r = StoandlClient.setConfig(k.key, on ? "true" : "false");
        if (r.ok)
            k.isOn = on;
        StoandlClient.fetch(k, ["getConfig"], function (c) { k.isOn = ((c && c.values) || {})[k.key] === "true"; });
        return r;
    }

    /** Write any value; a stored one shows at once, then GetConfig, re-read, has the last word. */
    function setValue(v) {
        var r = StoandlClient.setConfig(k.key, v);
        if (r.ok)
            k.value = v;
        StoandlClient.fetch(k, ["getConfig"], function (c) {
            var stored = ((c && c.values) || {})[k.key];
            k.value = stored !== undefined ? stored : "";
        });
        return r;
    }

    Component.onCompleted: k.reload()

    property Connections _follow: Connections {
        target: StoandlClient
        function onDaemonUpChanged() { k.reload(); }
        function onConfigChanged(changed) { if (changed === k.key) k.reload(); }
    }
}
