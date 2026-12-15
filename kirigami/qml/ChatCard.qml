import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kirigamiaddons.formcard as FormCard
import org.stoandl.gui

// The watch's Send Text app under Settings → Notifications › Chat: whether it can send now (ChatStatus) and its
// favourites (ListChatFavourites & co.), the contacts the app lists on the watch. The favourites are libpebble3's
// and editable while chat.enabled is off. The switch itself is the section's chat.enabled row above.
ColumnLayout {
    id: card
    spacing: 0

    property var favourites: []
    property var status: ({ kind: "", tail: "" })

    function toast(msg) { applicationWindow().showPassiveNotification(msg); }

    // Asynchronous: on open and when the daemon comes back (a restart applies chat.enabled).
    function reload() {
        if (!StoandlClient.daemonUp) { card.favourites = []; card.status = { kind: "", tail: "" }; return; }
        StoandlClient.fetch(card, [["chatFavourites"], ["chatStatus"]], function (r) {
            card.favourites = r[0] || [];
            card.status = r[1] || { kind: "", tail: "" };
            if (StoandlClient.smokeMs > 0)
                console.log("stoandl-smoke: chat " + card.status.kind + " · " + card.favourites.length + " favourites");
        });
    }
    // After an edit: the daemon answers once the list shows it, so this read is current.
    function reloadNow() {
        card.favourites = StoandlClient.chatFavourites();
    }

    readonly property string statusText: {
        switch (card.status.kind) {
        case "ready": return "Ready: the watch's Send Text app sends through this device's modem";
        case "off": return "Off: turn on Send Text from the watch above (applies after a restart)";
        case "unsupported": return "Not available: no modem that can send SMS is turned on";
        case "needs-permission": return "Not allowed: " + card.status.tail;
        default: return card.status.tail || "";
        }
    }

    function add() {
        var r = StoandlClient.addChatFavourite(nameRow.value, numberRow.value);
        if (r.ok) {
            nameRow.value = "";
            numberRow.value = "";
        } else {
            card.toast(r.tail || r.kind);
        }
        card.reloadNow();
    }

    function move(f, position) {
        var r = StoandlClient.moveChatFavourite(f.id, position);
        if (!r.ok) card.toast(r.tail || r.kind);
        card.reloadNow();
    }

    // A favourite goes at once; Undo adds it back where it was.
    function remove(f, index) {
        var r = StoandlClient.removeChatFavourite(f.id);
        if (r.ok) {
            applicationWindow().showPassiveNotification("Removed " + f.name, "long", "Undo", function () {
                var back = StoandlClient.addChatFavourite(f.name, f.number);
                if (back.ok) {
                    var list = StoandlClient.chatFavourites();
                    var added = list.length ? list[list.length - 1] : null;
                    if (added && added.number === f.number) StoandlClient.moveChatFavourite(added.id, index);
                } else {
                    card.toast("Could not add it back: " + (back.tail || back.kind));
                }
                card.reloadNow();
            });
        } else {
            card.toast(r.tail || r.kind);
        }
        card.reloadNow();
    }

    // Smoke hook (SchemaSections): add one, move it to the top, remove it again. Only against the mock: on a real
    // daemon the favourite would reach the watch's contacts.
    function smokeExercise() {
        if (!StoandlClient.daemonUp || StoandlClient.daemonVersion.indexOf("mock") !== 0) return;
        var before = StoandlClient.chatFavourites().length;
        var r = StoandlClient.addChatFavourite("Smoke", "+49 30 1234567");
        var added = r.ok ? StoandlClient.chatFavourites().filter(function (f) {
            return f.name === "Smoke" && f.number === "+49 30 1234567";
        }).pop() : null;
        if (!added) {
            console.log("stoandl-smoke: chat add " + r.kind + " · the favourite isn't listed");
            return;
        }
        StoandlClient.moveChatFavourite(added.id, 0);
        var top = StoandlClient.chatFavourites()[0].name;
        StoandlClient.removeChatFavourite(added.id);
        console.log("stoandl-smoke: chat add " + r.kind + " · top after move '" + top + "' · count "
                    + before + "→" + StoandlClient.chatFavourites().length);
        card.reloadNow();
    }

    Component.onCompleted: card.reload()

    // chat.enabled applies after a restart: the status follows when the daemon comes back.
    Connections {
        target: StoandlClient
        function onDaemonUpChanged() { card.reload(); }
    }

    FormCard.FormHeader { title: "Send Text favourites" }

    FormCard.FormCard {
        FormCard.FormTextDelegate {
            visible: card.statusText !== ""
            text: card.statusText
            icon.name: card.status.kind === "ready" ? "mail-send-symbolic" : "dialog-information-symbolic"
        }

        FormCard.FormTextDelegate {
            visible: card.favourites.length === 0
            text: "No favourites yet"
            description: "The Send Text app on the watch lists the people you add here."
        }

        Repeater {
            model: card.favourites
            delegate: FormCard.AbstractFormDelegate {
                id: row
                required property var modelData
                required property int index
                background: null
                hoverEnabled: false
                Accessible.name: modelData.name

                contentItem: RowLayout {
                    spacing: Kirigami.Units.smallSpacing

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        QQC2.Label {
                            Layout.fillWidth: true
                            text: row.modelData.name
                            elide: Text.ElideRight
                        }
                        QQC2.Label {
                            Layout.fillWidth: true
                            visible: row.modelData.number !== row.modelData.name
                            text: row.modelData.number
                            font: Kirigami.Theme.smallFont
                            color: Kirigami.Theme.disabledTextColor
                            elide: Text.ElideRight
                        }
                    }

                    QQC2.ToolButton {
                        icon.name: "go-up-symbolic"
                        display: QQC2.AbstractButton.IconOnly
                        text: "Move up"
                        enabled: row.index > 0
                        onClicked: card.move(row.modelData, row.index - 1)
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.text: text
                    }
                    QQC2.ToolButton {
                        icon.name: "go-down-symbolic"
                        display: QQC2.AbstractButton.IconOnly
                        text: "Move down"
                        enabled: row.index < card.favourites.length - 1
                        onClicked: card.move(row.modelData, row.index + 1)
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.text: text
                    }
                    QQC2.ToolButton {
                        icon.name: "list-remove-symbolic"
                        display: QQC2.AbstractButton.IconOnly
                        text: "Remove"
                        onClicked: card.remove(row.modelData, row.index)
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.text: text
                    }
                }
            }
        }

        FormCard.FormDelegateSeparator {}

        FormTextRow {
            id: nameRow
            label: "Name"
            placeholderText: "e.g. Alice (empty: the number)"
        }

        FormTextRow {
            id: numberRow
            label: "Number"
            placeholderText: "e.g. +49 170 1234567"
            inputMethodHints: Qt.ImhDialableCharactersOnly
        }

        // Enter in the number field adds.
        Connections {
            target: numberRow.field
            function onAccepted() { if (numberRow.value.trim() !== "") card.add(); }
        }

        FormCard.FormButtonDelegate {
            enabled: numberRow.value.trim() !== ""
            text: "Add favourite"
            icon.name: "list-add-symbolic"
            onClicked: card.add()
        }
    }
}
