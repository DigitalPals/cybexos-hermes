pragma Singleton
import QtQuick
import Quickshell
import "I18nHelpers.js" as I18nHelpers
import "nl.js" as Nl

// The plugin's text in the session's language, as the shell's I18n does:
// LC_ALL, LC_MESSAGES, then LANG (CYBEXOS_LANG overrides for tests).
// Untranslated text stays English.
Singleton {
    id: root

    readonly property string language: I18nHelpers.languageFor([
        Quickshell.env("CYBEXOS_LANG"), Quickshell.env("LC_ALL"),
        Quickshell.env("LC_MESSAGES"), Quickshell.env("LANG")])
    readonly property var catalog: language === "nl" ? Nl.MESSAGES : ({})

    function tr(text: string): string {
        return I18nHelpers.translate(root.catalog, text);
    }

    function format(text: string, args: var): string {
        return I18nHelpers.format(root.catalog, text, args);
    }
}
