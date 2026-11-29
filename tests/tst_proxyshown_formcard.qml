import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtTest
import org.kde.kirigamiaddons.formcard as FormCard
import "../kirigami/qml"

// ProxyShown with the installed FormCard: a row made while its page is hidden shows its trailing buttons once
// the page is shown (Apps & Faces' extension row on a fresh start, Kirigami Addons 1.15).
Item {
    width: 400; height: 400

    Component {
        id: rowComp
        FormCard.FormSwitchDelegate {
            id: row
            property alias button: btn
            text: "assistant"
            checked: true
            trailing: RowLayout {
                id: tr
                ProxyShown { item: tr; row: row }
                QQC2.ToolButton { id: btn; text: "Uninstall" }
            }
        }
    }

    Item { id: page; anchors.fill: parent }

    TestCase {
        name: "ProxyShownFormCard"
        when: windowShown

        function cleanup() { page.visible = true; }

        function test_createdWhileHidden() {
            page.visible = false;
            var r = createTemporaryObject(rowComp, page);
            wait(50);
            page.visible = true;
            wait(50);
            compare(r.button.visible, true);
        }

        function test_hiddenThenShown() {
            var r = createTemporaryObject(rowComp, page);
            wait(50);
            page.visible = false;
            wait(50);
            page.visible = true;
            wait(50);
            compare(r.button.visible, true);
        }
    }
}
