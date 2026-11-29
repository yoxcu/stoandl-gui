import QtQuick
import QtTest
import "../kirigami/qml"

// A tap on a settings row opens its picker and nothing else; the first tap outside the picker closes it and
// doesn't reach the row behind. On Qt 6.12 the rows' right-click TapHandler also took touch taps, so each tap
// opened the row's help tooltip above the picker, which then let that first tap through (HelpTapHandler).
// Uses the installed Kirigami: the bug needs Qt 6.12 (the builder's rootfs2), on 6.10 it passes either way.
Item {
    id: top
    width: 10; height: 10
    property var win: null

    TestCase {
        name: "RowTap"
        when: windowShown

        function tap(item, x, y) {
            var t = touchEvent(item);
            t.press(0, item, x, y).commit();
            wait(80);
            t.release(0, item, x, y).commit();
            wait(400);
        }
        function find(it, pred) {
            if (pred(it)) return it;
            for (var i = 0; i < it.children.length; ++i) { var r = find(it.children[i], pred); if (r) return r; }
            return null;
        }
        function helpOf(row) { return find(row, function (it) { return it.toolTipText !== undefined; }); }

        function init() {
            win = Qt.createQmlObject('import QtQuick; import QtQuick.Layouts; import org.kde.kirigami as Kirigami; import org.kde.kirigamiaddons.formcard as FormCard; import "../kirigami/qml"; ' +
                'Kirigami.ApplicationWindow { width: 450; height: 899; visible: true; property alias sw: sw; property alias opt: opt; property alias loader: pl; ' +
                'pageStack.initialPage: FormCard.FormCardPage { FormCard.FormCard { ' +
                '  FormSwitchRow { id: sw; text: "Quiet Time"; help: "Mutes alerts at night." } FormSwitchRow { text: "B"; help: "b" } FormSwitchRow { text: "C"; help: "c" } ' +
                '  FormSwitchRow { text: "D"; help: "d" } FormSwitchRow { text: "E"; help: "e" } ' +
                '  FormOptionRow { id: opt; text: "Text size"; value: "Larger"; help: "How big the text is."; onActivated: { pl.active = true; pl.item.choose("Text size", ["Smaller", "Default", "Larger"], 2, function () {}); } } } ' +
                '  Loader { id: pl; active: false; sourceComponent: OptionPicker {} } } }', top, "win");
            tryVerify(function () { return win.sw.width > 0 }, 3000);
            wait(500);
        }
        function cleanup() { win.destroy(); wait(50); }

        function test_tapOpensOnlyThePicker() {
            var value = find(win.opt, function (it) { return it.text === "Larger"; });
            tap(value, value.width / 2, value.height / 2);
            tryVerify(function () { return win.loader.item && win.loader.item.opened }, 3000);
            compare(helpOf(win.opt).toolTipVisible, false, "a tap opened the row's help too");
            var sw = find(win.sw, function (it) { var n = String(it); return /^Switch_/.test(n) && !/Delegate|Row/.test(n); });
            tap(sw, sw.width / 2, sw.height / 2);
            compare(win.sw.checked, false, "the first tap outside reached the switch behind the picker");
            compare(win.loader.item.visible, false, "the first tap outside left the picker open");
        }

        function test_tapOnASwitchRowOpensNoHelp() {
            tap(win.sw, win.sw.width / 3, win.sw.height / 2);
            compare(helpOf(win.sw).toolTipVisible, false);
        }

        function test_rightClickStillOpensHelp() {
            mouseClick(win.opt, win.opt.width / 3, win.opt.height / 2, Qt.RightButton);
            wait(100);
            compare(helpOf(win.opt).toolTipVisible, true);
            compare(win.loader.item, null, "no picker from a right click");
        }
    }
}
