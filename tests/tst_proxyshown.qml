import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtTest
import "../kirigami/qml"

// ProxyShown against Kirigami Addons 1.15's FormDelegateLayout (rebuilt here as it ships, so it runs without
// that version installed). Run: QT_QPA_PLATFORM=offscreen qmltestrunner -input tests
Item {
    width: 400; height: 200

    property bool wanted: true
    property Item trailing: RowLayout {
        id: tr
        ProxyShown { item: tr; shown: wanted }
        Button { id: btn; text: "Settings" }
    }
    property Item bare: RowLayout { id: bareItem; Button { text: "Uninstall" } }

    Item {
        id: card
        anchors.fill: parent
        RowLayout {
            anchors.fill: parent
            Label { text: "assistant"; Layout.fillWidth: true }
            // FormDelegateLayout's trailing slot, verbatim.
            LayoutItemProxy { id: px; target: trailing; visible: target && target.visible }
            LayoutItemProxy { id: barePx; target: bare; visible: target && target.visible }
        }
    }

    TestCase {
        name: "ProxyShown"
        when: windowShown

        function test_cardHiddenThenShown() {
            compare(tr.visible, true);
            card.visible = false;
            wait(20);
            card.visible = true;
            wait(20);
            // Without ProxyShown the item stays hidden: the library bug this works around.
            compare(bareItem.visible, false, "the bare proxy still sticks");
            compare(tr.visible, true, "back with the card");
            compare(btn.visible, true);
        }

        function test_ownCondition() {
            wanted = false;
            wait(20);
            compare(tr.visible, false);
            compare(px.visible, false);
            wanted = true;
            wait(20);
            compare(tr.visible, true);
        }
    }
}
