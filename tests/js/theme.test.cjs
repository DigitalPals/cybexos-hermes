// The plugin's Theme derives its tokens from the public qs.Commons palette
// with these helpers; copy must stay readable on any palette.
const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const C = load("ColorHelpers.js");

test("opaqueHex accepts QML colours and #aarrggbb strings", () => {
    assert.equal(C.opaqueHex({ r: 1, g: 0.5, b: 0, a: 0.3 }), "#ff8000");
    assert.equal(C.opaqueHex("#80112233"), "#112233");
    assert.equal(C.opaqueHex("#112233"), "#112233");
    assert.equal(C.opaqueHex("nonsense"), "#000000");
});

test("ensureContrast lifts copy to the requested ratio and keeps colours that read", () => {
    for (const background of ["#201e1b", "#f1f0f5", "#808080", "#3355ff"]) {
        for (const value of ["#9f9b92", "#57556c", "#60a5fa", "#ffc26e"]) {
            const result = C.ensureContrast(value, background, 4.5);
            assert.ok(C.contrastRatio(result, background) >= 4.49,
                `${value} on ${background} -> ${result}`);
        }
    }
    assert.equal(C.ensureContrast("#f2f0ea", "#201e1b", 4.5), "#f2f0ea");
});

test("contrastTone finds a quieter step that still reads", () => {
    const tone = C.contrastTone("#201e1b", "#f2f0ea", 4.5);
    assert.ok(C.contrastRatio(tone, "#201e1b") >= 4.49);
    assert.ok(C.contrastRatio(tone, "#201e1b") < C.contrastRatio("#f2f0ea", "#201e1b"));
});
