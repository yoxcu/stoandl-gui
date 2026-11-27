import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kirigamiaddons.formcard as FormCard
import org.stoandl.gui
import "DataUsage.js" as DataUsage

// Apps & Faces → Data usage (AppDataUsage): what each watchapp sent and received over the last 7 or 30 days,
// heaviest first, with the part that went over mobile data; a row opens into the domains (or the local network)
// the traffic went to, each with its own totals. Only app traffic counts: PebbleKit JS, plugins and stoandl's
// weather answers for apps, not extensions or stoandl's own syncs. Read-only, recorded with plugins on or off.
Kirigami.ScrollablePage {
    id: page
    objectName: "dataUsage"
    title: "Data usage"

    // The periods the picker offers; libpebble3 keeps 30 days.
    readonly property var periods: [7, 30]
    property int days: 30
    property var rows: []        // appDataUsage(): one per app and permission, heaviest app first
    property bool loaded: false
    // Apps whose domains are shown (appUuid → true).
    property var expanded: ({})

    // Per app, in the daemon's order: {appUuid, appName, total, mobile, requests, domains[]}.
    readonly property var apps: {
        var byApp = {};
        var order = [];
        page.rows.forEach(function (r) {
            var a = byApp[r.appUuid];
            if (!a) {
                a = byApp[r.appUuid] = { appUuid: r.appUuid, appName: r.appName, total: 0, mobile: 0, requests: 0, domains: [] };
                order.push(r.appUuid);
            }
            a.total += r.sent + r.received;
            a.mobile += r.mobile;
            a.requests += r.requests;
            a.domains.push(r);
        });
        return order.map(function (u) { return byApp[u]; });
    }

    function periodText(d) { return d === 1 ? "Today" : "Last " + d + " days"; }

    function reload() {
        if (!StoandlClient.daemonUp) { page.rows = []; page.loaded = false; return; }
        StoandlClient.fetch(page, ["appDataUsage", page.days], function (rows) {
            page.rows = rows;
            page.loaded = true;
        });
    }

    function setDays(d) {
        if (d === page.days) return;
        page.days = d;
        page.reload();
    }

    function toggle(uuid) {
        var e = Object.assign({}, page.expanded);
        e[uuid] = !e[uuid];
        page.expanded = e;
    }

    Component.onCompleted: page.reload()

    Connections {
        target: StoandlClient
        function onDaemonUpChanged() { page.reload(); }
    }

    // Headless smoke (STOANDL_SMOKE_MS): the apps with their totals and domains, then the 7-day period and back.
    function smokeExercise() {
        var log = function (label) {
            console.log("stoandl-smoke: data usage " + label + " " + page.days + " days: " + page.apps.map(function (a) {
                return a.appName + "=" + a.total + "/" + a.mobile + " [" + a.domains.map(function (d) {
                    return d.target + (d.declared ? "" : "(undeclared)") + "=" + (d.sent + d.received);
                }).join(", ") + "]";
            }).join("; ") + (page.apps.length === 0 ? "none" : ""));
        };
        log("rows");
        if (page.apps.length > 0) page.toggle(page.apps[0].appUuid);
        var win = applicationWindow();
        win.smokeWhenIdle(function () {
            page.setDays(7);
            win.smokeWhenIdle(function () {
                log("period");
                page.setDays(30);
            });
        });
    }

    actions: [
        Kirigami.Action {
            icon.name: "view-refresh-symbolic"
            text: "Refresh"
            enabled: StoandlClient.daemonUp
            shortcut: StandardKey.Refresh
            onTriggered: page.reload()
        }
    ]

    ColumnLayout {
        spacing: 0

        DaemonPlaceholder {
            visible: !StoandlClient.daemonUp
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 4
        }

        ReadErrorMessage {
            id: readError
            Layout.fillWidth: true
            reads: ["appDataUsage"]
            what: "data usage"
        }

        FormCard.FormCard {
            visible: StoandlClient.daemonUp
            Layout.topMargin: Kirigami.Units.largeSpacing
            FormCard.FormButtonDelegate {
                text: "Period"
                description: page.periodText(page.days)
                onClicked: {
                    pickerLoader.active = true;
                    pickerLoader.item.choose("Period", page.periods.map(page.periodText), page.periods.indexOf(page.days),
                                             function (index) { page.setDays(page.periods[index]); });
                }
            }
        }

        Kirigami.PlaceholderMessage {
            visible: StoandlClient.daemonUp && page.loaded && page.apps.length === 0 && !readError.failed
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 3
            icon.name: "network-wireless-symbolic"
            text: "No app traffic in the " + page.periodText(page.days).toLowerCase()
            explanation: "When a watchapp's phone side or a plugin reaches the network, what it sent and received shows here, per domain."
        }

        Repeater {
            model: page.apps
            delegate: ColumnLayout {
                id: appRow
                required property var modelData
                readonly property bool open: page.expanded[appRow.modelData.appUuid] === true
                Layout.fillWidth: true
                spacing: 0

                FormCard.FormCard {
                    Layout.topMargin: Kirigami.Units.largeSpacing

                    FormCard.AbstractFormDelegate {
                        Layout.fillWidth: true
                        onClicked: page.toggle(appRow.modelData.appUuid)
                        contentItem: RowLayout {
                            spacing: Kirigami.Units.largeSpacing
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                QQC2.Label {
                                    Layout.fillWidth: true
                                    text: appRow.modelData.appName
                                    elide: Text.ElideRight
                                }
                                QQC2.Label {
                                    Layout.fillWidth: true
                                    text: DataUsage.line(appRow.modelData.total, appRow.modelData.mobile, appRow.modelData.requests)
                                    font: Kirigami.Theme.smallFont
                                    opacity: 0.7
                                    wrapMode: Text.WordWrap
                                }
                            }
                            Kirigami.Icon {
                                source: appRow.open ? "go-up-symbolic" : "go-down-symbolic"
                                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            }
                        }
                    }

                    Repeater {
                        model: appRow.open ? appRow.modelData.domains : []
                        delegate: FormCard.AbstractFormDelegate {
                            id: domainRow
                            required property var modelData
                            Layout.fillWidth: true
                            background: null
                            hoverEnabled: false
                            contentItem: ColumnLayout {
                                spacing: 0
                                QQC2.Label {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: Kirigami.Units.largeSpacing
                                    text: domainRow.modelData.target
                                    elide: Text.ElideMiddle
                                }
                                QQC2.Label {
                                    Layout.fillWidth: true
                                    Layout.leftMargin: Kirigami.Units.largeSpacing
                                    text: DataUsage.line(domainRow.modelData.sent + domainRow.modelData.received,
                                                         domainRow.modelData.mobile, domainRow.modelData.requests)
                                          + " · " + DataUsage.size(domainRow.modelData.sent) + " sent"
                                          + (domainRow.modelData.declared ? "" : " · not in its manifest")
                                    color: domainRow.modelData.declared ? Kirigami.Theme.textColor : Kirigami.Theme.neutralTextColor
                                    font: Kirigami.Theme.smallFont
                                    opacity: 0.7
                                    wrapMode: Text.WordWrap
                                }
                            }
                        }
                    }
                }
            }
        }

        FormCard.FormSectionText {
            visible: StoandlClient.daemonUp
            text: "Counts what watchapps' phone side (PebbleKit JS) and plugins sent and received, and the weather stoandl answers for them. Extensions and stoandl's own syncs aren't counted. Mobile is what went over a cellular connection; without NetworkManager nothing counts as mobile."
        }
    }

    Loader {
        id: pickerLoader
        active: false
        sourceComponent: OptionPicker {}
    }
}
