import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kirigamiaddons.formcard as FormCard
import org.stoandl.gui
import "StableRows.js" as StableRows

// Watch "advanced settings" (the WatchPrefs BlobDB the official app exposes). The daemon's
// ListWatchPrefs sends one record per pref: id/type/current/default/allowed/flags/name/description/
// section/help/requires, where type ∈ {bool, number, enum, quicklaunch, color, time, schedule, quietslot}. We
// render ONE delegate per type — crucially, quicklaunch is an APP PICKER (not a slider setting a uuid),
// enum/color open the page's one OptionPicker, time (the night-backlight times) a validated HH:MM field,
// schedule (Quiet Time hours) a validated HH:MM-HH:MM field and quietslot (the five Quiet Time schedules of PebbleOS 4.42) a row with an on/off switch that opens
// QuietTimeSlotDialog; the unused ones are one "Add schedule" row — under the daemon's sections, in the
// order it lists them. Its "Advanced" section (diagnostic prefs) starts
// collapsed, and so does a last group, "Needs newer watch firmware": the prefs the daemon flags `needsfw`
// (the watch's firmware is too old for them), read-only there. A pref that only matters while another has
// some value (`requires`) is locked until then (its help still opens) and says so; its (?) holds the
// daemon's help and the default. Two rows are no watch pref but stoandl.conf switches (written through SetConfig):
// Night backlight follows the sun (weather.backlight_sun_times) sits under the night colour as upstream shows it,
// Follow desktop appearance (appearance.follow_desktop) above Dark Mode. A pref stoandl sets itself (a `from…`
// flag: the sunrise and sunset times from the forecast, Dark Mode from the desktop) is locked.
Kirigami.ScrollablePage {
    id: page
    objectName: "watchSettings"
    title: "Watch preferences"

    /** A pref id to scroll to and highlight (the Settings search); "" = none. */
    property string focusId: ""

    // The page holds the daemon's list and two things derived from it, each reassigned only when it
    // really changed (same scheme as SchemaSections):
    //  - prefShape: [{title, advanced, needsFw, rows:[{id,type}]}], the sections. It is the ONLY thing the
    //    Repeaters see, so rows are created once: opening builds each row once, a pref change builds nothing.
    //  - prefMap: id → the pref plus its precomputed display data (quick-launch options, colour
    //    presets/swatch, the picker's checked index, the row's description, help and whether its
    //    `requires` holds). Entries keep their identity while unchanged (StableRows.reuse), so a re-read
    //    only re-evaluates the rows whose pref moved.
    // [{id,type,current,currentBool,currentInt,default,allowed[],flags[],debug,needsFw,hostOwner,name,description,section,
    //   help,requires[],(min,max,unit,scale)}]
    property var watchPrefs: []
    property var prefShape: []
    property var prefMap: ({})
    // Launchable app titles for the quick-launch picker (locker watchapps; faces excluded).
    property var appTitles: []
    // Bumped by every pref change (applyPref). A reload() fetch that started before one answers after
    // its synchronous re-read, with prefs read before the set: it then keeps watchPrefs.
    property int editSeq: 0
    property bool advancedOpen: false
    property bool needsFwOpen: false
    readonly property int advancedCount: page.prefShape.reduce(function (n, g) { return n + (g.advanced ? g.rows.length : 0); }, 0)
    readonly property int needsFwCount: page.prefShape.reduce(function (n, g) { return n + (g.needsFw ? g.rows.length : 0); }, 0)
    readonly property bool hasNormal: page.prefShape.some(function (g) { return !g.advanced && !g.needsFw; })

    function toast(msg) { applicationWindow().showPassiveNotification(msg); }

    // --- loaders -----------------------------------------------------------
    // On open and when the daemon comes back: asynchronous. A pref change re-reads synchronously
    // instead (applyPref), so its handler can put the control back on the stored value at once.
    function reload() {
        if (!StoandlClient.daemonUp) { page.applyPrefs([], []); return; }
        var edits = page.editSeq;
        StoandlClient.fetch(page, [["listWatchPrefs"], ["listApps"]], function (r) {
            var titles = [];
            var apps = r[1];
            for (var i = 0; i < apps.length; ++i)
                if (apps[i].type !== "watchface")
                    titles.push(apps[i].title);
            page.applyPrefs(edits !== page.editSeq ? page.watchPrefs : r[0], titles);
        });
    }

    // Everything the rows show, from one list: the map before the shape, so a row created by a new
    // shape finds its pref in place.
    function applyPrefs(prefs, titles) {
        if (!StableRows.same(page.appTitles, titles)) page.appTitles = titles;
        page.watchPrefs = prefs;
        var map = {};
        var buckets = {};
        var order = [];
        var newerFw = [];
        for (var i = 0; i < prefs.length; ++i) {
            var p = Object.assign({}, prefs[i]);
            // A pref the watch's firmware is too old for is read-only; its description names the release.
            var held = p.needsFw !== true && !page.requiresMet(p.requires);
            p.enabled = p.needsFw !== true && !held;
            p.subtitle = !held ? p.description
                       : (p.description !== "" ? p.description + " · " : "") + page.usedWhen(p.requires);
            // A pref stoandl sets itself (the daemon's `from…` flag, one owner per value): a night-backlight time
            // from the forecast (fromweather), Dark Mode from the desktop's style (fromdesktop). The rows that
            // only matter for one value of it (darkModeSchedule) lock through their `requires`.
            if (p.hostOwner && p.enabled) {
                p.enabled = false;
                p.subtitle = page.ownerText(p.hostOwner);
            }
            p.helpText = page.helpText(p);
            var o;
            if (p.type === "quicklaunch") {
                p.qlOptions = page.quickOptions(p.current, p.allowed);
                p.qlCurrentLabel = page.quickLabel(p.current);
                o = p.qlOptions.indexOf(p.qlCurrentLabel);
                p.optionIndex = o >= 0 ? o : 0;
            } else if (p.type === "enum") {
                // allowed + current are both display names, so indexOf matches.
                p.optionIndex = (p.allowed || []).indexOf(p.current);
            } else if (p.type === "color") {
                p.colorPresetList = page.colorPresets(p.allowed);
                p.colorCss = page.colorHexCss(p.current);
            } else if (p.type === "quietslot") {
                p.slotUsed = p.current !== "none";
                p.slotEnabled = String(p.current).indexOf("off ") !== 0;
                p.slotSummary = page.slotSummary(p.current);
            }
            map[p.id] = p;
            if (p.needsFw === true) { newerFw.push({ id: p.id, type: p.type }); continue; }
            // The daemon's sections, in the order it lists them; "Advanced" (diagnostic prefs) last.
            if (!buckets[p.section]) { buckets[p.section] = []; order.push(p.section); }
            buckets[p.section].push({ id: p.id, type: p.type });
        }
        // The stoandl.conf switches, next to the pref they are about (after it, or before it).
        [[page.sunTimesRow(map["lightColorNight"]), map["lightColorNight"], 1],
         [page.followDesktopRow(map["darkMode"]), map["darkMode"], 0]].forEach(function (e) {
            var row = e[0], anchor = e[1];
            if (row === null)
                return;
            map[row.id] = row;
            var rows = anchor.needsFw === true ? newerFw : buckets[anchor.section];
            rows.splice(rows.findIndex(function (r) { return r.id === anchor.id; }) + e[2], 0, { id: row.id, type: row.type });
        });
        var sections = order.map(function (t) {
            return { title: t, advanced: t === "Advanced", needsFw: false, rows: page.collapseSlots(buckets[t], map, "") };
        });
        var shape = sections.filter(function (g) { return !g.advanced; })
                            .concat(sections.filter(function (g) { return g.advanced; }));
        if (newerFw.length > 0)
            shape.push({ title: "Needs newer watch firmware", advanced: false, needsFw: true, rows: page.collapseSlots(newerFw, map, "fw") });
        // A search hit on an unused schedule (its row hidden) opens the group's "Add schedule" row (collapseSlots).
        var hit = map[page.focusId];
        if (hit && hit.type === "quietslot" && !hit.slotUsed) {
            shape.forEach(function (g) {
                var add = g.rows.filter(function (r) { return r.type === "quietslotadd"; })[0];
                if (add && g.needsFw === (hit.needsFw === true)) page.focusId = add.id;
            });
        }
        var nm = StableRows.reuse(page.prefMap, map);
        if (nm !== page.prefMap) page.prefMap = nm;
        if (!StableRows.same(page.prefShape, shape)) {
            var focused = function (g) { return g.rows.some(function (r) { return r.id === page.focusId; }); };
            if (page.focusId !== "" && shape.some(function (g) { return g.advanced && focused(g); }))
                page.advancedOpen = true;
            if (page.focusId !== "" && shape.some(function (g) { return g.needsFw && focused(g); }))
                page.needsFwOpen = true;
            page.prefShape = shape;
        }
    }

    // --- row texts ---------------------------------------------------------
    // A value as its row shows it: a switch as on/off, quick launch's "off" as Off.
    function valueText(v) {
        return v === "true" ? "on" : v === "false" ? "off" : String(v).toLowerCase() === "off" ? "Off" : v;
    }
    function helpText(p) {
        var d = p.type === "color" || p.default === "" ? "" : "Default: " + page.valueText(p.default) + ".";
        return [p.help || "", d].filter(function (x) { return x !== ""; }).join(" ");
    }
    // `requires` is in ListWatchPrefs' own `current` spelling; a pref the watch doesn't list doesn't hold
    // the row back.
    function requiresMet(reqs) {
        if (!reqs || reqs.length === 0) return true;
        return reqs.some(function (a) {
            var q = page.prefById(a.key);
            return q === null || ((q.current === a.value) !== a.negate);
        });
    }
    function usedWhen(reqs) {
        return "Used when " + reqs.map(function (a) {
            var q = page.prefById(a.key);
            return "“" + (q ? q.name : a.key) + "” " + (a.negate ? "isn't " : "is ") + page.valueText(a.value);
        }).join(" or ");
    }

    // The locked row's subtitle for a `from…` flag.
    function ownerText(owner) {
        return owner === "weather" ? "Set from the forecast's sunrise and sunset"
             : owner === "desktop" ? "Follows your desktop"
             : "Set by stoandl";
    }

    // --- stoandl.conf switches among the prefs -----------------------------------
    // Each is a row as prefMap holds a pref (type "confswitch", its id the key; null without the pref it sits next
    // to or the key). Whether it locks a pref is the daemon's to say (the `from…` flag, applyPrefs).
    function confKey(id) {
        return id === sunKey.key ? sunKey : id === desktopKey.key ? desktopKey : null;
    }
    function confRow(k, anchor) {
        return { id: k.key, type: "confswitch", name: k.label, currentBool: k.isOn, helpText: k.help,
                 needsFw: anchor.needsFw === true };
    }
    // Night backlight follows the sun (weather.backlight_sun_times), under the night colour; it needs weather.
    function sunTimesRow(night) {
        if (!night || !sunKey.known)
            return null;
        var row = page.confRow(sunKey, night);
        row.enabled = night.enabled !== false && weatherKey.isOn;
        row.subtitle = night.needsFw === true || weatherKey.isOn && night.enabled !== false ? sunKey.desc
                     : sunKey.desc + " · " + (weatherKey.isOn ? page.usedWhen(night.requires)
                                                              : "Used when “" + weatherKey.label + "” is on");
        return row;
    }
    // Follow desktop appearance (appearance.follow_desktop), above Dark Mode.
    function followDesktopRow(dark) {
        if (!dark || !desktopKey.known)
            return null;
        var row = page.confRow(desktopKey, dark);
        row.enabled = dark.needsFw !== true;
        row.subtitle = desktopKey.desc;
        return row;
    }
    function setConfSwitch(id, on) {
        var k = page.confKey(id);
        if (k === null)
            return;
        page.editSeq++;
        var r = k.set(on);
        if (!r.ok)
            page.toast("Setting: " + (r.tail || r.kind));
        // Whether it locks a pref is the daemon's flag, so re-read as applyPref does.
        page.applyPrefs(StoandlClient.listWatchPrefs(), page.appTitles);
    }

    function resetAll() {
        var r = StoandlClient.resetWatchPrefs();
        page.toast(r.ok ? r.tail : r.notready ? "Connect a watch first" : "Reset: " + (r.tail || r.kind));
        page.editSeq++;
        page.applyPrefs(StoandlClient.listWatchPrefs(), page.appTitles);
    }

    // Headless smoke (STOANDL_SMOKE_MS): press a quick-launch row and pick its stored option in the
    // picker, add, edit and delete a Quiet Time schedule through its dialog (mock only), run the schedule
    // validator both ways and round-trip a window through SetWatchPref, so the re-fetched value re-renders the schedule delegate. The hook
    // also runs against a real daemon, so it writes the watch's own window back afterwards (a pinned
    // `watch.dndWeekdaySchedule` would otherwise be rewritten in stoandl.conf too), and writes nothing
    // without a valid one to restore.
    function smokeExercise() {
        // The daemon's sections, a row its `requires` holds back, the timeout in seconds and a row's help.
        var gated = Object.keys(page.prefMap).filter(function (id) { return page.prefMap[id].enabled === false; });
        var nwt = page.prefMap["notifWindowTimeout"];
        var mask = page.prefMap["mask"];
        console.log("stoandl-smoke: watch sections " + page.prefShape.map(function (g) { return g.title + (g.advanced ? "(collapsed)" : ""); }).join(", ")
                    + " · disabled " + gated.length + (gated.length ? " (" + gated[0] + ": " + page.prefMap[gated[0]].subtitle + ")" : "")
                    + (nwt ? " · notifWindowTimeout " + nwt.currentInt + " " + nwt.unit + " ×" + nwt.scale : "")
                    + (mask ? " · help mask: " + mask.helpText : ""));
        // The rows the watch's firmware is too old for, collapsed at the end, and the dark-mode schedule
        // right under Dark Mode, in the daemon's order (its `requires` is blank on such a watch).
        var fwGroup = page.prefShape.filter(function (g) { return g.needsFw; })[0];
        var dark = page.prefShape.map(function (g) { return g.rows.map(function (r) { return r.id; }); })
                                 .filter(function (ids) { return ids.indexOf("darkMode") >= 0; })[0];
        console.log("stoandl-smoke: needs newer firmware " + (fwGroup ? fwGroup.rows.length + " rows (open=" + page.needsFwOpen + ")" : "none")
                    + (dark ? " · after darkMode: " + dark[dark.indexOf("darkMode") + 1] : ""));
        // The Quiet Time schedules of PebbleOS 4.42: the used ones, where "Add schedule" opens and whether the
        // legacy weekday/weekend rows are gone; then (mock only) add, edit and delete the first free one.
        var slots = Object.keys(page.prefMap).filter(function (id) { return page.prefMap[id].type === "quietslot"; }).sort();
        var addRowId = function () {
            var add = [].concat.apply([], page.prefShape.map(function (g) { return g.rows; }))
                        .filter(function (r) { return r.type === "quietslotadd"; })[0];
            return add && page.prefMap[add.id].target !== "" ? page.prefMap[add.id].target : "none";
        };
        var addId = addRowId();
        var legacy = ["dndWeekdayScheduleEnabled", "dndWeekdaySchedule", "dndWeekendScheduleEnabled", "dndWeekendSchedule"]
                       .filter(function (id) { return page.prefMap[id] !== undefined; });
        console.log("stoandl-smoke: quiet schedules " + slots.filter(function (id) { return page.prefMap[id].slotUsed; }).map(function (id) {
                        var q = page.prefMap[id];
                        return id + "='" + q.slotSummary + "'" + (q.slotEnabled ? "" : " (off)");
                    }).join(", ") + " · add on " + addId + " · legacy rows " + legacy.length);
        if (addId !== "none" && page.prefMap[addId].enabled !== false && StoandlClient.daemonVersion.indexOf("mock") === 0) {
            var sid = addId;
            var shapeBefore = page.prefShape;  // adding and deleting a schedule must rebuild no row
            page.openSlot(sid, "New Quiet Time schedule");
            var dlg = slotDialogLoader.item;
            dlg.preset = 3;
            dlg.toggleDay(0);
            dlg.toggleDay(2);
            dlg.hours = "22:00-7:00";
            var added = dlg.text();
            dlg.save();
            var afterAdd = page.prefMap[sid].current;
            page.openSlot(sid);
            var reopened = dlg.preset + ":" + dlg.days.join(",");
            dlg.preset = 2;
            dlg.save();
            var afterEdit = page.prefMap[sid].current;
            page.openSlot(sid);
            dlg.remove();
            console.log("stoandl-smoke: quiet schedule " + sid + " add '" + added + "' -> '" + afterAdd + "' (reopened " + reopened
                        + ") · edit -> '" + afterEdit + "' · delete -> '" + page.prefMap[sid].current + "' · add on " + addRowId()
                        + " · rows kept=" + (page.prefShape === shapeBefore));
        } else {
            console.log("stoandl-smoke: quiet schedule round-trip skipped");
        }
        // Night backlight follows the sun: its switch under the night colour, the two times it locks, the time
        // validator both ways; then (mock only) off unlocks them for a set, and on locks them again.
        var sunAuto = page.prefMap["weather.backlight_sun_times"];
        var rise = function () { return page.prefMap["lightColorSunriseMinute"]; };
        var nightRows = [].concat.apply([], page.prefShape.map(function (g) { return g.rows; }));
        var nightAt = nightRows.findIndex(function (r) { return r.id === "lightColorNight"; });
        console.log("stoandl-smoke: sun times " + (sunAuto ? "auto=" + sunAuto.currentBool + " enabled=" + sunAuto.enabled : "no switch")
                    + " · after lightColorNight: " + (nightAt >= 0 && nightAt + 1 < nightRows.length ? nightRows[nightAt + 1].id : "none")
                    + (rise() ? " · lightColorSunriseMinute " + rise().type + " '" + rise().current + "' locked=" + (rise().enabled === false)
                                + " '" + rise().subtitle + "'" : "")
                    + " · validator bad='" + StoandlClient.normalizeTime("24:00") + "' good='" + StoandlClient.normalizeTime(" 7:05 ")
                    + "' minutes='" + StoandlClient.normalizeTime("450") + "'");
        if (sunAuto && sunAuto.enabled && sunAuto.currentBool && rise() && StoandlClient.daemonVersion.indexOf("mock") === 0) {
            page.setConfSwitch(sunKey.key, false);
            var unlocked = rise().enabled !== false;
            var was = rise().current;
            page.applyPref("lightColorSunriseMinute", "7:30");
            var set = rise().current;
            page.applyPref("lightColorSunriseMinute", was);
            page.setConfSwitch(sunKey.key, true);
            console.log("stoandl-smoke: sun times off -> sunrise unlocked=" + unlocked + " set '" + set + "' · on -> locked="
                        + (rise().enabled === false));
        }
        // Follow desktop appearance: its switch right above Dark Mode; then (mock only) on locks Dark Mode, off
        // unlocks it again, and its schedule follows Dark Mode's value, never a flag of its own.
        var follow = page.prefMap["appearance.follow_desktop"];
        var darkPref = function () { return page.prefMap["darkMode"]; };
        var darkAt = nightRows.findIndex(function (r) { return r.id === "darkMode"; });
        console.log("stoandl-smoke: follow desktop " + (follow ? "on=" + follow.currentBool + " enabled=" + follow.enabled : "no switch")
                    + " · before darkMode: " + (darkAt > 0 ? nightRows[darkAt - 1].id : "none")
                    + (darkPref() ? " · darkMode locked=" + (darkPref().enabled === false) + " '" + darkPref().subtitle + "'" : ""));
        if (follow && follow.enabled && darkPref() && StoandlClient.daemonVersion.indexOf("mock") === 0) {
            var wasOn = follow.currentBool;
            page.setConfSwitch(desktopKey.key, true);
            var lockedOn = darkPref().enabled === false && darkPref().hostOwner === "desktop";
            var subtitleOn = darkPref().subtitle;
            page.setConfSwitch(desktopKey.key, false);
            console.log("stoandl-smoke: follow desktop on -> darkMode locked=" + lockedOn + " '" + subtitleOn + "' · off -> locked="
                        + (darkPref().enabled === false) + " · schedule locked=" + ((page.prefMap["darkModeSchedule"] || {}).enabled === false));
            if (wasOn)
                page.setConfSwitch(desktopKey.key, true);
        }
        // An enum the watch holds a code of that the daemon has no option for: no option checked.
        var unknown = Object.keys(page.prefMap).filter(function (id) {
            return page.prefMap[id].type === "enum" && page.prefMap[id].optionIndex === -1; })[0];
        if (unknown) {
            var uRow = StableRows.findRow(page, "id", unknown);
            if (uRow && uRow.item && uRow.item.locked !== true) {
                uRow.item.clicked();
                var up = pickerLoader.item;
                console.log("stoandl-smoke: unknown enum " + unknown + " '" + page.prefMap[unknown].current + "' picker checked "
                            + up.currentIndex + " of " + up.options.length);
                up.close();
            }
        }
        // Reset to defaults, against the mock only (a real daemon would reset the user's watch).
        if (StoandlClient.daemonVersion.indexOf("mock") === 0) {
            resetConfirm.accepted();
            console.log("stoandl-smoke: watch reset, qlUp now '" + page.prefMap["qlUp"].qlCurrentLabel + "'");
        }
        var ql = page.prefById("qlBack");
        if (ql)
            console.log("stoandl-smoke: quick launch qlBack='" + page.quickLabel(ql.current) + "' options="
                        + page.quickOptions(ql.current, ql.allowed).join("|"));
        // Press the qlBack row: the page's one picker opens on its options with the stored one checked;
        // picking that one writes it back unchanged (through the row's "Off" → "off" conversion).
        var qlRow = StableRows.findRow(page, "id", "qlBack");
        if (qlRow && qlRow.item) {
            qlRow.item.clicked();
            var pk = pickerLoader.item;
            console.log("stoandl-smoke: picker '" + pk.title + "' " + pk.options.length + " options, checked "
                        + pk.currentIndex + " '" + pk.options[pk.currentIndex] + "' visible=" + pk.visible);
            pk.pick(pk.currentIndex);
            console.log("stoandl-smoke: picker wrote qlBack back: '" + page.prefMap["qlBack"].qlCurrentLabel + "'");
        }
        var bad = StoandlClient.normalizeSchedule("25:00-07:00");
        var good = StoandlClient.normalizeSchedule(" 7:5-22:30 ");
        console.log("stoandl-smoke: schedule validator bad='" + bad + "' good='" + good + "'");
        var orig = "";
        for (var i = 0; i < page.watchPrefs.length; ++i)
            if (page.watchPrefs[i].id === "dndWeekdaySchedule")
                orig = StoandlClient.normalizeSchedule(page.watchPrefs[i].current);
        if (orig === "" || good === "") {
            console.log("stoandl-smoke: schedule round-trip skipped: no schedule to restore");
            return;
        }
        page.applyPref("dndWeekdaySchedule", good);
        page.applyPref("dndWeekdaySchedule", orig);
        console.log("stoandl-smoke: schedule round-trip restored " + orig);
    }

    // One option picker for every enum / quick-launch / colour row, built on first use.
    function pickOption(title, options, currentIndex, onPicked) {
        pickerLoader.active = true;
        pickerLoader.item.choose(title, options, currentIndex, onPicked);
    }

    // A number shown scaled (the notification timeout in seconds) goes back in the daemon's unit.
    function applyNumber(p, shown) { page.applyPref(p.id, String(shown * (p.scale || 1))); }

    function applyPref(id, value) {
        page.editSeq++;
        var r = StoandlClient.setWatchPref(id, value);
        if (!r.ok)
            page.toast("Setting: " + (r.tail || r.kind));
        // The re-fetch is authoritative; it patches the changed rows only.
        page.applyPrefs(StoandlClient.listWatchPrefs(), page.appTitles);
    }

    // --- quick-launch helpers ---------------------------------------------
    // "off" displays as "Off"; everything else (a system action, an app name, or a raw uuid) shows
    // verbatim. The option list is ["Off", …system actions, …apps] plus the current value if it isn't
    // already in it. The daemon names the system actions (Quiet Time, Backlight, …) in `allowed`
    // between "off" and the "<app name or uuid>" placeholder, and takes those names back.
    function quickLabel(current) {
        return (!current || String(current).toLowerCase() === "off") ? "Off" : current;
    }
    function quickOptions(current, allowed) {
        var actions = (allowed || []).filter(function (a) { return a !== "off" && a.charAt(0) !== "<"; });
        var opts = ["Off"];
        actions.concat(page.appTitles).forEach(function (o) { if (opts.indexOf(o) < 0) opts.push(o); });
        var lbl = page.quickLabel(current);
        if (opts.indexOf(lbl) < 0) opts.push(lbl);
        return opts;
    }

    // --- color helpers ----------------------------------------------------
    // The daemon's color `current` is "0xRRGGBB" and its `allowed` is "RRGGBB|<preset>|…"; the watch
    // takes either a hex or a preset name back. We show a swatch of the current value and let the user
    // pick a named preset (parseColor resolves the name daemon-side).
    function colorHexCss(s) {
        var hex = String(s).replace(/^0x/i, "").replace(/^#/, "");
        return hex.length >= 6 ? ("#" + hex.slice(-6)) : "#000000";
    }
    function colorPresets(allowed) {
        return (allowed || []).filter(function (a) { return a !== "RRGGBB"; });
    }

    // --- schedule helpers ---------------------------------------------------
    function prefById(id) {
        for (var i = 0; i < page.watchPrefs.length; ++i)
            if (page.watchPrefs[i].id === id)
                return page.watchPrefs[i];
        return null;
    }
    // --- Quiet Time schedule slots (quietslot) ---------------------------------
    // The daemon's text, "[off ]<every day|weekdays|weekends|Mon,Wed> HH:MM-HH:MM" or "none", as a row's
    // value: "Weekdays 22:00–07:00", "Mon, Wed 22:00–07:00" (whether it is on is the row's switch).
    function slotSummary(current) {
        var cur = String(current || "none");
        if (cur === "none")
            return "";
        var body = cur.indexOf("off ") === 0 ? cur.slice(4) : cur;
        var cut = body.lastIndexOf(" ");
        var days = body.slice(0, cut).split(",").join(", ");
        return days.charAt(0).toUpperCase() + days.slice(1) + " " + body.slice(cut + 1).replace("-", "–");
    }
    // A schedule turned on or off: the same text with or without the "off " prefix.
    function setSlotEnabled(p, on) {
        var body = p.slotEnabled ? p.current : String(p.current).slice(4);
        page.applyPref(p.id, (on ? "" : "off ") + body);
    }
    // The five schedules keep their rows whether used or not (an unused one is hidden), followed by one
    // "Add schedule" row (type "quietslotadd") that opens the dialog on the first unused one. So adding or
    // deleting a schedule changes only prefMap, never the shape, and the page rebuilds nothing. The add row's
    // prefMap entry ([group] tells the firmware group apart) names that slot as `target`, "" when all are used.
    function collapseSlots(rows, prefs, group) {
        var slots = rows.filter(function (r) { return r.type === "quietslot"; });
        if (slots.length === 0)
            return rows;
        var free = slots.filter(function (r) { return !(prefs[r.id] && prefs[r.id].slotUsed); })[0];
        var target = free ? prefs[free.id] : null;
        var addId = "quietslotadd" + (group ? ":" + group : "");
        prefs[addId] = { id: addId, type: "quietslotadd", target: target ? target.id : "",
                         enabled: target ? target.enabled : false, subtitle: target ? target.subtitle : "",
                         needsFw: target ? target.needsFw === true : false };
        var out = rows.slice();
        out.splice(out.indexOf(slots[slots.length - 1]) + 1, 0, { id: addId, type: "quietslotadd" });
        return out;
    }
    function openSlot(id, title) {
        var p = page.prefMap[id];
        if (!p)
            return;
        slotDialogLoader.active = true;
        slotDialogLoader.item.openFor(id, title || p.name, p.current);
    }

    Connections {
        target: StoandlClient
        function onDaemonUpChanged() { if (StoandlClient.daemonUp) page.reload(); }
        // A weather key decides whether the daemon sets the night-backlight times (the fromweather flag), the
        // appearance key whether it sets Dark Mode (fromdesktop).
        function onConfigChanged(key) { if (key.indexOf("weather.") === 0 || key.indexOf("appearance.") === 0) page.reload(); }
        // A pref changed on the wrist (a schedule added on the watch), by another client, or by the sync after a
        // connect. Our own sets poke too; the re-read then patches nothing.
        function onWatchPrefsChanged() { page.reload(); }
    }

    Component.onCompleted: page.reload()

    actions: [
        Kirigami.Action {
            icon.name: "edit-reset-symbolic"
            text: "Reset to defaults"
            enabled: StoandlClient.daemonUp && page.watchPrefs.length > 0
            onTriggered: resetConfirm.open()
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
            reads: ["listWatchPrefs"]
            what: "watch preferences"
        }

        // No watch connected (or no prefs synced yet). Same top-level placeholder style as the
        // Watch/Health/Apps/Notifications pages.
        Kirigami.PlaceholderMessage {
            visible: StoandlClient.daemonUp && !readError.failed && page.watchPrefs.length === 0
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 4
            icon.name: "chronometer-symbolic"
            text: "No watch settings"
            explanation: "Connect a watch to read and change its settings."
        }

        // One FormHeader + FormCard per section; "Advanced" after a toggle row, collapsed.
        Repeater {
            model: page.prefShape
            delegate: ColumnLayout {
                id: sectionItem
                required property var modelData
                required property int index
                readonly property bool shown: modelData.advanced ? page.advancedOpen
                                            : modelData.needsFw ? page.needsFwOpen : true
                Layout.fillWidth: true
                spacing: 0

                FormCard.FormCard {
                    visible: sectionItem.modelData.advanced
                             && (sectionItem.index === 0 || !page.prefShape[sectionItem.index - 1].advanced)
                    Layout.topMargin: page.hasNormal ? Kirigami.Units.largeSpacing : 0
                    FormCard.FormButtonDelegate {
                        text: page.advancedOpen ? "Hide advanced settings" : "Advanced settings (" + page.advancedCount + ")"
                        icon.name: "configure-symbolic"
                        trailingLogo.direction: page.advancedOpen ? Qt.UpArrow : Qt.DownArrow
                        onClicked: page.advancedOpen = !page.advancedOpen
                    }
                }

                FormCard.FormCard {
                    visible: sectionItem.modelData.needsFw === true
                    Layout.topMargin: sectionItem.index > 0 ? Kirigami.Units.largeSpacing : 0
                    FormCard.FormButtonDelegate {
                        text: page.needsFwOpen ? "Hide settings for newer firmware"
                                               : "Needs newer watch firmware (" + page.needsFwCount + ")"
                        description: page.needsFwOpen ? "" : "Update the watch to change these."
                        icon.name: "system-software-update-symbolic"
                        trailingLogo.direction: page.needsFwOpen ? Qt.UpArrow : Qt.DownArrow
                        onClicked: page.needsFwOpen = !page.needsFwOpen
                    }
                }

                FormCard.FormHeader {
                    visible: sectionItem.shown
                    title: sectionItem.modelData.title
                }

                FormCard.FormCard {
                    visible: sectionItem.shown
                    Repeater {
                        model: sectionItem.modelData.rows
                        // One Loader per pref. modelData is only {id, type}; the pref itself is looked up
                        // here, on the Loader, where `page` resolves (inside the inline Components it
                        // doesn't — gui/CLAUDE.md, "QML scope gotcha"), so the Components read only
                        // prefLoader.pref.*. They are defined INLINE so they resolve `prefLoader` (a
                        // Loader can't satisfy a required property on a page-scoped component).
                        //
                        // The first section's rows are built at once, with the page's data, so the
                        // screen the page opens on is complete in its first frame; the rest are built
                        // asynchronously below it (each holding a row's height until it is ready), so
                        // the ~50 rows don't block the push animation. A search hit builds them all at
                        // once, so its row's position is final; Advanced rows wait until it is opened.
                        delegate: Loader {
                            id: prefLoader
                            required property var modelData
                            readonly property var pref: page.prefMap[modelData.id] || ({})
                            Layout.fillWidth: true
                            Layout.preferredHeight: status === Loader.Ready || !active ? -1 : Kirigami.Units.gridUnit * 3
                            active: sectionItem.shown
                            // An unused schedule is hidden (the "Add schedule" row stands for it), and so is
                            // that row once all five are used.
                            visible: modelData.type === "quietslot" ? pref.slotUsed === true
                                   : modelData.type === "quietslotadd" ? pref.target !== ""
                                   : true
                            asynchronous: sectionItem.index > 0 && page.focusId === ""
                            onLoaded: if (modelData.id === page.focusId) focusFlash.reveal(prefLoader)
                            sourceComponent: modelData.type === "bool" ? boolPref
                                           : modelData.type === "enum" ? enumPref
                                           : modelData.type === "quicklaunch" ? quickPref
                                           : modelData.type === "number" ? numberPref
                                           : modelData.type === "color" ? colorPref
                                           : modelData.type === "time" ? timePref
                                           : modelData.type === "confswitch" ? confSwitchPref
                                           : modelData.type === "schedule" ? schedulePref
                                           : modelData.type === "quietslot" ? quietSlotPref
                                           : modelData.type === "quietslotadd" ? addSlotPref
                                           : fallbackPref

                            // The rows outlive a change now, so each handler puts its control back on the
                            // re-read pref: a value the watch refused (unchanged, so no binding fires)
                            // would otherwise stay on screen as if it had been stored.
                            Component {
                                id: boolPref
                                FormSwitchRow {
                                    id: sw
                                    text: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || ""
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    // Only the initial value: FormSwitchDelegate assigns `checked` from its
                                    // inner Switch, which drops any binding, so it follows by hand.
                                    checked: prefLoader.pref.currentBool === true
                                    Connections {
                                        target: prefLoader
                                        function onPrefChanged() { sw.checked = prefLoader.pref.currentBool === true; }
                                    }
                                    onToggled: {
                                        page.applyPref(prefLoader.modelData.id, sw.checked ? "true" : "false");
                                        sw.checked = prefLoader.pref.currentBool === true;
                                    }
                                }
                            }

                            // enum and quick launch: the name and the stored value; a click opens the page's
                            // one OptionPicker. The row only shows what the daemon stored, so a refused pick
                            // leaves it as it was.
                            Component {
                                id: enumPref
                                FormOptionRow {
                                    text: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || ""
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    value: prefLoader.pref.current || ""
                                    onActivated: {
                                        var id = prefLoader.modelData.id;
                                        page.pickOption(text, prefLoader.pref.allowed, prefLoader.pref.optionIndex,
                                                        function (i, option) { page.applyPref(id, option); });
                                    }
                                }
                            }

                            Component {
                                id: quickPref
                                FormOptionRow {
                                    text: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || ""
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    value: prefLoader.pref.qlCurrentLabel || ""
                                    // "Off" → the daemon's "off" sentinel; an app name resolves to its uuid daemon-side.
                                    onActivated: {
                                        var id = prefLoader.modelData.id;
                                        page.pickOption(text, prefLoader.pref.qlOptions, prefLoader.pref.optionIndex,
                                                        function (i, option) { page.applyPref(id, option === "Off" ? "off" : option); });
                                    }
                                }
                            }

                            Component {
                                id: numberPref
                                FormSpinRow {
                                    label: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || ""
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    from: prefLoader.pref.min || 0
                                    to: prefLoader.pref.max || 0
                                    unit: prefLoader.pref.unit || ""
                                    value: prefLoader.pref.currentInt >= 0 ? prefLoader.pref.currentInt
                                                                           : (prefLoader.pref.min || 0)
                                    onCommit: (newValue) => page.applyNumber(prefLoader.pref, newValue)
                                }
                            }

                            // Color: a swatch of the current value + a preset picker (the daemon takes a
                            // preset name back, and the current value is a hex, so no preset is checked).
                            // FormColorDelegate is avoided — it calls i18ndc(), and this app deliberately
                            // links no KF6 C++ (no KLocalizedContext on the engine).
                            Component {
                                id: colorPref
                                FormOptionRow {
                                    text: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || ""
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    value: "Choose…"
                                    onActivated: {
                                        var id = prefLoader.modelData.id;
                                        page.pickOption(text, prefLoader.pref.colorPresetList, -1,
                                                        function (i, option) { page.applyPref(id, option); });
                                    }
                                    Rectangle {
                                        implicitWidth: Kirigami.Units.iconSizes.smallMedium
                                        implicitHeight: Kirigami.Units.iconSizes.smallMedium
                                        radius: height / 2
                                        color: Qt.color(prefLoader.pref.colorCss || "#000000")
                                        border.width: 1
                                        border.color: Kirigami.Theme.disabledTextColor
                                    }
                                }
                            }

                            // Schedule (Quiet Time hours): a 24 h "HH:MM-HH:MM" window. Checked as typed
                            // with the daemon's own parse rules (StoandlClient.normalizeSchedule), sent
                            // zero-padded on Enter / focus-out only — a per-keystroke commit would write
                            // half-typed windows — and never while invalid.
                            Component {
                                id: schedulePref
                                FormTextRow {
                                    id: srow
                                    // What SetWatchPref would store for the text as typed; "" = it would refuse it.
                                    readonly property string normalized: StoandlClient.normalizeSchedule(srow.value)
                                    label: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || "Daily hours, 24-hour clock"
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    value: prefLoader.pref.current || ""
                                    placeholderText: "HH:MM-HH:MM"
                                    inputMethodHints: Qt.ImhPreferNumbers | Qt.ImhNoPredictiveText
                                    error: srow.normalized === "" ? "Enter a window as HH:MM-HH:MM, e.g. 22:00-07:00" : ""
                                    onEditingFinished: {
                                        if (srow.normalized !== "" && srow.normalized !== prefLoader.pref.current) {
                                            page.applyPref(prefLoader.modelData.id, srow.normalized);
                                            srow.value = Qt.binding(function () { return prefLoader.pref.current || ""; });
                                        }
                                    }
                                }
                            }

                            // Time (a minute of the day: the night-backlight times): a 24 h HH:MM field, checked
                            // with the daemon's rules (StoandlClient.normalizeTime) and sent like a schedule.
                            Component {
                                id: timePref
                                FormTextRow {
                                    id: trow
                                    // What SetWatchPref would store for the text as typed; "" = it would refuse it.
                                    readonly property string normalized: StoandlClient.normalizeTime(trow.value)
                                    label: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || "24-hour clock"
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    value: prefLoader.pref.current || ""
                                    placeholderText: "HH:MM"
                                    inputMethodHints: Qt.ImhPreferNumbers | Qt.ImhNoPredictiveText
                                    error: trow.normalized === "" ? "Enter a time as HH:MM, e.g. 06:30" : ""
                                    onEditingFinished: {
                                        if (trow.normalized !== "" && trow.normalized !== prefLoader.pref.current) {
                                            page.applyPref(prefLoader.modelData.id, trow.normalized);
                                            trow.value = Qt.binding(function () { return prefLoader.pref.current || ""; });
                                        }
                                    }
                                }
                            }

                            // Night backlight follows the sun and Follow desktop appearance: stoandl.conf switches,
                            // not watch prefs, so they write through SetConfig (page.setConfSwitch).
                            Component {
                                id: confSwitchPref
                                FormSwitchRow {
                                    id: confSw
                                    text: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || ""
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    checked: prefLoader.pref.currentBool === true
                                    Connections {
                                        target: prefLoader
                                        function onPrefChanged() { confSw.checked = prefLoader.pref.currentBool === true; }
                                    }
                                    onToggled: {
                                        page.setConfSwitch(prefLoader.modelData.id, confSw.checked);
                                        confSw.checked = prefLoader.pref.currentBool === true;
                                    }
                                }
                            }

                            // A Quiet Time schedule (PebbleOS 4.42): its days and hours as the value, a switch
                            // that turns it on or off, and a click that opens QuietTimeSlotDialog.
                            Component {
                                id: quietSlotPref
                                FormOptionRow {
                                    text: prefLoader.pref.name || ""
                                    description: prefLoader.pref.subtitle || ""
                                    help: prefLoader.pref.helpText || ""
                                    locked: prefLoader.pref.enabled === false
                                    value: prefLoader.pref.slotSummary || ""
                                    onActivated: page.openSlot(prefLoader.modelData.id)
                                    QQC2.Switch {
                                        id: slotSwitch
                                        focusPolicy: Qt.NoFocus // the row takes focus
                                        enabled: prefLoader.pref.enabled !== false
                                        checked: prefLoader.pref.slotEnabled === true
                                        Accessible.name: (prefLoader.pref.name || "") + " on"
                                        Connections {
                                            target: prefLoader
                                            function onPrefChanged() { slotSwitch.checked = prefLoader.pref.slotEnabled === true; }
                                        }
                                        onToggled: {
                                            page.setSlotEnabled(prefLoader.pref, slotSwitch.checked);
                                            slotSwitch.checked = prefLoader.pref.slotEnabled === true;
                                        }
                                    }
                                }
                            }

                            // The unused schedules, as one row: it opens the dialog on the first of them (its `target`).
                            Component {
                                id: addSlotPref
                                FormCard.FormButtonDelegate {
                                    text: "Add schedule"
                                    description: prefLoader.pref.enabled === false ? (prefLoader.pref.subtitle || "")
                                                                                   : "Up to five; Quiet Time while any of them is on"
                                    icon.name: "list-add-symbolic"
                                    enabled: prefLoader.pref.enabled !== false
                                    onClicked: page.openSlot(prefLoader.pref.target, "New Quiet Time schedule")
                                }
                            }

                            // Unknown/future type: a read-only row rather than a broken control.
                            Component {
                                id: fallbackPref
                                FormCard.FormTextDelegate {
                                    text: prefLoader.pref.name || ""
                                    description: prefLoader.pref.current || ""
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // The stoandl.conf switch of the night-backlight row, and weather's, which it needs; a change re-renders.
    ConfigKey {
        id: sunKey
        key: "weather.backlight_sun_times"
        onKnownChanged: page.applyPrefs(page.watchPrefs, page.appTitles)
        onIsOnChanged: page.applyPrefs(page.watchPrefs, page.appTitles)
    }
    ConfigKey {
        id: weatherKey
        key: "weather.enabled"
        onIsOnChanged: page.applyPrefs(page.watchPrefs, page.appTitles)
    }
    // The switch above Dark Mode; a change re-renders.
    ConfigKey {
        id: desktopKey
        key: "appearance.follow_desktop"
        onKnownChanged: page.applyPrefs(page.watchPrefs, page.appTitles)
        onIsOnChanged: page.applyPrefs(page.watchPrefs, page.appTitles)
    }

    // The Quiet Time schedule editor (openSlot), built on first use.
    Loader {
        id: slotDialogLoader
        active: false
        sourceComponent: QuietTimeSlotDialog {
            onSlotApplied: (id, value) => page.applyPref(id, value)
        }
    }

    // The picker every option row opens (pickOption), built on first use.
    Loader {
        id: pickerLoader
        active: false
        sourceComponent: OptionPicker {}
    }

    FocusFlash {
        id: focusFlash
        flickable: page.flickable
    }

    Kirigami.PromptDialog {
        id: resetConfirm
        title: "Reset watch preferences"
        subtitle: "Set every watch preference back to its default? The watch gets them when it is next connected."
        standardButtons: QQC2.Dialog.Ok | QQC2.Dialog.Cancel
        onAccepted: page.resetAll()
    }
}
