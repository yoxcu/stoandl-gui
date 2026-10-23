import QtQuick
import QtQuick.Controls as QQC2

// A QQC2.ProgressBar (0–100) that exists only while `shown`. Breeze's bar (qqc2-breeze-style 6.7) runs
// its indeterminate animation in every instance, hidden or not, determinate or not, at the frame rate,
// so a bar kept around hidden costs CPU for the GUI's whole life, minimised too. Built on demand it
// costs nothing while it waits. Hidden with it, so a Layout gives the slot no margins or spacing.
Loader {
    id: slot
    property bool shown: false
    property real value: 0
    property bool indeterminate: false
    property string accessibleName: ""

    active: shown
    visible: shown
    sourceComponent: QQC2.ProgressBar {
        from: 0
        to: 100
        value: slot.value
        indeterminate: slot.indeterminate
        Accessible.name: slot.accessibleName
    }
}
