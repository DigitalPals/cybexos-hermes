// Locates the plugin's QML and helpers for the tests in this directory.
// The tests came from Cybex OS, where these files lived in Common/,
// Popovers/ and Bar/; in the plugin they all live in qml/.
const path = require("node:path");

const shellDir = path.resolve(__dirname, "../../qml");

// require() a pure-JS helper out of qml/ by name.
function load(name) {
    return require(path.join(shellDir, name));
}

// QML source as its English text reads: I18n.tr("Text") becomes "Text".
function untranslated(source) {
    return String(source).replace(/I18n\.tr\(("(?:[^"\\]|\\.)*")\)/g, "$1");
}

module.exports = { shellDir, load, untranslated };
