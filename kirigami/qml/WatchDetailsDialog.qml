import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Dialogs as Dialogs
import org.kde.kirigami as Kirigami
import org.stoandl.gui

// Watch details (opened by tapping the connected-watch hero card). Holds the
// hardware facts that used to live in the inline HARDWARE list, plus the
// developer connection, language picker and rename (handoff §4d). The low-level
// diagnostic / recovery tools moved to Settings → Diagnostics & developer. Bottom sheet on mobile /
// popup on desktop — Kirigami.Dialog adapts.
Kirigami.Dialog {
    id: dialog

    signal forgetRequested(string name)
    signal repairRequested(string name)
    // Check for updates: the Watch page asks and toasts the answer (its own action does the same).
    signal updateCheckRequested()

    // 'main' | 'language'
    property string view: "main"
    property var details: ({})
    property bool devOn: false
    // Why the developer connection isn't running: its last start failed (DevConnectionStatus error:).
    property string devError: ""
    property var languages: []
    property string currentLang: "English (US)"
    // Language-install progress: langBusy shows the bar; langPercent < 0 = indeterminate (no % yet).
    property bool langBusy: false
    property int langPercent: -1
    // Firmware: StoandlClient's cached, asynchronous CheckFirmware answer (the Watch page keeps it
    // current), shown beside the version; "Check for updates" asks again and toasts the outcome.
    readonly property var fw: StoandlClient.firmwareInfo
    readonly property string fwState: StoandlClient.firmwareChecking ? "checking…"
        : fw.kind === "ok" ? (fw.updateAvailable ? fw.latest + " available" : "up to date")
        : ""

    title: view === "language" ? "Watch language"
         : (details.name ? (details.name + (details.code ? " · " + details.code : "")) : "Watch")

    preferredWidth: applicationWindow().dialogWidth(25)
    standardButtons: QQC2.Dialog.Close
    showCloseButton: true

    function toast(msg) { applicationWindow().showPassiveNotification(msg); }

    // Opens at once; the facts fill in as their reads answer.
    function openFor() {
        view = "main";
        // Not the last opening's watch: the actions that name it wait for this one's details.
        details = ({});
        open();
        if (!StoandlClient.daemonUp)
            return;
        StoandlClient.fetch(dialog, [["watchDetails"], ["devConnectionStatus"], ["listLanguages"]], function (r) {
            dialog.details = (r[0].kind === "ok") ? r[0] : ({});
            dialog.applyDevStatus(r[1]);
            dialog.applyLanguages(r[2]);
        });
    }

    function applyDevStatus(st) {
        dialog.devOn = st.active === true;
        dialog.devError = st.kind === "error" ? (st.tail || "unknown error") : "";
    }

    // The switch's start/stop; false when the daemon refused (the switch then reverts).
    function setDevConnection(on) {
        var r = on ? StoandlClient.startDevConnection() : StoandlClient.stopDevConnection();
        if (r.kind !== "ok") {
            dialog.toast("Developer connection: " + (r.tail || r.kind));
            return false;
        }
        dialog.devOn = on;
        dialog.devError = "";
        if (on)
            devRecheck.restart();
        else
            dialog.toast("Developer connection stopped");
        return true;
    }

    // The server binds after StartDevConnection answers: a taken port shows in the status a moment later
    // (the inline message, and the switch reads off).
    function recheckDevConnection() {
        dialog.applyDevStatus(StoandlClient.devConnectionStatus());
        if (dialog.devOn)
            dialog.toast("Developer connection · listening on port 9000");
    }
    Timer {
        id: devRecheck
        interval: 600
        onTriggered: dialog.recheckDevConnection()
    }

    // Smoke (mock only): a start whose bind fails, with MOCK_DEV_ERROR, shows the message; then stops.
    function smokeDevConnection() {
        dialog.setDevConnection(true);
        devRecheck.stop();
        dialog.recheckDevConnection();
        console.log("stoandl-smoke: developer connection on=" + dialog.devOn + " error='" + dialog.devError
                    + "' message='" + (dialog.devError !== "" ? devErrorMessage.text : "") + "'");
        dialog.setDevConnection(false);
    }

    function loadLanguages() {
        if (StoandlClient.daemonUp)
            StoandlClient.fetch(dialog, ["listLanguages"], dialog.applyLanguages);
    }

    function applyLanguages(rows) {
        languages = rows;
        // Reset first so a snapshot with no installed pack doesn't show a stale one.
        currentLang = "—";
        for (var i = 0; i < rows.length; ++i) {
            if (rows[i].installed) { currentLang = rows[i].displayName; break; }
        }
    }

    Connections {
        target: StoandlClient
        function onLanguageStatus(kind, percent, detail) {
            if (kind === "success") { dialog.langBusy = false; dialog.langPercent = -1; dialog.toast("Language pack installed"); dialog.loadLanguages(); }
            else if (kind === "failed") { dialog.langBusy = false; dialog.langPercent = -1; dialog.toast("Language install failed: " + detail); }
            else if (kind === "disconnected") { dialog.langBusy = false; dialog.langPercent = -1; dialog.toast("Watch disconnected during install"); }
            else if (kind === "timeout") { dialog.langBusy = false; dialog.langPercent = -1; dialog.toast("Language install timed out"); }
            else if (kind !== "idle" && kind !== "notready") { dialog.langBusy = true; dialog.langPercent = percent; }
        }
    }

    // A label/value fact row.
    component DetailRow: RowLayout {
        property string label
        property string value
        property bool mono: false
        Layout.fillWidth: true
        spacing: Kirigami.Units.largeSpacing
        QQC2.Label { text: parent.label; opacity: 0.7 }
        Item { Layout.fillWidth: true }
        QQC2.Label {
            text: parent.value
            horizontalAlignment: Text.AlignRight
            font.family: parent.mono ? "monospace" : Kirigami.Theme.defaultFont.family
            font.bold: true
            elide: Text.ElideRight
        }
    }

    // An action row in the main list.
    component ActionRow: QQC2.ItemDelegate {
        property string iconName
        property bool danger: false
        property bool soon: false
        Layout.fillWidth: true
        contentItem: RowLayout {
            spacing: Kirigami.Units.largeSpacing
            Kirigami.Icon {
                source: parent.parent.iconName
                color: parent.parent.danger ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.textColor
                implicitWidth: Kirigami.Units.iconSizes.smallMedium
                implicitHeight: Kirigami.Units.iconSizes.smallMedium
            }
            QQC2.Label {
                Layout.fillWidth: true
                text: parent.parent.text
                color: parent.parent.danger ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.textColor
            }
            StatusChip {
                visible: parent.parent.soon
                label: "SOON"
                tint: Kirigami.Theme.disabledTextColor
            }
        }
    }

    ColumnLayout {
        spacing: 0
        // Keep the dialog from collapsing when an empty view is hidden.
        Layout.preferredWidth: applicationWindow().dialogWidth(25)

        // ============ MAIN VIEW ============
        ColumnLayout {
            visible: dialog.view === "main"
            Layout.fillWidth: true
            spacing: 0

            // Detail facts.
            ColumnLayout {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.largeSpacing
                spacing: Kirigami.Units.smallSpacing

                DetailRow { label: "Model";     value: dialog.details.model || "—" }
                DetailRow { label: "Platform";  value: dialog.details.platform || "—" }
                DetailRow { label: "Transport"; value: dialog.details.transport || "—" }

                // Firmware row + permanent "What's new" link.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.largeSpacing
                    QQC2.Label { text: "Firmware"; opacity: 0.7 }
                    Item { Layout.fillWidth: true }
                    QQC2.Label { text: dialog.details.firmware || "—"; font.bold: true }
                    QQC2.Label {
                        visible: dialog.fwState !== ""
                        text: dialog.fwState
                        font: Kirigami.Theme.smallFont
                        opacity: 0.7
                    }
                    QQC2.ToolButton {
                        text: "What’s new"
                        icon.name: "globe-symbolic"
                        display: QQC2.AbstractButton.TextBesideIcon
                        flat: true
                        onClicked: {
                            if (dialog.fw.kind === "ok" && dialog.fw.changelogUrl)
                                Qt.openUrlExternally(dialog.fw.changelogUrl);
                            else if (StoandlClient.firmwareChecking)
                                dialog.toast("Still checking for updates…");
                            else
                                dialog.toast("No changelog available");
                        }
                    }
                }

                DetailRow { label: "Serial";    value: dialog.details.serial || "—"; mono: true }
                DetailRow { label: "Battery";   value: dialog.details.battery ? dialog.details.battery + "%" : "—" }
                DetailRow { label: "Last sync"; value: dialog.details.lastSync || "—" }

                Kirigami.Separator { Layout.fillWidth: true; Layout.topMargin: Kirigami.Units.smallSpacing }

                // Developer connection — toggle.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.largeSpacing
                    ColumnLayout {
                        spacing: 0
                        QQC2.Label { text: "Developer connection" }
                        QQC2.Label {
                            text: "SDK / CloudPebble bridge on port 9000"
                            font: Kirigami.Theme.smallFont
                            opacity: 0.7
                        }
                    }
                    Item { Layout.fillWidth: true }
                    QQC2.Switch {
                        checked: dialog.devOn
                        onToggled: {
                            if (!dialog.setDevConnection(checked))
                                checked = Qt.binding(function () { return dialog.devOn; });   // revert
                        }
                    }
                }
                Kirigami.InlineMessage {
                    id: devErrorMessage
                    Layout.fillWidth: true
                    visible: dialog.devError !== ""
                    type: Kirigami.MessageType.Error
                    text: "Developer connection failed: " + dialog.devError
                }
            }

            Kirigami.Separator { Layout.fillWidth: true }

            // Language row -> picker.
            QQC2.ItemDelegate {
                Layout.fillWidth: true
                onClicked: dialog.view = "language"
                contentItem: RowLayout {
                    spacing: Kirigami.Units.largeSpacing
                    Kirigami.Icon { source: "globe-symbolic"; implicitWidth: Kirigami.Units.iconSizes.smallMedium; implicitHeight: Kirigami.Units.iconSizes.smallMedium }
                    QQC2.Label { text: "Language"; Layout.fillWidth: true }
                    QQC2.Label { text: dialog.currentLang; opacity: 0.7 }
                    Kirigami.Icon { source: "go-next-symbolic"; implicitWidth: Kirigami.Units.iconSizes.small; implicitHeight: Kirigami.Units.iconSizes.small; opacity: 0.6 }
                }
            }

            Kirigami.Separator { Layout.fillWidth: true }

            // Main actions.
            ActionRow {
                text: "Rename watch…"; iconName: "document-edit-symbolic"
                enabled: !!dialog.details.name
                onClicked: renameDialog.openFor()
            }
            ActionRow {
                text: "Capture screenshot"; iconName: "camera-photo-symbolic"
                enabled: !("screenshot" in StoandlClient.tasks)
                // A watch task: Main.qml shows the result.
                onClicked: {
                    var r = StoandlClient.takeScreenshot();
                    if (!r.ok)
                        dialog.toast("Screenshot: " + (r.tail || r.kind));
                }
            }
            ActionRow {
                text: StoandlClient.firmwareChecking ? "Checking for updates…" : "Check for updates"
                iconName: "view-refresh-symbolic"
                enabled: StoandlClient.daemonUp && !StoandlClient.firmwareChecking
                onClicked: dialog.updateCheckRequested()
            }
            ActionRow {
                text: "Re-pair watch…"; iconName: "network-bluetooth-symbolic"
                enabled: !!dialog.details.name
                onClicked: {
                    var name = dialog.details.name || "";
                    dialog.close();
                    dialog.repairRequested(name);
                }
            }
            ActionRow {
                text: "Forget watch"; iconName: "edit-delete-remove-symbolic"; danger: true
                enabled: !!dialog.details.name
                onClicked: {
                    var name = dialog.details.name || "";
                    dialog.close();
                    dialog.forgetRequested(name);
                }
            }
        }

        // ============ LANGUAGE VIEW ============
        ColumnLayout {
            visible: dialog.view === "language"
            Layout.fillWidth: true
            spacing: 0

            ActionRow {
                text: "Back"; iconName: "go-previous-symbolic"
                onClicked: dialog.view = "main"
            }
            ActionRow {
                text: "Install from file…"; iconName: "document-open-symbolic"
                enabled: !dialog.langBusy
                onClicked: pblDialog.open()
            }
            Kirigami.Separator { Layout.fillWidth: true }

            QQC2.Label {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.largeSpacing
                text: "Load a language pack onto the watch. The current one is marked."
                font: Kirigami.Theme.smallFont
                opacity: 0.7
                wrapMode: Text.WordWrap
            }

            // Live install progress (the daemon can take up to ~3 min); mirrors the firmware banner.
            LazyProgressBar {
                shown: dialog.visible && dialog.langBusy   // the dialog is kept after it closes
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                Layout.rightMargin: Kirigami.Units.largeSpacing
                Layout.bottomMargin: Kirigami.Units.largeSpacing
                value: dialog.langPercent < 0 ? 0 : dialog.langPercent
                indeterminate: dialog.langPercent < 0
            }

            Repeater {
                model: dialog.languages
                delegate: QQC2.ItemDelegate {
                    id: langRow
                    required property var modelData
                    Layout.fillWidth: true
                    onClicked: {
                        if (modelData.installed) {
                            dialog.toast(modelData.displayName + " already loaded");
                            return;
                        }
                        var r = StoandlClient.installLanguage(modelData.id);
                        if (r.ok) { dialog.langBusy = true; dialog.langPercent = -1; }
                        dialog.toast(r.ok ? ("Loading " + modelData.displayName + " onto watch…")
                                          : ("Language: " + (r.tail || r.kind)));
                    }
                    contentItem: RowLayout {
                        spacing: Kirigami.Units.largeSpacing
                        Kirigami.Icon {
                            source: "globe-symbolic"
                            color: langRow.modelData.installed ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
                            implicitWidth: Kirigami.Units.iconSizes.smallMedium
                            implicitHeight: Kirigami.Units.iconSizes.smallMedium
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            QQC2.Label { text: langRow.modelData.displayName }
                            QQC2.Label { text: langRow.modelData.id + " · " + langRow.modelData.source; font: Kirigami.Theme.smallFont; opacity: 0.7 }
                        }
                        Kirigami.Icon {
                            visible: langRow.modelData.installed
                            source: "checkmark-symbolic"
                            color: Kirigami.Theme.highlightColor
                            implicitWidth: Kirigami.Units.iconSizes.small
                            implicitHeight: Kirigami.Units.iconSizes.small
                        }
                    }
                }
            }
        }
    }

    // A .pbl you already have (one the catalog doesn't list); progress comes as for a catalog pack.
    Dialogs.FileDialog {
        id: pblDialog
        title: "Install a language pack (.pbl)"
        nameFilters: ["Pebble language packs (*.pbl)", "All files (*)"]
        onAccepted: {
            var r = StoandlClient.sideloadLanguage(selectedFile);   // absolute daemon-side path (co-located)
            if (r.ok) { dialog.langBusy = true; dialog.langPercent = -1; }
            dialog.toast(r.ok ? "Loading " + decodeURIComponent(("" + selectedFile).split("/").pop()) + " onto the watch…"
                              : "Language: " + (r.tail || r.kind));
        }
    }

    // --- rename ------------------------------------------------------------
    Kirigami.PromptDialog {
        id: renameDialog
        title: "Rename watch"
        standardButtons: QQC2.Dialog.NoButton

        function openFor() { nameField.text = dialog.details.name || ""; open(); }

        ColumnLayout {
            spacing: Kirigami.Units.largeSpacing
            QQC2.Label { Layout.fillWidth: true; wrapMode: Text.WordWrap; text: "Choose a display name for this watch." }
            QQC2.TextField { id: nameField; Layout.fillWidth: true; placeholderText: "Watch name" }
        }
        customFooterActions: [
            Kirigami.Action {
                text: "Rename"
                icon.name: "document-edit-symbolic"
                enabled: nameField.text.trim() !== ""
                onTriggered: {
                    var r = StoandlClient.setWatchNickname(dialog.details.name || "", nameField.text.trim());
                    if (r.ok) {
                        dialog.toast("Renamed to " + nameField.text.trim());
                        StoandlClient.refreshWatches();
                        dialog.close();
                    } else {
                        dialog.toast("Rename failed: " + (r.tail || r.kind));
                    }
                    renameDialog.close();
                }
            },
            Kirigami.Action { text: "Cancel"; icon.name: "dialog-cancel-symbolic"; onTriggered: renameDialog.close() }
        ]
    }
}
