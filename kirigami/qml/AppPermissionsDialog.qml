import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.stoandl.gui
import "DataUsage.js" as DataUsage
import "PlainText.js" as PlainText

// One app's permissions (PermList): each with its effective status and last use, the app's reason and
// whether it needs it (required / optional, nothing when the app doesn't say), Allow / Deny for the
// undecided, a switch for the decided, Reset back to undecided, and "Ask later" for waiting requests.
// Below them what the app sent and received in 30 days, per domain (AppDataUsage), and the last plugin
// actions it had run (PluginActionLog), both fetched after the dialog opens.
Kirigami.Dialog {
    id: dialog

    property string appUuid: ""
    property string appTitle: ""
    property bool pluginsOn: true
    property var rows: []
    // This app's AppDataUsage rows over 30 days (per domain) and its last 10 PluginActionLog rows.
    property var network: []
    property var actions: []
    // Whether network and actions are this app's answer yet: the dialog is reused, so openFor() empties them.
    property bool usageLoaded: false
    // Waiting requests not yet put off (PermPending's seen flag), which "Ask later" applies to.
    property int unseenWaiting: 0
    // Permissions the app says it needs to work that it doesn't have: waiting for an answer, or denied.
    readonly property var requiredMissing: rows.filter(function (r) {
        return r.required === "required" && (r.status === "waiting" || r.status === "denied");
    })

    title: appTitle !== "" ? appTitle + " · Permissions" : "Permissions"
    preferredWidth: applicationWindow().dialogWidth(28)
    standardButtons: QQC2.Dialog.Close
    showCloseButton: true

    function toast(msg) { applicationWindow().showPassiveNotification(msg); }

    function openFor(uuid, title, pluginsOn) {
        dialog.appUuid = uuid;
        dialog.appTitle = title;
        dialog.pluginsOn = pluginsOn;
        // Not the last app's domains and actions while this one's are read.
        dialog.network = [];
        dialog.actions = [];
        dialog.usageLoaded = false;
        reload();
        open();
    }

    function reload() {
        if (!StoandlClient.daemonUp || appUuid === "") { rows = []; unseenWaiting = 0; network = []; actions = []; usageLoaded = false; return; }
        rows = StoandlClient.permList(appUuid);
        unseenWaiting = StoandlClient.permPending().filter(function (r) {
            return r.appUuid === dialog.appUuid && !r.seen;
        }).length;
        var uuid = appUuid;
        StoandlClient.fetch(dialog, [["appDataUsage", 30], ["pluginActionLog", uuid]], function (r) {
            if (uuid !== dialog.appUuid) return;
            dialog.network = r[0].filter(function (u) { return u.appUuid === uuid; });
            dialog.actions = r[1].slice(0, 10);
            dialog.usageLoaded = true;
        });
    }

    function when(ms) { return Qt.formatDateTime(new Date(ms), "yyyy-MM-dd hh:mm"); }

    function decide(key, decision) {
        var r = StoandlClient.permSet(appUuid, key, decision);
        if (!r.ok) toast("Couldn't " + decision + ": " + (r.tail || r.kind));
        reload();
        StoandlClient.refreshPlugins();
    }

    function statusText(status) {
        switch (status) {
        case "granted": return "Allowed";
        case "denied":  return "Denied";
        case "auto":    return "Allowed automatically";
        case "waiting": return "Waiting for your answer";
        case "blocked": return "Blocked";
        }
        return status;
    }

    function ago(ms) {
        if (!ms) return "not used yet";
        var s = Math.max(0, (Date.now() - ms) / 1000);
        if (s < 90) return "used just now";
        if (s < 5400) return "used " + Math.round(s / 60) + " min ago";
        if (s < 129600) return "used " + Math.round(s / 3600) + " h ago";
        return "used " + Math.round(s / 86400) + " days ago";
    }

    Connections {
        target: StoandlClient
        enabled: dialog.visible
        function onPermissionRequestsChanged(rows) { dialog.reload(); }
    }

    ColumnLayout {
        spacing: 0
        Layout.preferredWidth: applicationWindow().dialogWidth(28)

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.smallSpacing
            visible: !dialog.pluginsOn
            type: Kirigami.MessageType.Information
            text: "Plugins are off (Settings → Apps & plugins), so apps aren't asked and everything is allowed except the watch microphone."
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.smallSpacing
            visible: dialog.unseenWaiting > 0
            type: Kirigami.MessageType.Warning
            text: PlainText.inline(dialog.appTitle + " is waiting for an answer. Until then it's refused.")
            actions: [
                Kirigami.Action {
                    text: "Ask later"
                    icon.name: "appointment-soon-symbolic"
                    tooltip: "Stop the prompts and banners for now, without deciding"
                    onTriggered: dialog.decide("", "later")
                }
            ]
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.smallSpacing
            visible: dialog.pluginsOn && dialog.requiredMissing.length > 0
            type: Kirigami.MessageType.Information
            text: PlainText.inline(dialog.appTitle + " needs these to work: "
                  + dialog.requiredMissing.map(function (r) { return r.label; }).join(", ") + ".")
        }

        QQC2.Label {
            visible: dialog.rows.length === 0
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.largeSpacing
            wrapMode: Text.WordWrap
            opacity: 0.7
            text: "This app hasn't asked for any permission."
        }

        Repeater {
            model: dialog.rows
            delegate: ColumnLayout {
                id: permRow
                required property var modelData
                required property int index
                readonly property bool decided: modelData.status === "granted" || modelData.status === "denied"
                readonly property bool undecided: modelData.status === "auto" || modelData.status === "waiting"
                Layout.fillWidth: true
                spacing: 0

                Kirigami.Separator { Layout.fillWidth: true; visible: permRow.index > 0 }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.margins: Kirigami.Units.largeSpacing
                    spacing: Kirigami.Units.largeSpacing

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing
                            QQC2.Label {
                                Layout.fillWidth: true
                                text: permRow.modelData.label
                                wrapMode: Text.WordWrap
                            }
                            // Dangerous (notifications): every policy asks, even Never.
                            Kirigami.Icon {
                                visible: permRow.modelData.kind === "dangerous"
                                source: "dialog-warning-symbolic"
                                color: Kirigami.Theme.neutralTextColor
                                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                                HoverHandler { id: dangerHover }
                                QQC2.ToolTip.text: "Sensitive: asked even when the policy says Never"
                                QQC2.ToolTip.visible: dangerHover.hovered
                            }
                            // Nothing when the app doesn't say: that isn't the same as optional.
                            StatusChip {
                                visible: permRow.modelData.required === "required" || permRow.modelData.required === "optional"
                                label: permRow.modelData.required === "required" ? "Required" : "Optional"
                                tint: permRow.modelData.required === "required" ? Kirigami.Theme.highlightColor
                                                                                : Kirigami.Theme.disabledTextColor
                            }
                        }
                        QQC2.Label {
                            Layout.fillWidth: true
                            visible: (permRow.modelData.reason || "") !== ""
                            text: permRow.modelData.reason || ""
                            font: Kirigami.Theme.smallFont
                            wrapMode: Text.WordWrap
                            textFormat: Text.PlainText
                        }
                        QQC2.Label {
                            Layout.fillWidth: true
                            text: dialog.statusText(permRow.modelData.status) + " · " + dialog.ago(permRow.modelData.lastUsed)
                            color: permRow.modelData.status === "waiting" ? Kirigami.Theme.neutralTextColor
                                 : permRow.modelData.status === "denied" || permRow.modelData.status === "blocked"
                                   ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.textColor
                            font: Kirigami.Theme.smallFont
                            opacity: 0.8
                            wrapMode: Text.WordWrap
                        }
                        QQC2.Label {
                            Layout.fillWidth: true
                            text: permRow.modelData.key
                            font.family: "monospace"
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            opacity: 0.5
                            elide: Text.ElideRight
                        }
                    }

                    QQC2.Switch {
                        visible: permRow.decided
                        checked: permRow.modelData.status === "granted"
                        QQC2.ToolTip.text: checked ? "Deny" : "Allow"
                        QQC2.ToolTip.visible: hovered
                        onToggled: dialog.decide(permRow.modelData.key, checked ? "allow" : "deny")
                    }
                    QQC2.ToolButton {
                        visible: permRow.undecided
                        icon.name: "dialog-cancel-symbolic"
                        display: QQC2.AbstractButton.IconOnly
                        QQC2.ToolTip.text: "Deny"
                        QQC2.ToolTip.visible: hovered
                        onClicked: dialog.decide(permRow.modelData.key, "deny")
                    }
                    QQC2.ToolButton {
                        visible: permRow.undecided
                        icon.name: "dialog-ok-apply-symbolic"
                        display: QQC2.AbstractButton.IconOnly
                        QQC2.ToolTip.text: "Allow"
                        QQC2.ToolTip.visible: hovered
                        onClicked: dialog.decide(permRow.modelData.key, "allow")
                    }
                    QQC2.ToolButton {
                        visible: !permRow.undecided
                        icon.name: "edit-undo-symbolic"
                        display: QQC2.AbstractButton.IconOnly
                        QQC2.ToolTip.text: "Reset: undecided, the app asks again"
                        QQC2.ToolTip.visible: hovered
                        onClicked: dialog.decide(permRow.modelData.key, "reset")
                    }
                }
            }
        }

        // --- what the app sent and received (AppDataUsage), recorded with plugins on or off ---
        Kirigami.Heading {
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.largeSpacing * 2
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            level: 4
            text: "Network (30 days)"
        }
        ReadErrorMessage {
            id: usageError
            Layout.fillWidth: true
            reads: ["appDataUsage", "pluginActionLog"]
            what: "network use"
        }
        QQC2.Label {
            visible: dialog.usageLoaded && dialog.network.length === 0 && !usageError.failed
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.largeSpacing
            wrapMode: Text.WordWrap
            opacity: 0.7
            text: "It hasn't used the network in the last 30 days."
        }
        Repeater {
            model: dialog.network
            delegate: ColumnLayout {
                id: netRow
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
                Layout.topMargin: Kirigami.Units.smallSpacing
                spacing: 0
                QQC2.Label {
                    Layout.fillWidth: true
                    text: netRow.modelData.target
                    elide: Text.ElideMiddle
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    text: DataUsage.line(netRow.modelData.sent + netRow.modelData.received, netRow.modelData.mobile,
                                         netRow.modelData.requests)
                          + (netRow.modelData.declared ? "" : " · not in its manifest")
                    color: netRow.modelData.declared ? Kirigami.Theme.textColor : Kirigami.Theme.neutralTextColor
                    font: Kirigami.Theme.smallFont
                    opacity: 0.8
                    wrapMode: Text.WordWrap
                }
            }
        }

        // --- what it had plugins do (PluginActionLog), newest first; only shown once it has ---
        Kirigami.Heading {
            visible: dialog.actions.length > 0
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.largeSpacing * 2
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            level: 4
            text: "Recent plugin actions"
        }
        Repeater {
            model: dialog.actions
            delegate: ColumnLayout {
                id: actionRow
                required property var modelData
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
                Layout.topMargin: Kirigami.Units.smallSpacing
                spacing: 0
                QQC2.Label {
                    Layout.fillWidth: true
                    text: actionRow.modelData.plugin + " · " + actionRow.modelData.action
                    elide: Text.ElideRight
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    text: dialog.when(actionRow.modelData.at)
                          + (actionRow.modelData.error !== "" ? " · failed: " + actionRow.modelData.error : "")
                    color: actionRow.modelData.error !== "" ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.textColor
                    font: Kirigami.Theme.smallFont
                    opacity: 0.8
                    wrapMode: Text.WordWrap
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    visible: actionRow.modelData.args !== ""
                    text: actionRow.modelData.args
                    font.family: "monospace"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    opacity: 0.5
                    elide: Text.ElideRight
                }
            }
        }
        Item { Layout.preferredHeight: Kirigami.Units.largeSpacing }
    }
}
