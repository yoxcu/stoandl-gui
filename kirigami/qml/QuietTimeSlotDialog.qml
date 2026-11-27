import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kirigamiaddons.formcard as FormCard
import org.stoandl.gui

// One of the watch's Quiet Time schedules (PebbleOS 4.42, the `quietslot` prefs qtSchedule0 to qtSchedule4):
// which days and the hours. WatchSettingsPage opens it from a schedule's row or from "Add schedule" (on the
// first unused slot) and applies what Save or Delete hands back through `slotApplied(id, value)`, in the daemon's
// own text form: `[off ]<every day|weekdays|weekends|Mon,Wed> HH:MM-HH:MM`, or `none` to delete. Days are
// day names there, never a mask; the seven toggles show Monday first. Whether the schedule is on stays as it
// was (a new one starts on): the row's switch turns it on and off.
Kirigami.Dialog {
    id: dialog

    /** The pref being edited and whether it holds a schedule now (Delete is offered only then). */
    property string prefId: ""
    property bool used: false
    property bool slotEnabled: true
    /** 0 every day, 1 weekdays, 2 weekends, 3 custom (the toggles below). */
    property int preset: 1
    /** Monday first, as shown. */
    property var days: [false, false, false, false, false, false, false]
    property string hours: "22:00-07:00"

    readonly property var presetNames: ["Every day", "Weekdays", "Weekends", "Custom"]
    readonly property var presetWords: ["every day", "weekdays", "weekends"]
    readonly property var dayNames: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    /** What SetWatchPref would store for the hours as typed; "" = it would refuse them. */
    readonly property string normalized: StoandlClient.normalizeSchedule(dialog.hours)
    readonly property bool valid: dialog.normalized !== "" && (dialog.preset !== 3 || dialog.days.indexOf(true) >= 0)

    /** Save (the schedule's text) or Delete ("none"). */
    signal slotApplied(string id, string value)

    title: "Quiet Time schedule"
    preferredWidth: applicationWindow().dialogWidth(24)
    standardButtons: QQC2.Dialog.NoButton
    showCloseButton: true

    /** Open on [id] (a `quietslot` pref) named [name] with its stored [current] text. */
    function openFor(id, name, current) {
        dialog.prefId = id;
        dialog.title = name;
        var cur = String(current || "none").trim();
        dialog.used = cur !== "none";
        dialog.slotEnabled = cur.indexOf("off ") !== 0;
        var body = dialog.slotEnabled ? cur : cur.slice(4);
        var cut = body.lastIndexOf(" ");
        var dayText = dialog.used && cut > 0 ? body.slice(0, cut) : "weekdays";
        dialog.hours = dialog.used && cut > 0 ? body.slice(cut + 1) : "22:00-07:00";
        var p = dialog.presetWords.indexOf(dayText);
        dialog.preset = p >= 0 ? p : 3;
        var picked = p >= 0 ? [] : dayText.split(",");
        dialog.days = dialog.dayNames.map(function (d) { return picked.indexOf(d) >= 0; });
        dialog.open();
    }

    /** The schedule as SetWatchPref takes it, or "" while it isn't valid. */
    function text() {
        if (!dialog.valid)
            return "";
        var dayText = dialog.preset < 3 ? dialog.presetWords[dialog.preset]
                    : dialog.dayNames.filter(function (d, i) { return dialog.days[i]; }).join(",");
        return (dialog.slotEnabled ? "" : "off ") + dayText + " " + dialog.normalized;
    }

    function toggleDay(i) {
        var d = dialog.days.slice();
        d[i] = !d[i];
        dialog.days = d;
    }

    function save() {
        var t = dialog.text();
        if (t === "")
            return;
        dialog.close();
        dialog.slotApplied(dialog.prefId, t);
    }

    function remove() {
        dialog.close();
        dialog.slotApplied(dialog.prefId, "none");
    }

    customFooterActions: [
        Kirigami.Action {
            text: "Delete"
            icon.name: "edit-delete-symbolic"
            visible: dialog.used
            onTriggered: dialog.remove()
        },
        Kirigami.Action {
            text: "Save"
            icon.name: "document-save-symbolic"
            enabled: dialog.valid
            onTriggered: dialog.save()
        }
    ]

    ColumnLayout {
        spacing: 0

        FormCard.FormCard {
            Layout.preferredWidth: applicationWindow().dialogWidth(24)

            Repeater {
                model: dialog.presetNames
                delegate: FormCard.FormRadioDelegate {
                    required property string modelData
                    required property int index
                    text: modelData
                    checked: dialog.preset === index
                    onToggled: if (checked) dialog.preset = index
                }
            }

            // The days of a custom schedule, Monday first.
            FormCard.AbstractFormDelegate {
                visible: dialog.preset === 3
                background: null
                hoverEnabled: false
                contentItem: Flow {
                    spacing: Kirigami.Units.smallSpacing
                    Repeater {
                        model: dialog.dayNames
                        delegate: QQC2.Button {
                            required property string modelData
                            required property int index
                            text: modelData
                            checkable: true
                            checked: dialog.days[index] === true
                            onClicked: dialog.toggleDay(index)
                        }
                    }
                }
            }

            FormCard.FormDelegateSeparator {}

            FormTextRow {
                id: hoursRow
                label: "Hours"
                description: "24-hour clock; past midnight it still belongs to the day it starts"
                value: dialog.hours
                placeholderText: "HH:MM-HH:MM"
                inputMethodHints: Qt.ImhPreferNumbers | Qt.ImhNoPredictiveText
                error: dialog.normalized === "" ? "Enter the hours as HH:MM-HH:MM, e.g. 22:00-07:00" : ""
                onValueChanged: dialog.hours = hoursRow.value
            }
        }

        QQC2.Label {
            visible: dialog.preset === 3 && dialog.days.indexOf(true) < 0
            Layout.fillWidth: true
            Layout.margins: Kirigami.Units.largeSpacing
            text: "Pick at least one day."
            wrapMode: Text.Wrap
            color: Kirigami.Theme.negativeTextColor
        }
    }
}
