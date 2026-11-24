// Contrast helpers copied from Cybex OS Common/SettingsHelpers.js (6070fd83),
// trimmed to what the Hermes theme needs. Pure, so the Node tests load it.

function channelHex(value) {
    return Math.round(Math.min(1, Math.max(0, value)) * 255)
        .toString(16).padStart(2, "0");
}

function hexIn(value, fallback) {
    return typeof value === "string" && /^#[0-9a-fA-F]{6}$/.test(value) ? value : fallback;
}

// An opaque "#rrggbb" for a QML color or a "#rrggbb"/"#aarrggbb" string.
function opaqueHex(color) {
    if (color && typeof color === "object" && "r" in color)
        return "#" + [color.r, color.g, color.b].map(channelHex).join("");
    var text = String(color || "");
    if (/^#[0-9a-fA-F]{8}$/.test(text))
        return "#" + text.slice(3);
    return hexIn(text, "#000000");
}

function rgbIn(value, fallback) {
    var valid = hexIn(value, fallback || "#000000").toLowerCase();
    return [1, 3, 5].map(function(offset) {
        return parseInt(valid.slice(offset, offset + 2), 16) / 255;
    });
}

function relativeLuminance(value) {
    var linear = rgbIn(value).map(function(channel) {
        return channel <= 0.04045 ? channel / 12.92
            : Math.pow((channel + 0.055) / 1.055, 2.4);
    });
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
}

function contrastRatio(a, b) {
    var first = relativeLuminance(a);
    var second = relativeLuminance(b);
    return (Math.max(first, second) + 0.05) / (Math.min(first, second) + 0.05);
}

function mixHex(from, to, amount) {
    var start = rgbIn(from);
    var end = rgbIn(to);
    var t = Math.min(1, Math.max(0, amount));
    return "#" + start.map(function(channel, index) {
        return channelHex(channel + (end[index] - channel) * t);
    }).join("");
}

function foregroundFor(background) {
    return contrastRatio("#ffffff", background) >= contrastRatio("#000000", background)
        ? "#ffffff" : "#000000";
}

// Preserve a semantic colour when it already reads; otherwise pull it toward
// the background's automatically selected foreground until it does.
function ensureContrast(value, background, target) {
    var source = hexIn(value, foregroundFor(background)).toLowerCase();
    if (contrastRatio(source, background) >= target)
        return source;
    var foreground = foregroundFor(background);
    var low = 0;
    var high = 1;
    for (var i = 0; i < 16; i++) {
        var mid = (low + high) / 2;
        if (contrastRatio(mixHex(source, foreground, mid), background) >= target)
            high = mid;
        else
            low = mid;
    }
    return mixHex(source, foreground, high);
}

// The least amount of `foreground` mixed over `background` that reaches the
// target contrast: a quieter text step that still reads.
function contrastTone(background, foreground, target) {
    if (contrastRatio(foreground, background) < target)
        return foreground;
    var low = 0;
    var high = 1;
    for (var i = 0; i < 16; i++) {
        var mid = (low + high) / 2;
        if (contrastRatio(mixHex(background, foreground, mid), background) >= target)
            high = mid;
        else
            low = mid;
    }
    return mixHex(background, foreground, high);
}

if (typeof module !== "undefined" && module.exports)
    module.exports = {
        opaqueHex: opaqueHex, relativeLuminance: relativeLuminance,
        contrastRatio: contrastRatio, mixHex: mixHex, foregroundFor: foregroundFor,
        ensureContrast: ensureContrast, contrastTone: contrastTone
    };
