import QtQuick
import org.kde.kirigami as Kirigami

// The watch's case as a small swatch, like the official app's watches screen: a rounded rectangle, or a
// circle for a Time Round / Round 2, filled with the case colour and ringed with its accent. Both come from
// the daemon (ListWatches' color/accent/shape, libpebble3's model table): no colour table here. A case
// without an accent gets a thin neutral outline, so a black case still shows on a dark theme, and a watch
// that reports no colour a neutral fill. Those colours depict the watch, not the app's chrome — like
// WatchCardPreview's, the exception to "theme colours only".
Rectangle {
    id: swatch

    property string caseColor: ""   // #rrggbb, "" = unknown
    property string accent: ""      // #rrggbb, "" = none
    property bool round: false

    implicitWidth: round ? 16 : 13
    implicitHeight: round ? 16 : 17
    radius: round ? width / 2 : 3
    color: caseColor !== "" ? caseColor : Kirigami.Theme.alternateBackgroundColor
    border.width: accent !== "" ? 2.5 : 1
    border.color: accent !== "" ? accent : Kirigami.Theme.disabledTextColor
}
