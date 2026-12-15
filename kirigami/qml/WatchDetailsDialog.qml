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
    // The packs on the watch (LanguagePacks: {kind, slotsMax, packs}); kind ok only on firmware that keeps
    // several (PebbleOS 4.42), unavailable on one-pack firmware, where the section stays hidden.
    property var langPacks: ({})
    readonly property bool multiPack: langPacks.kind === "ok"
    readonly property var packs: multiPack ? langPacks.packs : []
    readonly property bool slotsFull: multiPack && packs.length >= langPacks.slotsMax
    // A switch or removal on its way to the watch.
    property bool langSwitching: false
    readonly property bool langLocked: langBusy || langSwitching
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
        StoandlClient.fetch(dialog, [["watchDetails"], ["devConnectionStatus"]], function (r) {
            dialog.details = (r[0].kind === "ok") ? r[0] : ({});
            dialog.applyDevStatus(r[1]);
        });
        // Apart: both may wait on the watch or the network, the facts above don't.
        dialog.loadLanguages();
    }

    function applyDevStatus(st) {
        dialog.devOn = st.active === true;
        dialog.devError = st.kind === "error" ? (st.tail || "unknown error") : "";
    }

    // The switch's start/stop. A start answers once the server listens or its bind failed (a taken port:
    // the inline message, and the switch reads off); the switch reads on meanwhile. A refused stop leaves it
    // on. `done` (the smoke) runs after a start's answer.
    function setDevConnection(on, done) {
        dialog.devError = "";
        if (!on) {
            var r = StoandlClient.stopDevConnection();
            if (r.kind !== "ok") {
                dialog.toast("Developer connection: " + (r.tail || r.kind));
                return;
            }
            dialog.devOn = false;
            dialog.toast("Developer connection stopped");
            return;
        }
        dialog.devOn = true;
        StoandlClient.run(dialog, ["startDevConnection"], function (st) {
            dialog.devOn = st.kind === "ok";
            if (st.kind === "ok")
                dialog.toast("Developer connection · listening on port " + (st.tail || "9000"));
            else if (st.kind === "error")
                dialog.devError = st.tail || "unknown error";
            else
                dialog.toast("Developer connection: " + (st.tail || st.kind));
            if (done)
                done();
        });
    }

    // Smoke (mock only): a start whose bind fails, with MOCK_DEV_ERROR, shows the message; then stops.
    function smokeDevConnection(done) {
        dialog.setDevConnection(true, function () {
            console.log("stoandl-smoke: developer connection on=" + dialog.devOn + " error='" + dialog.devError
                        + "' message='" + (dialog.devError !== "" ? devErrorMessage.text : "") + "'");
            dialog.setDevConnection(false);
            done();
        });
    }

    // The language reads' own fetch owner: a fetch for `dialog` (the facts) would drop them.
    QtObject { id: langReads }

    function loadLanguages() {
        if (StoandlClient.daemonUp)
            StoandlClient.fetch(langReads, [["listLanguages"], ["languagePacks"]], function (r) {
                dialog.applyLanguages(r[0], r[1]);
            });
    }

    function applyLanguages(rows, packsMap) {
        languages = rows;
        langPacks = packsMap || ({});
        if (multiPack) {
            // The active pack, else the built-in language.
            var active = packs.find(function (p) { return p.active; });
            currentLang = active ? active.name : "English";
            return;
        }
        // Reset first so a snapshot with no installed pack doesn't show a stale one.
        currentLang = "—";
        for (var i = 0; i < rows.length; ++i) {
            if (rows[i].installed) { currentLang = rows[i].displayName; break; }
        }
    }

    // The pack on the watch a catalog row's locale is in (ListLanguages names its slot), or null (one-pack
    // firmware: always null).
    function packFor(row) {
        return row.slot >= 0 ? (packs.find(function (p) { return p.slot === row.slot; }) || null) : null;
    }

    // A catalog row: a locale already in a slot is switched to, not installed again (the daemon refuses that),
    // unless the slot holds an English font pack: characters only, nothing to switch to (UseLanguage refuses it).
    // By its slot: a locale could be in two (a sideload adds one beside it).
    function pickLanguage(row) {
        var onWatch = packFor(row);
        if (onWatch) {
            if (onWatch.kind !== "translation")
                dialog.toast(row.displayName + " is on the watch (characters only)");
            else if (onWatch.active)
                dialog.toast(onWatch.name + " is the watch's language");
            else
                dialog.useLanguage(String(onWatch.slot));
            return;
        }
        if (!multiPack && row.installed) {
            dialog.toast(row.displayName + " already loaded");
            return;
        }
        if (slotsFull) {
            dialog.toast("All " + langPacks.slotsMax + " language slots are in use: remove a pack first");
            return;
        }
        dialog.installLanguage(row.id, row.displayName);
    }

    function installLanguage(id, label) {
        dialog.langSwitching = true;
        StoandlClient.run(dialog, ["installLanguage", id], function (r) {
            dialog.langSwitching = false;
            if (r.ok) { dialog.langBusy = true; dialog.langPercent = -1; }
            dialog.toast(r.ok ? ("Loading " + label + " onto watch…") : ("Language: " + (r.tail || r.kind)));
        });
    }

    // UseLanguage / RemoveLanguage by slot, locale or "english"; both answer once the watch has.
    function useLanguage(pack) { dialog.packAction("useLanguage", pack); }
    function removeLanguage(pack) { dialog.packAction("removeLanguage", pack); }
    function packAction(call, pack) {
        dialog.langSwitching = true;
        StoandlClient.run(dialog, [call, pack], function (r) {
            dialog.langSwitching = false;
            dialog.toast(r.ok ? r.tail : ("Language: " + (r.tail || r.kind)));
            dialog.loadLanguages();
        });
    }

    // Remove asks first: the pack has to be downloaded again to come back.
    function confirmRemove(pack) {
        return applicationWindow().confirm("Remove " + pack.name,
            "Frees slot " + pack.slot + " on the watch." + (pack.active
                ? " It is the watch's language: removing it switches the watch to English." : ""),
            "Remove", "edit-delete-remove-symbolic", function () { dialog.removeLanguage(String(pack.slot)); });
    }

    // Smoke (mock only, MOCK_LANG=multi): the slots, a use, the duplicate locale switching, the fifth install
    // refused, a removal through its confirm, the font pack on the watch picked (not switched to), English; each
    // step once the last one's reads are in.
    function smokeLanguages() {
        var win = applicationWindow();
        function slots() {
            return dialog.packs.map(function (p) { return p.slot + ":" + p.locale + (p.active ? "*" : "") + "/" + p.kind; }).join(",");
        }
        function marks() {
            return dialog.languages.map(function (l) {
                var p = dialog.packFor(l);
                return l.isoLocal + "=" + (p ? "slot" + p.slot : dialog.slotsFull ? "full" : l.source);
            }).join(",");
        }
        dialog.view = "language";
        console.log("stoandl-smoke: language packs kind=" + dialog.langPacks.kind + " slots=" + dialog.packs.length
                    + "/" + dialog.langPacks.slotsMax + " [" + slots() + "] current=" + dialog.currentLang
                    + " catalog [" + marks() + "] section=" + packSection.visible);
        if (!dialog.multiPack)
            return;
        dialog.useLanguage("1");
        win.smokeWhenIdle(function () {
            console.log("stoandl-smoke: language use slot 1 -> current=" + dialog.currentLang + " [" + slots() + "]");
            var de = dialog.languages.find(function (l) { return l.isoLocal === "de_DE"; });
            dialog.pickLanguage(de);   // on the watch: switched to, not installed
            win.smokeWhenIdle(function () {
                console.log("stoandl-smoke: language duplicate de_DE -> current=" + dialog.currentLang);
                var es = dialog.languages.find(function (l) { return !dialog.packFor(l); });
                StoandlClient.run(dialog, ["installLanguage", es.id], function (r) {
                    console.log("stoandl-smoke: language fifth install " + es.isoLocal + " -> " + r.kind + ":" + r.tail);
                });
                win.smokeWhenIdle(function () {
                    var active = dialog.packs.find(function (p) { return p.active; });
                    var dlg = dialog.confirmRemove(active);
                    console.log("stoandl-smoke: language remove confirm '" + dlg.title + "' · " + dlg.subtitle);
                    dlg.close();
                    dialog.removeLanguage(String(active.slot));
                    win.smokeWhenIdle(function () {
                        console.log("stoandl-smoke: language removed -> current=" + dialog.currentLang + " [" + slots()
                                    + "] catalog [" + marks() + "]");
                        var fonts = dialog.languages.find(function (l) { return l.kind === "fonts" && dialog.packFor(l); });
                        dialog.pickLanguage(fonts);   // on the watch, characters only: a toast, no UseLanguage
                        console.log("stoandl-smoke: language font pack " + fonts.isoLocal + " picked -> switching="
                                    + dialog.langSwitching + " current=" + dialog.currentLang);
                        dialog.useLanguage("english");
                        win.smokeWhenIdle(function () {
                            console.log("stoandl-smoke: language english -> current=" + dialog.currentLang + " [" + slots() + "]");
                        });
                    });
                });
            });
        });
    }

    Connections {
        target: StoandlClient
        function onLanguageStatus(kind, percent, detail) {
            var ended = { success: "Language pack installed", failed: "Language install failed: " + detail,
                          disconnected: "Watch disconnected during install", timeout: "Language install timed out" }[kind];
            if (ended !== undefined) {
                dialog.langBusy = false;
                dialog.langPercent = -1;
                dialog.toast(ended);
                // The catalog and the slots, whatever the outcome: a failed switch can still have added the pack.
                dialog.loadLanguages();
            } else if (kind !== "idle" && kind !== "notready") { dialog.langBusy = true; dialog.langPercent = percent; }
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

    // A language on the watch: built-in English or a slot's pack, with a check when it is the watch's
    // language and (a slot) a remove button.
    component PackRow: QQC2.ItemDelegate {
        id: packRow
        property string name
        property string detail
        property bool active: false
        // A fonts-only or unreadable slot: nothing to switch to, it can only be removed.
        property bool usable: true
        property bool removable: false
        signal removeRequested()
        Layout.fillWidth: true
        contentItem: RowLayout {
            spacing: Kirigami.Units.largeSpacing
            Kirigami.Icon {
                source: "globe-symbolic"
                color: packRow.active ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
                opacity: packRow.usable ? 1 : 0.5
                implicitWidth: Kirigami.Units.iconSizes.smallMedium
                implicitHeight: Kirigami.Units.iconSizes.smallMedium
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                opacity: packRow.usable ? 1 : 0.5
                QQC2.Label { text: packRow.name; Layout.fillWidth: true; elide: Text.ElideRight }
                QQC2.Label { text: packRow.detail; Layout.fillWidth: true; elide: Text.ElideRight; font: Kirigami.Theme.smallFont; opacity: 0.7 }
            }
            Kirigami.Icon {
                visible: packRow.active
                source: "checkmark-symbolic"
                color: Kirigami.Theme.highlightColor
                implicitWidth: Kirigami.Units.iconSizes.small
                implicitHeight: Kirigami.Units.iconSizes.small
            }
            QQC2.ToolButton {
                visible: packRow.removable
                icon.name: "edit-delete-remove-symbolic"
                display: QQC2.AbstractButton.IconOnly
                text: "Remove " + packRow.name
                QQC2.ToolTip.text: text
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                onClicked: packRow.removeRequested()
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
                            dialog.setDevConnection(checked);
                            checked = Qt.binding(function () { return dialog.devOn; });   // the toggle broke it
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
                enabled: !dialog.langLocked && !dialog.slotsFull
                onClicked: pblDialog.open()
            }
            Kirigami.Separator { Layout.fillWidth: true }

            // The packs on the watch (firmware that keeps several): built-in English, then one row per slot.
            ColumnLayout {
                id: packSection
                visible: dialog.multiPack
                Layout.fillWidth: true
                spacing: 0

                Kirigami.ListSectionHeader {
                    Layout.fillWidth: true
                    text: "On the watch · " + dialog.packs.length + " of " + (dialog.langPacks.slotsMax || 4) + " slots"
                }
                PackRow {
                    id: englishRow
                    enabled: !dialog.langLocked
                    name: "English"
                    detail: "built in"
                    active: !dialog.packs.some(function (p) { return p.active; })
                    onClicked: englishRow.active ? dialog.toast("English is the watch's language") : dialog.useLanguage("english")
                }
                Repeater {
                    model: dialog.packs
                    delegate: PackRow {
                        id: slotRow
                        required property var modelData
                        enabled: !dialog.langLocked
                        name: modelData.name
                        detail: modelData.locale + " · v" + modelData.version + " · slot " + modelData.slot
                                + (modelData.kind === "fonts" ? " · fonts only" : modelData.kind === "unreadable" ? " · unreadable" : "")
                        active: modelData.active
                        usable: modelData.kind === "translation"
                        removable: true
                        onClicked: slotRow.active ? dialog.toast(slotRow.modelData.name + " is the watch's language")
                                                  : dialog.useLanguage(String(slotRow.modelData.slot))
                        onRemoveRequested: dialog.confirmRemove(slotRow.modelData)
                    }
                }
                Kirigami.Separator { Layout.fillWidth: true }
            }

            QQC2.Label {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.largeSpacing
                text: dialog.multiPack
                    ? "Add a language pack to a free slot, or switch to one on the watch."
                    : "Load a language pack onto the watch. The current one is marked."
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
                    // The slot holding this locale (several-pack firmware), and whether it is the watch's language.
                    readonly property var onWatch: dialog.packFor(modelData)
                    readonly property bool current: dialog.multiPack ? (onWatch !== null && onWatch.active) : modelData.installed
                    Layout.fillWidth: true
                    enabled: !dialog.langLocked
                    onClicked: dialog.pickLanguage(modelData)
                    contentItem: RowLayout {
                        spacing: Kirigami.Units.largeSpacing
                        Kirigami.Icon {
                            source: "globe-symbolic"
                            color: langRow.current ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
                            implicitWidth: Kirigami.Units.iconSizes.smallMedium
                            implicitHeight: Kirigami.Units.iconSizes.smallMedium
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            QQC2.Label { text: langRow.modelData.displayName; Layout.fillWidth: true; elide: Text.ElideRight }
                            QQC2.Label {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: (langRow.onWatch ? ("on the watch · slot " + langRow.onWatch.slot)
                                    : dialog.slotsFull ? "remove a pack first"
                                    : (langRow.modelData.isoLocal + " · " + langRow.modelData.source))
                                    + (langRow.modelData.kind === "fonts" ? " · characters only" : "")
                                font: Kirigami.Theme.smallFont
                                opacity: 0.7
                            }
                        }
                        Kirigami.Icon {
                            visible: langRow.current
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
