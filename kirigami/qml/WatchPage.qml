import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kirigamiaddons.formcard as FormCard
import org.stoandl.gui

Kirigami.ScrollablePage {
    id: page
    objectName: "watch"
    title: "Watch"

    // Latest ListWatches snapshot (parsed in C++) + the connected row, if any.
    property var watches: []
    property var connectedWatch: null

    // Firmware: the CheckFirmware result drives the update banner; the inline
    // flash poll (UpdateFirmware -> FirmwareStatus) lives here now — no detour
    // to a separate screen (handoff §4d). The check itself is asynchronous and cached in
    // StoandlClient (it can take seconds daemon-side), so this page never waits for it.
    readonly property var fwInfo: StoandlClient.firmwareInfo
    property string fwPhase: ""     // "" = idle; else downloading/waiting/inprogress/notready/prf
    property int fwPercent: -1
    property string fwDetail: ""    // prf: the version the watch is being downgraded to
    readonly property bool fwBusy: fwPhase !== ""
    readonly property bool updateAvailable: fwInfo.kind === "ok" && fwInfo.updateAvailable === true
    // LinkPause: the user's Disconnect, and/or the Quiet Time pause (power.quiet_time_link_off).
    readonly property bool pausedByHand: StoandlClient.linkPause.split(",").indexOf("manual") >= 0
    readonly property bool pausedForQuietTime: StoandlClient.linkPause.split(",").indexOf("quiet_time") >= 0

    function toast(msg) { applicationWindow().showPassiveNotification(msg); }

    // Pull to refresh re-reads the watch list here (never the firmware check, which may go online).
    supportsRefreshing: true
    onRefreshingChanged: if (refreshing) StoandlClient.refreshWatches()

    // Sync now: weather, calendar and health, each one that is on and set up, at once (they wait on the network
    // and the watch, so without blocking); one toast when all have answered.
    property bool syncing: false
    readonly property var syncReads: ({ weather: "syncWeather", calendar: "syncCalendar", health: "syncHealth" })
    function syncNow() {
        page.syncing = true;
        StoandlClient.refreshWatches();
        StoandlClient.fetch(page, ["getSyncStatus"], function (rows) {
            // An unanswered read is not "everything is off".
            var readError = StoandlClient.readErrors["getSyncStatus"];
            if (readError !== undefined) {
                page.syncing = false;
                page.toast("Sync: " + readError);
                return;
            }
            // A service that is on but has nothing to read (no weather place, no calendar) is left out: its
            // sync would only answer that it isn't set up.
            var on = rows.filter(function (r) { return r.enabled && page.syncReads[r.service] !== undefined; });
            var services = on.filter(function (r) { return r.available; });
            if (services.length === 0) {
                page.syncing = false;
                page.toast(on.length > 0 ? "Nothing to sync yet: add a weather place or a calendar (Settings)"
                                         : "Weather, calendar and health are all off (Settings)");
                return;
            }
            var answered = 0, failed = [];
            services.forEach(function (svc) {
                StoandlClient.run(page, [page.syncReads[svc.service]], function (r) {
                    if (!r.ok)
                        failed.push(svc.service + ": " + (r.tail || r.kind));
                    if (++answered < services.length)
                        return;
                    page.syncing = false;
                    if (failed.length > 0)
                        return page.toast("Sync: " + failed.join("; "));
                    // Weather is fetched and pushed before it answers; calendar and health are only asked
                    // for (the watch streams health back, the calendar is re-read in the background).
                    var names = services.map(function (x) { return x.service; });
                    var asked = names.filter(function (n) { return n !== "weather"; });
                    var parts = names.indexOf("weather") >= 0 ? ["Weather synced"] : [];
                    if (asked.length > 0) {
                        var req = asked.join(" and ") + " sync requested";
                        parts.push(parts.length > 0 ? req : req.charAt(0).toUpperCase() + req.slice(1));
                    }
                    page.toast(parts.join("; "));
                });
            });
        });
    }

    // Check for updates (here and in the watch details): past both caches, and the answer is toasted.
    property bool fwCheckRequested: false
    function checkForUpdates() {
        page.fwCheckRequested = true;
        StoandlClient.forceFirmwareCheck();
    }
    Connections {
        target: StoandlClient
        function onFirmwareInfoChanged() {
            if (!page.fwCheckRequested || StoandlClient.firmwareChecking)
                return;
            page.fwCheckRequested = false;
            var fw = StoandlClient.firmwareInfo;
            if (fw.kind === "ok")
                page.toast(fw.updateAvailable ? ("PebbleOS " + fw.latest + " available") : "Firmware up to date");
            else if (fw.kind)
                page.toast("Firmware: " + (fw.tail || fw.kind));
        }
    }

    // The initial loads (watch list + firmware check) wait for the window's first frame, so the
    // window maps before any D-Bus round trip; see the Connections/Timer below.
    property bool loadsStarted: false

    function startLoads() {
        if (page.loadsStarted)
            return;
        page.loadsStarted = true;   // starts the poll (pollWanted), which reads at once
        if (!page.pollWanted)       // a window that isn't in front yet still gets its first list
            StoandlClient.refreshWatches();
    }

    // The 20 s safety-net poll (live updates arrive via the WatchesChanged signal; this is the
    // BluetoothStatus carrier + missed-signal fallback) runs only while this tab shows in a window in
    // front. The page is kept while another tab shows (Main.qml), and a page pushed over it, a minimised
    // window or one behind another app keep it visible, hence the application state. Each start reads at
    // once, so a tab or window coming back catches up.
    readonly property bool pollWanted: page.loadsStarted && page.visible
                                       && Qt.application.state === Qt.ApplicationActive
    onPollWantedChanged: pollWanted ? StoandlClient.startWatchPoll() : StoandlClient.stopWatchPoll()

    // The only firmware-check trigger. The key is the name:state of every watch: a watch that connects,
    // reboots after a flash or comes up in recovery gets a fresh CheckFirmware, so the update banner
    // reflects what it runs now; an unchanged key reuses StoandlClient's cached answer.
    function applyWatches(rows) {
        page.watches = rows;
        var found = null;
        var states = [];
        for (var i = 0; i < rows.length; ++i) {
            if (rows[i].connected && !found) found = rows[i];
            states.push(rows[i].name + ":" + rows[i].state);
        }
        page.connectedWatch = found;
        StoandlClient.requestFirmwareCheck(states.join(","));
    }

    // A watch coming back from a firmware install's reboot (ListWatches' updating), "" otherwise.
    function watchUpdatingLabel(w) {
        if (w.updating === "reboot")
            return "Installing PebbleOS " + w.updatingVersion + "…";
        if (w.updating === "prf")
            return "Rebooting into recovery to install " + w.updatingVersion;
        return "";
    }

    // The Battery page starts from this page's watch list (and follows watchesChanged after that).
    function openBattery() { return applicationWindow().pushPage(batteryPageComponent, { watchRows: page.watches }); }

    // The dialogs are built on first use, not with the page (a Loader each, below).
    function detailsDialogItem() { detailsLoader.active = true; return detailsLoader.item; }
    function pairDialogItem() { pairLoader.active = true; return pairLoader.item; }
    function forgetDialogItem() { forgetLoader.active = true; return forgetLoader.item; }
    function repairDialogItem() { repairLoader.active = true; return repairLoader.item; }

    // Set when the pairing dialog restarts stoandl to turn Bluetooth Classic on: the dialog opens again once
    // the daemon is back.
    property bool pairAfterRestart: false

    function connectTo(name) {
        var r = StoandlClient.connectWatch(name);
        if (!r.ok)
            page.toast("Connect failed: " + (r.tail || r.kind));
        StoandlClient.refreshWatches(); // re-fetch after mutation
    }

    // UpdateFirmware downloads the release first (seconds), so it runs without blocking; the flash
    // progress then arrives through StoandlClient's firmwareStatus.
    function updateFirmware() {
        StoandlClient.run(page, ["updateFirmware"], function (r) {
            if (r.ok) page.toast("Firmware flash started…");
            else if (r.kind === "uptodate") page.toast("Already up to date");
            else page.toast("Firmware: " + (r.tail !== "" ? r.tail : r.kind));
        });
    }

    function resumeLink() {
        var r = StoandlClient.connectWatch("");
        page.toast(r.ok ? (r.tail || "Watch connection resumed") : "Connect failed: " + (r.tail || r.kind));
        StoandlClient.refreshWatches();
    }

    function stateColor(state) {
        if (state === "connected")  return Kirigami.Theme.positiveTextColor;
        if (state === "connecting" || state === "recovery") return Kirigami.Theme.neutralTextColor;
        return Kirigami.Theme.disabledTextColor;
    }

    function transportLabel(t) {
        if (t === "classic") return "Bluetooth Classic";
        if (t === "ble")     return "Bluetooth LE";
        return t;
    }

    function fwPhaseLabel() {
        if (fwPhase === "downloading") return "Downloading firmware…";
        if (fwPhase === "waiting")     return "Preparing…";
        if (fwPhase === "inprogress")  return "Flashing… " + (fwPercent >= 0 ? fwPercent + "%" : "");
        if (fwPhase === "notready")    return "Waiting for the watch…";
        // A downgrade reboots into recovery first and is flashed from there (StoandlClient keeps
        // this phase until the recovery flash starts, across the watch's disconnect).
        if (fwPhase === "prf")         return "Rebooting into recovery to downgrade" + (fwDetail ? " to " + fwDetail : "") + "…";
        return "Working…";
    }

    // The watch list (and the firmware check a changed one starts) follows only while this tab shows,
    // in front or not; the poll's restart catches up when the tab comes back.
    Connections {
        target: StoandlClient
        enabled: page.visible
        function onWatchesChanged(rows) { page.applyWatches(rows); page.refreshing = false; }
        function onDaemonUpChanged() {
            if (StoandlClient.daemonUp && page.loadsStarted)
                StoandlClient.refreshWatches();   // → applyWatches → the firmware check
        }
    }
    // STOANDL_SMOKE_FLASH: a flash's reboot as the watch list's row says it, on whichever tab the walk is.
    Connections {
        target: StoandlClient
        enabled: StoandlClient.smokeMs > 0
        function onWatchesChanged(rows) {
            for (var i = 0; i < rows.length; ++i) {
                if (page.watchUpdatingLabel(rows[i]) !== "")
                    console.log("stoandl-smoke: watch row " + rows[i].name + " " + rows[i].state + ": "
                                + page.watchUpdatingLabel(rows[i]));
            }
        }
    }
    Connections {
        target: StoandlClient
        function onPairStatus(kind, msg) { if (pairLoader.item) pairLoader.item.handleStatus(kind, msg); }
        function onDaemonUpChanged() {
            if (StoandlClient.daemonUp && page.pairAfterRestart) {
                page.pairAfterRestart = false;
                page.pairDialogItem().openForPair();
            }
        }
        function onFindWatchResult(ok) {
            page.toast(ok ? "Ringing watch…" : "No watch ready to ring");
        }
        function onFirmwareStatus(kind, percent, detail) {
            if (kind === "success") { page.toast("Firmware flashed — watch is rebooting"); page.fwPhase = ""; page.fwPercent = -1; } // StoandlClient drops the stale firmwareInfo
            else if (kind === "failed") { page.toast("Flash failed: " + detail); page.fwPhase = ""; page.fwPercent = -1; }
            else if (kind === "timeout") { page.toast("Flash timed out"); page.fwPhase = ""; page.fwPercent = -1; }
            else if (kind === "idle") { page.fwPhase = ""; page.fwPercent = -1; } // terminal: no flash in flight → hide the banner
            else { page.fwPhase = kind; page.fwPercent = percent; page.fwDetail = detail; }
        }
    }

    // Window before data: start the loads once the window has put a frame on screen. A page recreated
    // by a tab switch gets one too (the switch repaints); the timer covers a window that doesn't
    // render (not exposed yet, minimised).
    Connections {
        target: page.Window.window
        enabled: !page.loadsStarted
        function onFrameSwapped() { Qt.callLater(page.startLoads); }
    }
    Timer {
        running: !page.loadsStarted
        interval: 500
        onTriggered: page.startLoads()
    }
    Component.onDestruction: StoandlClient.stopWatchPoll()

    // Headless smoke (STOANDL_SMOKE_MS): the pairing dialog's status line is only reached through a
    // button and a live pairing window, so hand it the daemon's two search states directly. Then push
    // the Battery page, which the card only offers with a watch connected, so a MOCK_NO_WATCH run
    // reaches its "No watch connected" state.
    function smokeExercise() {
        console.log("stoandl-smoke: firmware checking=" + StoandlClient.firmwareChecking
                    + " kind=" + (page.fwInfo.kind || "none") + " update=" + page.updateAvailable);
        var pd = page.pairDialogItem();
        pd.handleStatus("pending", "");
        var bare = pd.statusMsg;
        pd.handleStatus("pending", "Discovery paused — Bluetooth is off. Turn it on to pair.");
        console.log("stoandl-smoke: pair status bare='" + bare + "' note='" + pd.statusMsg + "'");
        pd.handleStatus("timeout", "Pairing timed out");
        console.log("stoandl-smoke: pair timeout hint=" + pd.notFound + " retry=" + pd.canRetry);
        pd.statusKind = "";
        pd.statusMsg = "";
        // With Bluetooth Classic off (mock only), the dialog offers to turn it on before it searches.
        if (StoandlClient.daemonUp && StoandlClient.daemonVersion.indexOf("mock") === 0) {
            StoandlClient.setConfig("classic.discover", "false");
            pd.openForPair();
            applicationWindow().smokeWhenIdle(function () {
                console.log("stoandl-smoke: pair dialog classic off stage=" + pd.stage);
                pd.close();
                StoandlClient.setConfig("classic.discover", "true");
            });
        }
        // The details dialog (built on first use) shows the cached firmware answer; the hero card
        // that opens it is only there with a watch connected.
        if (StoandlClient.daemonUp && page.connectedWatch !== null) {
            var dd = page.detailsDialogItem();
            dd.openFor();
            console.log("stoandl-smoke: details dialog firmware='" + dd.fwState + "'");
            dd.close();
            page.checkForUpdates();   // Check for updates: re-asks past the cache
            console.log("stoandl-smoke: firmware forced checking=" + StoandlClient.firmwareChecking);
            page.syncNow();
            applicationWindow().smokeWhenIdle(function () { console.log("stoandl-smoke: sync now done syncing=" + page.syncing); });
            // A watch task: started here, its result reported by Main.qml (smokeWhenIdle waits for it).
            var shot = StoandlClient.takeScreenshot();
            console.log("stoandl-smoke: screenshot start " + shot.kind + ":" + shot.tail
                        + " running=" + ("screenshot" in StoandlClient.tasks));
            // The developer switch (mock only: it opens port 9000 on a real daemon), MOCK_DEV_ERROR its failure.
            if (StoandlClient.daemonVersion.indexOf("mock") === 0) {
                applicationWindow().smokeWhenIdle(function () {
                    dd.openFor();
                    applicationWindow().smokeWhenIdle(function () {
                        dd.smokeDevConnection(function () {
                            dd.close();
                            // The language view's slots, switches and removal (MOCK_LANG; a no-op beyond a log line on one pack).
                            dd.openFor();
                            applicationWindow().smokeWhenIdle(function () {
                                dd.smokeLanguages();
                                applicationWindow().smokeWhenIdle(function () { dd.close(); });
                            });
                        });
                    });
                });
            }
        }
        // The known watches' case swatches as drawn (ListWatches' color/accent/shape).
        var cases = [];
        for (var i = 0; i < knownWatches.count; ++i) {
            var sw = knownWatches.itemAt(i).caseSwatch;
            cases.push(page.watches[i].name + "=" + sw.color + "/" + (sw.border.width > 1 ? sw.border.color : "none")
                       + "/" + (sw.round ? "round" : "rect") + " " + sw.width + "x" + sw.height);
        }
        console.log("stoandl-smoke: watch cases " + cases.join(", "));
        var bp = page.openBattery();
        applicationWindow().smokeWhenIdle(function () {
            console.log("stoandl-smoke: battery kind=" + (bp.insights ? bp.insights.kind : "none")
                        + " watchConnected=" + bp.watchConnected + " hasInsights=" + bp.hasInsights);
            console.log("stoandl-smoke: battery faces kind=" + bp.facesKind + " " + bp.smokeFaces());
            page.smokeLinkPause();
        });
        // STOANDL_SMOKE_FLASH=1: start a flash the way Settings → Diagnostics & developer does (sideloadFirmware, which
        // arms the firmware poll), so the phase handling — the prf walk with MOCK_FW_DOWNGRADE=1 or
        // drop — runs end to end and lands on this page's banner. The path doesn't exist: the mock
        // walks any path, a real daemon refuses it.
        if (StoandlClient.smokeFlash) {
            var r = StoandlClient.sideloadFirmware("file:///nonexistent/stoandl-smoke.pbz");
            console.log("stoandl-smoke: sideload " + r.kind);
        }
    }

    // Disconnect → paused banner → Connect (the round trip MOCK_LINK_PAUSE=manual starts halfway). The watch
    // list (and LinkPause with it) re-reads asynchronously, hence the waits.
    function smokeLinkPause() {
        var before = "byHand=" + page.pausedByHand + " quietTime=" + page.pausedForQuietTime;
        if (!page.pausedByHand) { StoandlClient.disconnectWatch(); StoandlClient.refreshWatches(); }
        applicationWindow().smokeWhenIdle(function () {
            var held = page.pausedByHand;
            page.resumeLink();
            applicationWindow().smokeWhenIdle(function () {
                console.log("stoandl-smoke: link pause " + before + " disconnect=" + held + " resumed=" + !page.pausedByHand);
                page.smokeChips();
            });
        });
    }

    // The apps muted on their own (StoandlClient.mutedApps): "NeoChat muted until 12:01" for one,
    // "Calendar and Matrix muted" for two, "3 apps muted" past that.
    function mutedAppsText(apps) {
        if (apps.length === 1) {
            var a = apps[0];
            return a.name + " muted" + (a.muteKind === "until" ? " until " + applicationWindow().formatUntil(a.mutedUntil)
                                      : a.muteKind === "weekdays" || a.muteKind === "weekends" ? " on " + a.muteKind : "");
        }
        if (apps.length === 2)
            return apps[0].name + " and " + apps[1].name + " muted";
        return apps.length + " apps muted";
    }

    function unmuteApp(name) {
        var r = StoandlClient.notifSetMute(name, "never");
        applicationWindow().showPassiveNotification(r.ok ? r.tail : "Could not unmute: " + (r.tail || r.kind));
    }

    // The notification chips (mock only: a real daemon would hold notifications back meanwhile): mute every
    // app for 30 minutes, then the chip's Resume. The mock's Calendar (always) and Matrix (weekdays) give the
    // muted-apps chip; muting Signal for an hour and unmuting the other two leaves its one-app form.
    function smokeChips() {
        if (StoandlClient.daemonVersion.indexOf("mock") !== 0)
            return;
        StoandlClient.notifSetMuteAll("30m");
        applicationWindow().smokeWhenIdle(function () {
            console.log("stoandl-smoke: watch chips muted=" + mutedChip.visible + " '" + mutedChip.text
                        + "' forwarding=" + forwardingChip.visible + " apps='" + mutedAppsChip.text + "'");
            mutedChip.triggered();
            applicationWindow().smokeWhenIdle(function () {
                console.log("stoandl-smoke: watch chips after Resume muted=" + mutedChip.visible);
                StoandlClient.notifSetMute("Signal", "1h");
                StoandlClient.notifSetMute("Calendar", "never");
                StoandlClient.notifSetMute("Matrix", "never");
                applicationWindow().smokeWhenIdle(function () {
                    console.log("stoandl-smoke: muted apps one='" + mutedAppsChip.text + "' unmute=" + mutedAppsChip.closable);
                    mutedAppsChip.triggered();
                    applicationWindow().smokeWhenIdle(function () {
                        console.log("stoandl-smoke: muted apps after Unmute shown=" + mutedAppsChip.visible);
                        StoandlClient.notifSetMute("Calendar", "always");
                        StoandlClient.notifSetMute("Matrix", "weekdays");
                        page.smokeSwitchWatch();
                    });
                });
            });
        });
    }

    // Switching watches is a manual Connect (a known watch's row): to another known watch and back (mock only,
    // like the chips).
    function smokeSwitchWatch() {
        var was = page.connectedWatch ? page.connectedWatch.name : "";
        var other = page.watches.filter(function (w) { return w.state === "disconnected"; })[0];
        if (!other)
            return;
        page.connectTo(other.name);
        applicationWindow().smokeWhenIdle(function () {
            console.log("stoandl-smoke: switch watch to '" + other.name + "' connected='"
                        + (page.connectedWatch ? page.connectedWatch.name : "") + "'");
            if (was !== "")
                page.connectTo(was);
        });
    }

    // Page actions: header (desktop) / footer toolbar (mobile). NOT a Material FAB.
    actions: [
        Kirigami.Action {
            icon.name: "list-add"
            text: "Pair new watch"
            enabled: StoandlClient.daemonUp && StoandlClient.bluetoothOn
            onTriggered: page.pairDialogItem().openForPair()
        },
        Kirigami.Action {
            icon.name: "find-location-symbolic"
            text: "Ring watch"
            enabled: StoandlClient.daemonUp && page.connectedWatch !== null
            onTriggered: StoandlClient.findWatch()
        },
        // Disconnect, or Connect while disconnected by hand: one action whose words change, never one that
        // comes and goes. (An action turning visible while the header's toolbar still builds its buttons,
        // as the first watch list arrives, makes Kirigami's ToolBarLayout warn "Could not create delegate".)
        Kirigami.Action {
            icon.name: page.pausedByHand ? "network-connect-symbolic" : "network-disconnect-symbolic"
            text: page.pausedByHand ? "Connect" : "Disconnect"
            tooltip: page.pausedByHand ? "Let the watch connect again"
                                       : "Keep the watch disconnected until you connect it again"
            enabled: StoandlClient.daemonUp && (page.pausedByHand || page.connectedWatch !== null)
            onTriggered: {
                if (page.pausedByHand)
                    return page.resumeLink();
                var r = StoandlClient.disconnectWatch();
                if (!r.ok)
                    page.toast("Disconnect failed: " + (r.tail || r.kind));
                StoandlClient.refreshWatches();
            }
        },
        Kirigami.Action {
            icon.name: "view-refresh-symbolic"
            text: "Sync now"
            tooltip: "Fetch weather, calendar and health data now"
            enabled: StoandlClient.daemonUp && !page.syncing
            onTriggered: page.syncNow()
        },
        Kirigami.Action {
            icon.name: "update-low-symbolic"
            text: StoandlClient.firmwareChecking ? "Checking for updates…" : "Check for updates"
            enabled: StoandlClient.daemonUp && page.connectedWatch !== null && !page.fwCheckRequested
            onTriggered: page.checkForUpdates()
        }
    ]

    ColumnLayout {
        spacing: 0

        // --- daemon-not-running state --------------------------------------
        DaemonPlaceholder {
            visible: !StoandlClient.daemonUp
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 4
        }

        // --- Bluetooth-off state (daemon up, adapter off / rfkill / airplane) ---
        // The daemon detects this (BlueZ: no powered adapter) and reconnects on its
        // own when BT returns; we just surface it instead of an empty/"pair a watch" screen.
        Kirigami.InlineMessage {
            visible: StoandlClient.daemonUp && !StoandlClient.bluetoothOn
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.largeSpacing
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            type: Kirigami.MessageType.Warning
            icon.source: "network-bluetooth-inactive-symbolic"
            text: "Bluetooth is off — turn it on to connect your Pebble. The daemon reconnects automatically."
        }

        // --- notifications held back on purpose: forwarding off, every app muted for a while, apps muted on
        // their own. A chip each, with its fix; the chip itself goes to the Alerts tab (notification.forward's
        // control is in Settings → Notifications, the per-app mutes in the Alerts tab's per-app list).
        Flow {
            id: notifChips
            visible: StoandlClient.daemonUp && (!StoandlClient.forwarding || StoandlClient.mutedUntil > 0
                                                || StoandlClient.mutedApps.length > 0)
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.largeSpacing
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.smallSpacing

            ActionChip {
                id: forwardingChip
                visible: !StoandlClient.forwarding
                text: "Forwarding off"
                icon.name: "notifications-disabled-symbolic"
                actionText: "Turn on"
                onTriggered: applicationWindow().turnOnForwarding()
                onClicked: applicationWindow().showTab(3)
            }
            ActionChip {
                id: mutedChip
                visible: StoandlClient.mutedUntil > 0
                text: "Muted until " + applicationWindow().formatUntil(StoandlClient.mutedUntil)
                icon.name: "notifications-disabled-symbolic"
                actionText: "Resume"
                onTriggered: applicationWindow().resumeNotifications()
                onClicked: applicationWindow().showTab(3)
            }
            ActionChip {
                id: mutedAppsChip
                readonly property var apps: StoandlClient.mutedApps
                visible: apps.length > 0
                text: page.mutedAppsText(apps)
                icon.name: "notifications-disabled-symbolic"
                // One app: unmute it here. Several: the per-app list (the chip's click) says which is which.
                closable: apps.length === 1
                actionText: "Unmute"
                onTriggered: page.unmuteApp(apps[0].name)
                onClicked: applicationWindow().showTab(3)
            }
        }

        // --- link paused: by hand (Disconnect), or for Quiet Time --------------
        Kirigami.InlineMessage {
            visible: StoandlClient.daemonUp && page.pausedByHand
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.largeSpacing
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            type: Kirigami.MessageType.Information
            icon.source: "network-disconnect-symbolic"
            text: "Watch disconnected — no watch connects until you connect it again."
            actions: [
                Kirigami.Action {
                    icon.name: "network-connect-symbolic"
                    text: "Connect"
                    onTriggered: page.resumeLink()
                }
            ]
        }
        Kirigami.InlineMessage {
            visible: StoandlClient.daemonUp && page.pausedForQuietTime && !page.pausedByHand
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.largeSpacing
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            type: Kirigami.MessageType.Information
            icon.source: "weather-clear-night-symbolic"
            text: "Watch connection paused for Quiet Time. It comes back when Quiet Time ends or the display comes on."
        }

        // An unanswered ListWatches is not "no watch".
        ReadErrorMessage {
            id: watchReadError
            Layout.fillWidth: true
            reads: ["listWatches"]
            what: "watch list"
        }

        // --- no-watch (notready) empty state -------------------------------
        Kirigami.PlaceholderMessage {
            visible: StoandlClient.daemonUp && StoandlClient.bluetoothOn && page.connectedWatch === null && page.watches.length === 0
                     && !watchReadError.failed
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 4
            icon.name: "chronometer-symbolic"
            text: "No watch connected"
            explanation: "Pair a Pebble to get started. The daemon is running and ready."
            helpfulAction: Kirigami.Action {
                icon.name: "list-add"
                text: "Pair new watch"
                onTriggered: page.pairDialogItem().openForPair()
            }
        }

        // --- firmware: flashing-in-progress --------------------------------
        FormCard.FormHeader {
            visible: StoandlClient.daemonUp && page.fwBusy
            title: "Updating firmware"
        }
        FormCard.FormCard {
            visible: StoandlClient.daemonUp && page.fwBusy

            // A bare QQC2.ProgressBar as a direct FormCard child lays out with no usable height (you'd
            // only see the phase text). Wrap the label + bar in an AbstractFormDelegate's ColumnLayout —
            // the same pattern the notifications dialog uses for custom FormCard content — and give the
            // bar an explicit height so it's clearly visible.
            FormCard.AbstractFormDelegate {
                Layout.fillWidth: true
                background: null
                hoverEnabled: false
                contentItem: ColumnLayout {
                    spacing: Kirigami.Units.smallSpacing
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: page.fwPhaseLabel()
                        wrapMode: Text.WordWrap   // the recovery-downgrade line is long on a phone
                    }
                    LazyProgressBar {
                        Layout.fillWidth: true
                        Layout.topMargin: Kirigami.Units.smallSpacing
                        Layout.preferredHeight: Kirigami.Units.gridUnit * 0.75
                        shown: StoandlClient.daemonUp && page.fwBusy && page.visible   // as the card; the page is kept hidden in tabPark
                        value: page.fwPercent < 0 ? 0 : page.fwPercent
                        indeterminate: page.fwPercent < 0
                    }
                }
            }
        }

        // --- firmware: check in flight (only once it has taken a moment) ----
        Kirigami.InlineMessage {
            visible: StoandlClient.daemonUp && !page.fwBusy && page.connectedWatch !== null
                     && StoandlClient.firmwareChecking && fwCheckDelay.elapsed
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.largeSpacing
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            type: Kirigami.MessageType.Information
            icon.source: "view-refresh-symbolic"
            text: "Checking for firmware updates…"
        }
        // A check the daemon answers at once (firmware sources off, no watch) shows no banner.
        Timer {
            id: fwCheckDelay
            property bool elapsed: false
            interval: 400
            running: StoandlClient.firmwareChecking
            onRunningChanged: if (running) elapsed = false
            onTriggered: elapsed = true
        }

        // --- firmware: update-available banner -----------------------------
        Kirigami.InlineMessage {
            visible: StoandlClient.daemonUp && !page.fwBusy && page.updateAvailable
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.largeSpacing
            Layout.leftMargin: Kirigami.Units.largeSpacing
            Layout.rightMargin: Kirigami.Units.largeSpacing
            type: Kirigami.MessageType.Information
            icon.source: "update-low-symbolic"
            text: page.updateAvailable ? ("PebbleOS " + page.fwInfo.latest + " available") : ""
            actions: [
                Kirigami.Action {
                    icon.name: "install-symbolic"
                    text: "Update now"
                    onTriggered: applicationWindow().confirm("Update firmware",
                        "Update the watch to PebbleOS " + page.fwInfo.latest + "? Keep it on charge and in range; "
                        + "don’t power it off during the update.", "Update now", "install-symbolic", page.updateFirmware)
                },
                Kirigami.Action {
                    icon.name: "globe-symbolic"
                    text: "What’s new"
                    enabled: (page.fwInfo.changelogUrl || "") !== ""
                    onTriggered: Qt.openUrlExternally(page.fwInfo.changelogUrl)
                }
            ]
        }

        // --- active-watch hero (tappable -> Watch details dialog) ----------
        FormCard.FormHeader {
            visible: StoandlClient.daemonUp && page.connectedWatch !== null
            title: "Active watch"
        }

        FormCard.FormCard {
            visible: StoandlClient.daemonUp && page.connectedWatch !== null

            FormCard.AbstractFormDelegate {
                onClicked: page.detailsDialogItem().openFor()

                contentItem: RowLayout {
                    spacing: Kirigami.Units.largeSpacing

                    Kirigami.Icon {
                        source: "chronometer-symbolic"
                        implicitWidth: Kirigami.Units.iconSizes.huge
                        implicitHeight: Kirigami.Units.iconSizes.huge
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing
                            WatchShapeIndicator {
                                Layout.alignment: Qt.AlignVCenter
                                caseColor: page.connectedWatch ? (page.connectedWatch.color || "") : ""
                                accent: page.connectedWatch ? (page.connectedWatch.accent || "") : ""
                                round: page.connectedWatch !== null && page.connectedWatch.shape === "round"
                            }
                            Kirigami.Heading {
                                level: 2
                                text: page.connectedWatch ? page.connectedWatch.name : ""
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                        StatusChip {
                            label: page.connectedWatch && page.connectedWatch.transport !== ""
                                   ? "Connected · " + page.transportLabel(page.connectedWatch.transport)
                                   : "Connected"
                            tint: Kirigami.Theme.positiveTextColor
                        }
                    }

                    ColumnLayout {
                        visible: page.connectedWatch && page.connectedWatch.battery !== ""
                        spacing: 0
                        Layout.alignment: Qt.AlignVCenter
                        RowLayout {
                            Layout.alignment: Qt.AlignRight
                            Kirigami.Icon {
                                source: "battery-symbolic"
                                implicitWidth: Kirigami.Units.iconSizes.small
                                implicitHeight: Kirigami.Units.iconSizes.small
                            }
                            Kirigami.Heading {
                                level: 3
                                text: (page.connectedWatch ? page.connectedWatch.battery : "") + "%"
                            }
                        }
                        QQC2.Label {
                            text: "battery"
                            Layout.alignment: Qt.AlignRight
                            font: Kirigami.Theme.smallFont
                            opacity: 0.7
                        }
                    }

                    Kirigami.Icon {
                        source: "go-next-symbolic"
                        implicitWidth: Kirigami.Units.iconSizes.small
                        implicitHeight: Kirigami.Units.iconSizes.small
                        opacity: 0.6
                    }
                }
            }
        }

        // --- battery insights (opens the rich chart page) ------------------
        FormCard.FormCard {
            visible: StoandlClient.daemonUp && page.connectedWatch !== null

            FormCard.FormButtonDelegate {
                icon.name: "battery-symbolic"
                text: "Battery insights"
                description: "Charge trend, voltage, time remaining"
                onClicked: page.openBattery()
            }
        }

        // --- known watches (inline actions, no kebab) ----------------------
        FormCard.FormHeader {
            visible: StoandlClient.daemonUp && page.watches.length > 0
            title: "Known watches"
        }

        FormCard.FormCard {
            visible: StoandlClient.daemonUp && page.watches.length > 0

            Repeater {
                id: knownWatches
                model: page.watches

                delegate: FormCard.AbstractFormDelegate {
                    id: watchRow
                    required property var modelData
                    readonly property alias caseSwatch: swatchItem

                    // Tap connects (unless already active, or connected in recovery).
                    onClicked: {
                        if (modelData.state === "disconnected")
                            page.connectTo(modelData.name);
                    }

                    contentItem: RowLayout {
                        spacing: Kirigami.Units.largeSpacing

                        // The case (colour, accent, round or not), in the space of a medium icon.
                        Item {
                            implicitWidth: Kirigami.Units.iconSizes.medium
                            implicitHeight: Kirigami.Units.iconSizes.medium
                            WatchShapeIndicator {
                                id: swatchItem
                                anchors.centerIn: parent
                                caseColor: watchRow.modelData.color || ""
                                accent: watchRow.modelData.accent || ""
                                round: watchRow.modelData.shape === "round"
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            QQC2.Label {
                                Layout.fillWidth: true
                                text: watchRow.modelData.name
                                elide: Text.ElideRight
                            }
                            QQC2.Label {
                                Layout.fillWidth: true
                                // A watch in recovery (PRF) is connected, but only for a firmware flash
                                // (Settings → Diagnostics & developer), a core dump and its logs.
                                text: watchRow.modelData.state === "connected"
                                      ? (page.transportLabel(watchRow.modelData.transport)
                                         + (watchRow.modelData.battery !== "" ? " · " + watchRow.modelData.battery + "%" : ""))
                                      : watchRow.modelData.state === "recovery"
                                        ? "In recovery (PRF) — flash a firmware to bring it back"
                                        : page.watchUpdatingLabel(watchRow.modelData)
                                          || (watchRow.modelData.state === "connecting" ? "Connecting…" : "disconnected")
                                elide: Text.ElideRight
                                font: Kirigami.Theme.smallFont
                                opacity: 0.7
                            }
                        }

                        StatusChip {
                            visible: watchRow.modelData.state !== "disconnected"
                            label: watchRow.modelData.state === "connected" ? "active" : watchRow.modelData.state
                            tint: page.stateColor(watchRow.modelData.state)
                        }

                        QQC2.Button {
                            visible: watchRow.modelData.state === "disconnected"
                            text: "Connect"
                            onClicked: page.connectTo(watchRow.modelData.name)
                        }

                        // A watch that won't connect any more (a bond lost on one side) needs pairing anew. One
                        // unpaired on the watch keeps being retried, so it shows as connecting: offered then too.
                        QQC2.ToolButton {
                            visible: watchRow.modelData.state !== "connected" && watchRow.modelData.state !== "recovery"
                            icon.name: "network-bluetooth-symbolic"
                            display: QQC2.AbstractButton.IconOnly
                            text: "Re-pair " + watchRow.modelData.name
                            QQC2.ToolTip.text: "Re-pair watch"
                            QQC2.ToolTip.visible: hovered
                            onClicked: page.repairDialogItem().openFor(watchRow.modelData.name)
                        }

                        QQC2.ToolButton {
                            icon.name: "edit-delete-remove-symbolic"
                            display: QQC2.AbstractButton.IconOnly
                            QQC2.ToolTip.text: "Forget watch"
                            QQC2.ToolTip.visible: hovered
                            onClicked: page.forgetDialogItem().openFor(watchRow.modelData.name)
                        }
                    }
                }
            }
        }
    }

    // --- Watch details dialog (§4d) ----------------------------------------
    Loader {
        id: detailsLoader
        active: false
        sourceComponent: WatchDetailsDialog {
            onForgetRequested: function(name) { page.forgetDialogItem().openFor(name); }
            onUpdateCheckRequested: page.checkForUpdates()
            onRepairRequested: function(name) { page.repairDialogItem().openFor(name); }
        }
    }

    // Battery insights sub-page (pushed from the "Battery insights" row above).
    Component { id: batteryPageComponent; BatteryPage {} }

    // --- pairing dialog (Pair + Repair) ------------------------------------
    Loader {
        id: pairLoader
        active: false
        sourceComponent: Kirigami.PromptDialog {
            id: pairDialog
            title: "Pair watch"
            standardButtons: QQC2.Dialog.Cancel
            showCloseButton: true
            preferredWidth: applicationWindow().dialogWidth(24)

            property string statusKind: ""
            property string statusMsg: ""
            property string code: ""
            // "check": reading whether Bluetooth Classic is on; "classicOff": it is off, so the dialog offers
            // to turn it on before searching; "search": a pairing window is open (or ended: statusKind).
            property string stage: "search"
            property string repairName: ""
            readonly property bool ended: statusKind === "error" || statusKind === "timeout"
            readonly property bool notFound: statusKind === "timeout"
            readonly property bool canRetry: ended

            function begin(heading, msg) {
                title = heading;
                statusKind = "";
                code = "";
                statusMsg = msg;
            }

            // A new watch. With classic.discover off, a Pebble Time, Time Steel or Round can't be found, so
            // ask first (turning it on restarts stoandl, which the daemon refuses while a window is open).
            function openForPair() {
                repairName = "";
                begin("Pair watch", "");
                stage = "check";
                open();
                StoandlClient.fetch(pairDialog, ["getConfig"], function (r) {
                    // Cancelled while it was read: no pairing window behind a closed dialog. Not `opened`: that
                    // is false until the open transition ends, and the answer often comes sooner, which left the
                    // dialog spinning without ever calling Pair. A close during the read clears the stage.
                    if (!pairDialog.visible || pairDialog.stage !== "check")
                        return;
                    var classic = ((r && r.values) || {})["classic.discover"];
                    if (classic === "false")
                        pairDialog.stage = "classicOff";
                    else
                        pairDialog.startPair();
                });
            }

            function startPair() {
                stage = "search";
                statusMsg = "Opening pairing window…";
                var r = StoandlClient.pair();
                if (r.ok) {
                    StoandlClient.startPairPoll();
                } else {
                    statusKind = r.kind;
                    statusMsg = r.tail || ("Could not start pairing (" + r.kind + ")");
                }
            }

            function openForRepair(name) {
                repairName = name;
                begin("Re-pair " + name, "Re-opening pairing window…");
                stage = "search";
                open();
                var r = StoandlClient.repair(name);
                if (r.ok) {
                    // Repair already removed the bond, and the daemon no longer knows the watch: a retry is
                    // a plain pairing window.
                    repairName = "";
                    StoandlClient.startPairPoll();
                } else {
                    statusKind = r.kind;
                    statusMsg = r.tail || ("Could not start re-pairing (" + r.kind + ")");
                }
            }

            function retry() {
                if (repairName !== "")
                    openForRepair(repairName);
                else
                    startPair();
            }

            // classic.discover is read when stoandl starts: set it, restart, and open this dialog again once
            // the daemon is back (WatchPage.pairAfterRestart).
            function turnOnClassic() {
                var r = StoandlClient.setConfig("classic.discover", "true");
                if (!r.ok) {
                    page.toast("Could not turn Bluetooth Classic on: " + (r.tail || r.kind));
                    return;
                }
                var rr = StoandlClient.restartDaemon();
                if (!rr.ok) {
                    page.toast(rr.tail || rr.kind);
                    return;
                }
                page.pairAfterRestart = true;
                page.toast("Restarting stoandl with Bluetooth Classic on…");
                close();
            }

            function handleStatus(kind, msg) {
                statusKind = kind;
                // confirm:<code> — show the code and the Accept/Decline buttons; the user verifies it
                // matches the code on the watch before accepting.
                if (kind === "confirm") {
                    code = msg;
                    statusMsg = "Does this code match the one shown on the watch?";
                    return;
                }
                // Every other message is the daemon's own words (a found watch, or why the window can't
                // discover right now), shown as it changes. A bare `pending:` is "open, nothing found yet".
                statusMsg = msg !== "" ? msg
                          : kind === "pending" ? "Searching for a watch in pairing mode…"
                          : kind;
                if (kind === "ok") {
                    // "Paired and connected" (the new watch took the link over), or "Paired".
                    page.toast(msg !== "" ? msg : "Watch paired");
                    StoandlClient.refreshWatches();
                    close();
                }
            }

            onAboutToHide: if (stage === "check") stage = ""
            onClosed: StoandlClient.stopPairPoll()

            ColumnLayout {
                spacing: Kirigami.Units.largeSpacing

                // How to put a watch in pairing mode, the same on every generation. (Not Back+Up: that
                // reboots the watch.)
                QQC2.Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: pairDialog.statusKind === "confirm"
                        ? "Verify this code matches the one shown on the watch, then Accept."
                        : "On the watch, open Settings → Bluetooth and keep that screen open: the watch can be "
                          + "found only while it shows."
                }

                // Bluetooth Classic is off: offer it before searching (only BLE watches would be found).
                ColumnLayout {
                    visible: pairDialog.stage === "classicOff"
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing
                    QQC2.Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: "Pebble Time, Time Steel or Round? They pair over Bluetooth Classic, which is off. "
                              + "Turning it on restarts stoandl, then this dialog opens again."
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        QQC2.Button {
                            text: "Turn on Bluetooth Classic"
                            icon.name: "network-bluetooth-symbolic"
                            onClicked: pairDialog.turnOnClassic()
                        }
                        Item { Layout.fillWidth: true }
                        QQC2.Button {
                            text: "Search now"
                            icon.name: "search-symbolic"
                            highlighted: true
                            onClicked: pairDialog.startPair()
                        }
                    }
                }

                QQC2.Label {
                    visible: pairDialog.statusKind === "confirm"
                    Layout.alignment: Qt.AlignHCenter
                    text: pairDialog.code
                    font.family: "monospace"
                    font.bold: true
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 2
                }

                RowLayout {
                    visible: pairDialog.stage !== "classicOff"
                    spacing: Kirigami.Units.largeSpacing
                    QQC2.BusyIndicator {
                        visible: pairDialog.stage === "check" || pairDialog.statusKind === "" || pairDialog.statusKind === "pending"
                        running: visible
                        implicitWidth: Kirigami.Units.iconSizes.medium
                        implicitHeight: Kirigami.Units.iconSizes.medium
                    }
                    Kirigami.Icon {
                        visible: pairDialog.ended
                        source: "dialog-error-symbolic"
                        implicitWidth: Kirigami.Units.iconSizes.medium
                        implicitHeight: Kirigami.Units.iconSizes.medium
                    }
                    QQC2.Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: pairDialog.statusMsg
                    }
                }

                // The window ended without a watch: what usually helps, and Retry.
                QQC2.Label {
                    visible: pairDialog.notFound
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: "Not found? A Pebble Time, Time Steel or Round needs Bluetooth Classic on (Settings → "
                          + "Connection & power). Move the watch closer and keep its Bluetooth screen open."
                }
                QQC2.Button {
                    visible: pairDialog.canRetry
                    Layout.alignment: Qt.AlignRight
                    text: "Retry"
                    icon.name: "view-refresh-symbolic"
                    onClicked: pairDialog.retry()
                }

                // Numeric-comparison Accept/Decline (only while a code is awaiting a decision).
                RowLayout {
                    visible: pairDialog.statusKind === "confirm"
                    Layout.fillWidth: true
                    QQC2.Button {
                        text: "Decline"
                        icon.name: "dialog-cancel-symbolic"
                        onClicked: {
                            StoandlClient.confirmPairing(false);
                            pairDialog.statusKind = "pending";
                            pairDialog.statusMsg = "Declining…";
                        }
                    }
                    Item { Layout.fillWidth: true }
                    QQC2.Button {
                        text: "Accept"
                        icon.name: "dialog-ok-symbolic"
                        highlighted: true
                        onClicked: {
                            StoandlClient.confirmPairing(true);
                            pairDialog.statusKind = "pending";
                            pairDialog.statusMsg = "Completing pairing…";
                        }
                    }
                }
            }
        }
    }

    // --- re-pair confirmation: Repair() removes the bond before it searches ----
    Loader {
        id: repairLoader
        active: false
        sourceComponent: Kirigami.PromptDialog {
            id: repairDialog
            title: "Re-pair watch"
            standardButtons: QQC2.Dialog.NoButton
            preferredWidth: applicationWindow().dialogWidth(24)

            property string watchName: ""

            function openFor(name) {
                watchName = name;
                subtitle = "Re-pair “" + name + "”? stoandl removes its pairing with the watch and searches for it "
                         + "again. On the watch, open Settings → Bluetooth, remove this device if it is listed, and "
                         + "keep that screen open.";
                open();
            }

            customFooterActions: [
                Kirigami.Action {
                    text: "Re-pair"
                    icon.name: "network-bluetooth-symbolic"
                    onTriggered: {
                        repairDialog.close();
                        page.pairDialogItem().openForRepair(repairDialog.watchName);
                    }
                },
                Kirigami.Action {
                    text: "Cancel"
                    icon.name: "dialog-cancel-symbolic"
                    onTriggered: repairDialog.close()
                }
            ]
        }
    }

    // --- forget (unpair) confirmation --------------------------------------
    Loader {
        id: forgetLoader
        active: false
        sourceComponent: Kirigami.PromptDialog {
            id: forgetDialog
            title: "Forget watch"
            standardButtons: QQC2.Dialog.NoButton

            property string watchName: ""

            function openFor(name) {
                watchName = name;
                subtitle = "Forget \"" + name + "\"? This unpairs the watch from this host. You can pair it again later.";
                open();
            }

            customFooterActions: [
                Kirigami.Action {
                    text: "Forget"
                    icon.name: "edit-delete-remove-symbolic"
                    onTriggered: {
                        var r = StoandlClient.unpair(forgetDialog.watchName);
                        if (!r.ok)
                            page.toast("Unpair failed: " + (r.tail || r.kind));
                        StoandlClient.refreshWatches();
                        forgetDialog.close();
                    }
                },
                Kirigami.Action {
                    text: "Cancel"
                    icon.name: "dialog-cancel-symbolic"
                    onTriggered: forgetDialog.close()
                }
            ]
        }
    }
}
