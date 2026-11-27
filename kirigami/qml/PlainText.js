.pragma library

// Kirigami.InlineMessage has no textFormat: its label guesses (AutoText), so words an app supplies (its name,
// a permission's reason or a plugin's label) could show as markup or a link, or lose an `<account>`.

/** `text` for an InlineMessage, shown as typed: escaped, and marked as rich text so the escapes are read. */
function inline(text) {
    return "<span>" + String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") + "</span>";
}
