import QtQuick

// A settings row's right click (mouse or touchpad): opens its (?) help, as RowHelp's long press and F1 do.
// A finger has no buttons, so a TapHandler that only names acceptedButtons also takes every touch tap on
// Qt 6.12: each tap on a row then opened its help tooltip too, above the picker the tap opened (tooltips stack
// over it), where it took the first tap outside and let that tap through to the row behind. Hence the devices.
TapHandler {
    /** The row's RowHelp. */
    required property Item help

    acceptedButtons: Qt.RightButton
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    onTapped: help.show()
}
