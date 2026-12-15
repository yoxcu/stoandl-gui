import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kirigamiaddons.formcard as FormCard
import org.stoandl.gui

// The watch's health *profile* — its own activity-tracking configuration (body metrics + tracking
// toggles + HR zones), written to the watch's HealthParams BlobDB via GetHealthProfile / SetHealthProfile.
// This is the WRITE side of health; the Health tab shows the read-only synced data. Applied per field
// and synced to the watch (needs a health-capable watch to take effect). Each row's (?) says what the
// watch does with it; the one-of-several rows open the page's one OptionPicker.
Kirigami.ScrollablePage {
    id: page
    objectName: "healthProfile"
    title: "Health profile"

    property var profile: ({})   // {key: value(string)}

    function toast(msg) { applicationWindow().showPassiveNotification(msg); }

    function reload() {
        if (!StoandlClient.daemonUp) { page.profile = ({}); page.applyAllowed({}); return; }
        StoandlClient.fetch(page, ["healthProfile"], function (p) {
            page.profile = p;
            page.applyAllowed(p);
        });
    }

    // The intervals the daemon accepts right now (GetHealthProfile's third field: 5min only with a
    // watch on fw 4.39.0+ connected, or when it is already set). An older daemon sends none: offer
    // the four every firmware takes. The SpO2 intervals never have 5 min (the watch measures SpO2
    // every 10 minutes at most).
    readonly property var baseIntervals: ["10min", "30min", "1h", "off"]
    property var intervalOptions: baseIntervals
    property var spo2Intervals: baseIntervals
    // Why the watch won't use a key (GetHealthProfile's fourth field, the SpO2 rows: "needs a Time 2",
    // "needs PebbleOS 4.42"); none when it will, and from an older daemon, which sends none.
    property var gateState: ({})
    // Both depend on the connected watch, so they are refreshed on its own whenever it changes; each
    // is reassigned only on a change, so an open popup isn't reset.
    function applyAllowed(p) {
        var allowed = (p || {})._allowed || {};
        function choices(key) { var a = allowed[key]; return (a && a.length) ? a : page.baseIntervals; }
        function same(a, b) { return JSON.stringify(a) === JSON.stringify(b); }
        var hrm = choices("hrm_interval");
        if (!same(hrm, page.intervalOptions)) page.intervalOptions = hrm;
        var spo2 = choices("spo2_interval");
        if (!same(spo2, page.spo2Intervals)) page.spo2Intervals = spo2;
        var gate = (p || {})._state || {};
        if (!same(gate, page.gateState)) page.gateState = gate;
    }

    // Set one field, then re-read so the shown values stay authoritative (the daemon may normalise).
    function apply(key, value) {
        var r = StoandlClient.setHealthProfile(key, value);
        if (!r.ok) page.toast((r.tail !== "" ? r.tail : r.kind));
        page.reload();
    }

    function val(key) { return (page.profile || {})[key] || ""; }
    // hr_zones "125,147,164": where Fat Burn, Endurance and Performance start (an older daemon has none).
    readonly property var zones: page.val("hr_zones") === "" ? [] : page.val("hr_zones").split(",")
    readonly property var zoneNames: ["Fat Burn", "Endurance", "Performance"]
    function zonesText() {
        return page.zones.map(function (z, i) { return page.zoneNames[i] + " from " + z; }).join(" · ") + " bpm";
    }
    // A stored token as a row shows it: "10min" → "10 min", "metric" → "Metric".
    function label(v) {
        var t = String(v).replace(/^(\d+)(min|h)$/, "$1 $2");
        return t.charAt(0).toUpperCase() + t.slice(1);
    }
    // One picker for the option rows, built on first use; the pick is written as its token.
    function pick(title, key, options, fallback) {
        pickerLoader.active = true;
        pickerLoader.item.choose(title, options.map(page.label), page.comboIndex(options, key, fallback),
                                 function (i) { page.apply(key, options[i]); });
    }
    function boolVal(key) { return page.val(key) === "on"; }
    readonly property string spo2State: page.gateState["spo2"] || ""
    // [fallback] is the entry to show while the value is unknown (the profile is empty before the daemon is ready).
    readonly property string bodyHelp: "Used by the watch to estimate distance, calories and sleep. Stored on the watch and this device only."

    function comboIndex(options, key, fallback) {
        var i = options.indexOf(page.val(key));
        if (i < 0) i = options.indexOf(fallback);
        return i >= 0 ? i : 0;
    }

    // Smoke hook (Settings → Health & battery's link runs it): the Units picker, its stored option written
    // back unchanged.
    function smokeExercise() {
        page.pick("Units", "units", page.unitOptions);
        var pk = pickerLoader.item;
        console.log("stoandl-smoke: health profile picker '" + pk.title + "' " + pk.options.join("|") + " checked "
                    + pk.currentIndex);
        pk.pick(pk.currentIndex);
        console.log("stoandl-smoke: health profile units = " + page.val("units"));
        console.log("stoandl-smoke: health profile spo2 " + page.val("spo2") + " every " + page.val("spo2_interval")
                    + " (" + page.spo2Intervals.join("|") + ") state '" + page.spo2State + "' locked " + spo2Switch.locked);
        // Born in sets the age, and Max HR and the zones follow (mock only: a real profile stays as it is).
        console.log("stoandl-smoke: health profile born " + page.val("birth_year") + " age " + page.val("age")
                    + " max " + page.val("max_hr") + " zones " + page.zonesText());
        if (StoandlClient.daemonVersion.indexOf("mock") === 0) {
            var born = page.val("birth_year");
            page.apply("birth_year", String(parseInt(born, 10) - 9));
            applicationWindow().smokeWhenIdle(function () {
                console.log("stoandl-smoke: health profile born -> " + page.val("birth_year") + " age " + page.val("age")
                            + " max " + page.val("max_hr") + " zones " + page.zonesText()
                            + " (row '" + birthYearField.value + "')");
                page.apply("birth_year", born);
            });
        }
    }

    Connections {
        target: StoandlClient
        function onDaemonUpChanged() { if (StoandlClient.daemonUp) page.reload(); }
        // A watch connecting or leaving changes which intervals the daemon accepts and whether the
        // SpO2 rows apply. Only those are refreshed, so a half-typed field isn't overwritten.
        function onWatchesChanged(rows) {
            if (StoandlClient.daemonUp)
                StoandlClient.fetch(allowedFetch, ["healthProfile"], page.applyAllowed);
        }
    }

    Component.onCompleted: page.reload()
    // A fetch owner of its own, so a reload() and the allowed-values re-read don't drop each other.
    QtObject { id: allowedFetch }

    readonly property var unitOptions: ["metric", "imperial"]
    readonly property var genderOptions: ["female", "male", "other"]

    // The daemon's D-Bus contract is ALWAYS metric — GetHealthProfile returns height_cm in cm and
    // weight_kg in kg, and SetHealthProfile always parses those units, regardless of the "units" field
    // (which is just the watch's own imperial/metric display preference). So when the profile is
    // imperial we present ft/in + lb purely client-side: convert on display, convert back before write.
    readonly property bool imperial: page.val("units") === "imperial"
    readonly property real cmPerInch: 2.54
    readonly property real lbPerKg: 2.2046226218

    // height_cm (string) → whole feet / remaining whole inches, rounded to the nearest inch so ft·12+in
    // always round-trips (e.g. 170 cm → 67 in → 5 ft 7 in, never a stray 6.93 in).
    function heightTotalInches() {
        var cm = parseFloat(page.val("height_cm"));
        return isNaN(cm) ? NaN : Math.round(cm / page.cmPerInch);
    }
    function heightFeet() {
        var ti = page.heightTotalInches();
        return isNaN(ti) ? "" : String(Math.floor(ti / 12));
    }
    function heightInches() {
        var ti = page.heightTotalInches();
        return isNaN(ti) ? "" : String(ti % 12);
    }
    function applyHeightImperial(feetText, inchText) {
        var ft = parseInt(feetText, 10);
        var inch = parseFloat(inchText);
        if (isNaN(ft)) ft = 0;
        if (isNaN(inch)) inch = 0;
        var cm = (ft * 12 + inch) * page.cmPerInch;
        page.apply("height_cm", String(Math.round(cm * 10) / 10));
    }

    // weight_kg (string) ↔ lb, one decimal.
    function weightLb() {
        var kg = parseFloat(page.val("weight_kg"));
        return isNaN(kg) ? "" : String(Math.round(kg * page.lbPerKg * 10) / 10);
    }
    function applyWeightImperial(lbText) {
        var lb = parseFloat(lbText);
        if (isNaN(lb)) return;
        page.apply("weight_kg", String(Math.round((lb / page.lbPerKg) * 10) / 10));
    }

    ColumnLayout {
        spacing: 0

        DaemonPlaceholder {
            visible: !StoandlClient.daemonUp
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 4
        }

        // --- Body profile -------------------------------------------------
        FormCard.FormHeader {
            visible: StoandlClient.daemonUp
            title: "You"
        }
        FormCard.FormCard {
            visible: StoandlClient.daemonUp

            // Height — metric: one cm field; imperial: feet + inches. Both representations stay present
            // (visibility-toggled) so each keeps its own text binding: switching units re-reads the
            // now-visible field from the reloaded (still-metric) profile instead of a broken binding.
            FormTextRow {
                id: heightCmField
                visible: !page.imperial
                label: "Height (cm)"
                help: page.bodyHelp
                value: page.val("height_cm")
                inputMethodHints: Qt.ImhDigitsOnly
                onEditingFinished: if (visible && value !== page.val("height_cm")) page.apply("height_cm", value)
            }
            FormTextRow {
                id: heightFtField
                visible: page.imperial
                label: "Height (ft)"
                help: page.bodyHelp
                value: page.heightFeet()
                inputMethodHints: Qt.ImhDigitsOnly
                onEditingFinished: if (visible && value !== page.heightFeet()) page.applyHeightImperial(value, heightInField.value)
            }
            FormCard.FormDelegateSeparator { visible: page.imperial }
            FormTextRow {
                id: heightInField
                visible: page.imperial
                label: "Height (in)"
                help: page.bodyHelp
                value: page.heightInches()
                inputMethodHints: Qt.ImhFormattedNumbersOnly
                onEditingFinished: if (visible && value !== page.heightInches()) page.applyHeightImperial(heightFtField.value, value)
            }
            FormCard.FormDelegateSeparator {}
            FormTextRow {
                id: weightKgField
                visible: !page.imperial
                label: "Weight (kg)"
                help: page.bodyHelp
                value: page.val("weight_kg")
                inputMethodHints: Qt.ImhFormattedNumbersOnly
                onEditingFinished: if (visible && value !== page.val("weight_kg")) page.apply("weight_kg", value)
            }
            FormTextRow {
                id: weightLbField
                visible: page.imperial
                label: "Weight (lb)"
                help: page.bodyHelp
                value: page.weightLb()
                inputMethodHints: Qt.ImhFormattedNumbersOnly
                onEditingFinished: if (visible && value !== page.weightLb()) page.applyWeightImperial(value)
            }
            FormCard.FormDelegateSeparator {}
            FormTextRow {
                id: ageField
                label: "Age (years)"
                help: page.bodyHelp
                value: page.val("age")
                inputMethodHints: Qt.ImhDigitsOnly
                onEditingFinished: if (value !== page.val("age")) page.apply("age", value)
            }
            FormCard.FormDelegateSeparator {}
            // The daemon stores the birth year and re-derives the age from it, so the age stays right after a
            // birthday; apply() re-reads, so Age, Max HR and the zones follow at once.
            FormTextRow {
                id: birthYearField
                label: "Born in (year)"
                help: page.bodyHelp + " Age and birth year set each other; the watch gets the age."
                value: page.val("birth_year")
                inputMethodHints: Qt.ImhDigitsOnly
                onEditingFinished: if (value !== page.val("birth_year")) page.apply("birth_year", value)
            }
            FormCard.FormDelegateSeparator {}
            FormOptionRow {
                text: "Sex"
                help: page.bodyHelp
                value: page.label(page.genderOptions[page.comboIndex(page.genderOptions, "gender")])
                onActivated: page.pick(text, "gender", page.genderOptions)
            }
            FormCard.FormDelegateSeparator {}
            FormOptionRow {
                text: "Units"
                // The daemon sends weather in this unit too (there is no separate weather setting).
                description: "Metric or imperial units on the watch"
                help: "Distances on the watch; also the temperature unit for weather and, when Wind speed is Automatic, the wind unit."
                value: page.label(page.unitOptions[page.comboIndex(page.unitOptions, "units")])
                onActivated: page.pick(text, "units", page.unitOptions)
            }
        }

        // --- Tracking -----------------------------------------------------
        FormCard.FormHeader {
            visible: StoandlClient.daemonUp
            title: "Tracking"
        }
        FormCard.FormCard {
            visible: StoandlClient.daemonUp

            FormSwitchRow {
                text: "Activity tracking"
                description: "Steps, distance, calories and active minutes"
                help: "Counts steps and detects walks, runs and sleep. Off saves a little battery but the Health tab stays empty."
                checked: page.boolVal("tracking")
                onToggled: page.apply("tracking", checked ? "on" : "off")
            }
            FormCard.FormDelegateSeparator {}
            FormSwitchRow {
                text: "Activity insights"
                description: "\"Time to move\" and daily-summary cards on the watch"
                help: "Short cards on the watch."
                checked: page.boolVal("activity_insights")
                onToggled: page.apply("activity_insights", checked ? "on" : "off")
            }
            FormCard.FormDelegateSeparator {}
            FormSwitchRow {
                text: "Sleep insights"
                description: "Sleep-summary cards on the watch"
                help: "Short cards on the watch."
                checked: page.boolVal("sleep_insights")
                onToggled: page.apply("sleep_insights", checked ? "on" : "off")
            }
        }

        // --- Heart rate ---------------------------------------------------
        FormCard.FormHeader {
            visible: StoandlClient.daemonUp
            title: "Heart rate"
        }
        FormCard.FormCard {
            visible: StoandlClient.daemonUp

            FormSwitchRow {
                id: hrmSwitch
                text: "Heart-rate monitor"
                help: "Measures heart rate in the background; uses noticeably more battery than step counting."
                checked: page.boolVal("hrm")
                onToggled: page.apply("hrm", checked ? "on" : "off")
            }
            FormCard.FormDelegateSeparator {}
            FormOptionRow {
                text: "Measurement interval"
                help: "Shorter intervals give finer data and drain faster."
                locked: !hrmSwitch.checked
                value: page.label(page.intervalOptions[page.comboIndex(page.intervalOptions, "hrm_interval", "10min")])
                onActivated: page.pick(text, "hrm_interval", page.intervalOptions, "10min")
            }
            FormCard.FormDelegateSeparator {}
            FormSwitchRow {
                text: "HR during activities"
                description: "Continuously track heart rate during detected walks and runs. Uses more battery."
                locked: !(hrmSwitch.checked && page.boolVal("tracking"))
                checked: page.boolVal("hrm_activity")
                onToggled: page.apply("hrm_activity", checked ? "on" : "off")
            }
            FormCard.FormDelegateSeparator {}
            FormTextRow {
                label: "Resting HR (bpm)"
                help: "Your heart rate at rest, from 30 bpm up to the elevated heart rate (100 bpm by default). The heart rate zones below start at 50, 70 and 85 % of the range from it to Max HR, so changing it moves them."
                value: page.val("resting_hr")
                inputMethodHints: Qt.ImhDigitsOnly
                onEditingFinished: if (value !== page.val("resting_hr")) page.apply("resting_hr", value)
            }
            FormCard.FormDelegateSeparator {}
            // Read-only: the watch gets 220 - age (at least the elevated heart rate) whatever is set, and the
            // daemon refuses any other value. Change the age above instead.
            FormCard.FormTextDelegate {
                text: "Max HR (bpm)"
                description: page.val("max_hr") + " · follows from the age (220 − age)"
            }
            FormCard.FormDelegateSeparator { visible: zonesRow.visible }
            // Read-only too: the thresholds the watch gets (hr_zones, zone 1 to 3), the watch's own zone names.
            FormCard.FormTextDelegate {
                id: zonesRow
                visible: page.zones.length === 3
                text: "Heart rate zones"
                description: page.zonesText() + " · follow from the age and resting HR"
            }
        }

        // --- Blood oxygen (a daemon that knows SpO2; locked when the watch can't use it) -------------
        FormCard.FormHeader {
            visible: StoandlClient.daemonUp && page.val("spo2") !== ""
            title: "Blood oxygen"
        }
        FormCard.FormCard {
            visible: StoandlClient.daemonUp && page.val("spo2") !== ""

            FormSwitchRow {
                id: spo2Switch
                text: "Blood oxygen (SpO2)"
                description: page.spo2State !== "" ? "SpO2 " + page.spo2State : ""
                help: "Measures SpO2 in the background when you are still; uses the red/IR LED, more battery than heart rate."
                locked: page.spo2State !== ""
                checked: page.boolVal("spo2")
                onToggled: page.apply("spo2", checked ? "on" : "off")
            }
            FormCard.FormDelegateSeparator {}
            FormOptionRow {
                text: "Measurement interval"
                help: "How often the watch tries a reading. A reading needs you to be still, so there are fewer than this."
                locked: page.spo2State !== "" || !spo2Switch.checked
                value: page.label(page.spo2Intervals[page.comboIndex(page.spo2Intervals, "spo2_interval", "10min")])
                onActivated: page.pick("SpO2 interval", "spo2_interval", page.spo2Intervals, "10min")
            }
        }

        FormCard.FormSectionText {
            visible: StoandlClient.daemonUp
            text: "These configure the watch's own fitness tracking and sync to it when connected (a health-capable watch is required). The Health tab shows the data the watch reports back."
        }
    }

    // The picker the option rows open (pick), built on first use.
    Loader {
        id: pickerLoader
        active: false
        sourceComponent: OptionPicker {}
    }
}
