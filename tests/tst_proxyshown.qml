import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtTest
import "../kirigami/qml"

// ProxyShown against Kirigami Addons 1.15's FormDelegateLayout, rebuilt here as it ships (a row whose
// contentItem holds `LayoutItemProxy { target: root.trailing; visible: target && target.visible }`), so it
// runs without that version installed. tst_proxyshown_formcard.qml does the same with the installed FormCard.
// Run: QT_QPA_PLATFORM=offscreen qmltestrunner -input tests
Item {
    id: top
    width: 400; height: 400

    // A form delegate as 1.15 builds it: `trailing` placed through a proxy in its contentItem.
    component Row: Item {
        id: rowRoot
        property Item trailing: null
        property bool wanted: true
        property alias proxy: px
        property Item contentItem: RowLayout {
            parent: rowRoot
            anchors.fill: parent
            Label { text: "assistant"; Layout.fillWidth: true }
            LayoutItemProxy { id: px; target: rowRoot.trailing; visible: target && target.visible }
        }
        anchors.fill: parent
    }

    Component {
        id: shownRow
        Row {
            id: r
            property alias button: btn
            trailing: RowLayout {
                id: tr
                ProxyShown { item: tr; row: r; shown: r.wanted }
                Button { id: btn; text: "Settings" }
            }
        }
    }

    Component {
        id: bareRow
        Row {
            property alias button: btn
            trailing: RowLayout { Button { id: btn; text: "Uninstall" } }
        }
    }

    // A row that switches its trailing item between two, each with its own condition (VoiceModelsCard).
    Component {
        id: switchingRow
        Row {
            id: r
            property bool tts: false
            property alias a: aItem
            property alias b: bItem
            trailing: tts ? bItem : aItem
            Button { id: aItem; text: "Try"; ProxyShown { item: aItem; row: r; shown: !r.tts } }
            Button { id: bItem; text: "Say"; ProxyShown { item: bItem; row: r; shown: r.tts } }
        }
    }

    Item { id: host; anchors.fill: parent }

    TestCase {
        name: "ProxyShown"
        when: windowShown

        function cleanup() { host.visible = true; }

        function test_hiddenThenShown() {
            var r = createTemporaryObject(shownRow, host);
            var bare = createTemporaryObject(bareRow, host);
            wait(20);
            compare(r.button.visible, true);
            host.visible = false;
            wait(20);
            host.visible = true;
            wait(20);
            compare(r.button.visible, true, "back with the card");
            // Without ProxyShown the item stays hidden: the library bug this works around.
            compare(bare.button.visible, false, "the bare proxy still sticks");
        }

        function test_createdWhileHidden() {
            host.visible = false;
            var r = createTemporaryObject(shownRow, host);
            wait(20);
            host.visible = true;
            wait(20);
            compare(r.button.visible, true, "a row made before its tab was shown");
        }

        function test_ownCondition() {
            var r = createTemporaryObject(shownRow, host);
            wait(20);
            r.wanted = false;
            wait(20);
            compare(r.button.visible, false);
            compare(r.proxy.visible, false);
            r.wanted = true;
            wait(20);
            compare(r.button.visible, true);
        }

        function test_switchingTarget() {
            var r = createTemporaryObject(switchingRow, host);
            wait(20);
            compare(r.a.visible, true);
            r.tts = true;
            wait(20);
            compare(r.proxy.target, r.b);
            compare(r.b.visible, true, "the new target's condition");
            r.tts = false;
            wait(20);
            compare(r.a.visible, true);
        }
    }
}
