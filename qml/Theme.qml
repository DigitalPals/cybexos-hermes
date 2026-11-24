pragma Singleton
import QtQuick
import Quickshell
import qs.Commons as Commons
import "ColorHelpers.js" as C

// The plugin's stand-in for the shell's private Common/Theme. It keeps the
// token names the Hermes views were written against and derives them from
// the public qs.Commons palette and style, so the widget follows the shell's
// font, scale, corners, accent and light/dark mode. Values that the public
// API does not carry (the wallpaper palette's container tones, glass) use the
// shell's default-theme constants, checked for contrast.
Singleton {
    id: root

    // ---- scale -------------------------------------------------------------
    readonly property var typography: Commons.Style.typography
    readonly property real typeScale: Math.max(0.5, (typography.body || 14) / 14)
    readonly property real contentScale: typeScale
    function scaled(value, scale) {
        return Math.round(value * (scale === undefined ? contentScale : scale));
    }

    readonly property string reducedMotionValue:
        (Quickshell.env("QS_REDUCED_MOTION") || "").trim().toLowerCase()
    readonly property bool reducedMotion:
        ["1", "true", "yes", "on"].includes(reducedMotionValue)

    // ---- surfaces ----------------------------------------------------------
    readonly property color popBg: Commons.Color.background
    readonly property string popHex: C.opaqueHex(popBg)
    readonly property bool dark: C.relativeLuminance(popHex) < 0.35
    readonly property color lightInk: "#18162c"
    readonly property color background: C.mixHex(popHex, dark ? "#000000" : "#18162c", dark ? 0.18 : 0.04)
    readonly property color menuBg: C.mixHex(popHex, "#ffffff", dark ? 0.03 : 0.55)
    readonly property color surfaceMenu: menuBg
    readonly property color panelSurface: background
    readonly property color barSurface: Commons.Color.panelBackground
    readonly property color copyReferenceBg: dark
        ? C.mixHex(popHex, "#ffffff", 0.09)
        : C.mixHex(C.opaqueHex(background), "#18162c", 0.13)
    readonly property string refHex: C.opaqueHex(copyReferenceBg)

    readonly property color stroke: dark ? Qt.rgba(1, 1, 1, 0.13)
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.13)
    readonly property color hairlineSoft: dark ? Qt.rgba(1, 1, 1, 0.05)
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.06)
    readonly property color chip: dark ? Qt.rgba(1, 1, 1, 0.08)
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.07)
    readonly property color chipHover: dark ? Qt.rgba(1, 1, 1, 0.16)
        : Qt.rgba(lightInk.r, lightInk.g, lightInk.b, 0.13)
    readonly property color hoverFill: chip
    readonly property color hoverFillStrong: chipHover
    readonly property color surfaceBorderColor: Commons.Color.popups.border

    // ---- text ----------------------------------------------------------------
    readonly property color textHi: C.ensureContrast(dark ? "#f2f0ea" : "#1f1d2b", refHex, 4.5)
    readonly property color textMid: C.ensureContrast(dark ? "#c3c0b7" : "#43415a", refHex, 4.5)
    readonly property color textLow: C.ensureContrast(dark ? "#b1ada4" : "#4f4d64", refHex, 4.5)
    readonly property color textDim: C.ensureContrast(dark ? "#a5a29a" : "#535168", refHex, 4.5)
    readonly property color textFaint: C.ensureContrast(dark ? "#9f9b92" : "#57556c", refHex, 4.5)
    readonly property color icon: C.ensureContrast(dark ? "#c8c5bb" : "#37354c", refHex, 4.5)

    // ---- accent and status ---------------------------------------------------
    readonly property color accent: Commons.Color.accent
    readonly property color accentText: C.ensureContrast(C.opaqueHex(accent), refHex, 4.5)
    readonly property color accentFg: C.foregroundFor(C.opaqueHex(accent)) === "#ffffff"
        ? "#ffffff" : "#1c1c12"
    readonly property color accentBg: Qt.rgba(accent.r, accent.g, accent.b, 0.24)
    readonly property color accentBgSoft: Qt.rgba(accent.r, accent.g, accent.b, 0.12)
    readonly property color accentGlow: Qt.rgba(accent.r, accent.g, accent.b, 0.50)
    function accentAlpha(alpha) {
        return Qt.rgba(accent.r, accent.g, accent.b, alpha);
    }
    readonly property color redText: C.ensureContrast(dark ? "#ff8f8f" : "#c22f2f", refHex, 4.5)
    readonly property color redBgSoft: Qt.rgba(1, 107 / 255, 107 / 255, 0.10)
    readonly property color redBorder: Qt.rgba(1, 107 / 255, 107 / 255, 0.38)
    readonly property color amberSeed: dark ? "#ffc26e" : "#b5761e"
    readonly property color amber: C.ensureContrast(C.opaqueHex(amberSeed), refHex, 4.5)
    readonly property color amberBgSoft: Qt.rgba(amberSeed.r, amberSeed.g, amberSeed.b, dark ? 0.09 : 0.08)
    readonly property color amberBorder: Qt.rgba(amberSeed.r, amberSeed.g, amberSeed.b, dark ? 0.38 : 0.35)
    readonly property color ok: C.ensureContrast(dark ? "#63d68c" : "#1f9d57", refHex, 4.5)

    // ---- menubar -------------------------------------------------------------
    readonly property string barHex: C.opaqueHex(barSurface)
    readonly property color barForeground: Commons.Color.foreground
    readonly property bool barLightForeground: C.relativeLuminance(C.opaqueHex(barForeground)) > 0.5
    readonly property color barTextHi: barForeground
    readonly property color barTextMid: C.contrastTone(barHex, C.opaqueHex(barForeground), 7)
    readonly property color barTextLow: C.contrastTone(barHex, C.opaqueHex(barForeground), 5.5)
    readonly property color barTextFaint: C.contrastTone(barHex, C.opaqueHex(barForeground), 4.5)
    readonly property color barIcon: C.contrastTone(barHex, C.opaqueHex(barForeground), 8)
    readonly property color barAccent: C.ensureContrast(C.opaqueHex(accent), barHex, 4.5)
    readonly property color barRed: C.ensureContrast(barLightForeground ? "#ff8f8f" : "#c22f2f", barHex, 4.5)
    readonly property color barAmber: C.ensureContrast(barLightForeground ? "#ffc26e" : "#b5761e", barHex, 4.5)
    readonly property color barChipHover: barLightForeground
        ? Qt.rgba(1, 1, 1, 0.09) : Qt.rgba(0, 0, 0, 0.09)

    // ---- type ------------------------------------------------------------------
    readonly property string fontMenu: Commons.Style.font.family
    readonly property string fontMono: "JetBrainsMono Nerd Font"
    readonly property var tabularNumberFeatures: ({ "tnum": 1 })
    readonly property real proseLineHeight: 1.5
    readonly property int weightRegular: 400
    readonly property int weightMedium: 500
    readonly property int weightSemibold: 600
    readonly property int weightBold: 700

    readonly property int iconTiny: scaled(11, typeScale)
    readonly property int iconSmall: scaled(13, typeScale)
    readonly property int iconMedium: scaled(16, typeScale)
    readonly property int iconLarge: scaled(20, typeScale)
    readonly property int iconHero: scaled(27, typeScale)
    readonly property int barIconSize: scaled(15, typeScale)

    // ---- metrics -----------------------------------------------------------------
    readonly property int chipHeight: scaled(28)
    readonly property int chipInnerHeight: scaled(24)
    readonly property int chipRadius: 7
    readonly property int barHeight: chipHeight + 8
    readonly property int barTopMargin: 0
    readonly property int barSideMargin: 0
    readonly property int barSpacing: 4
    readonly property int panelRadius: Commons.Style.cornerRadius
    readonly property int panelPadding: scaled(14)
    readonly property int panelHeaderHeight: scaled(52)
    readonly property int panelFooterHeight: scaled(30)
    readonly property int sectionHeaderHeight: scaled(22)
    readonly property int listRowHeight: scaled(34)
    readonly property int controlHeight: scaled(46)
    readonly property int inlineActionHeight: scaled(32)
    readonly property int pickerRowHeight: scaled(40)
    readonly property int iconTextSpacing: scaled(6)
    readonly property int t3MinWidth: 360
    readonly property int focusRingWidth: 2
    readonly property real stateHoverOpacity: 0.08
    readonly property real statePressedOpacity: 0.12
    // The shell draws focus rings only for keyboard focus; plugins cannot see
    // its FocusModality, so any active focus shows the ring.
    function focusWidth(focused) {
        return focused ? focusRingWidth : 0;
    }

    // ---- motion --------------------------------------------------------------------
    readonly property int chipFadeDuration: reducedMotion ? 0 : 160
    readonly property int pressDuration: reducedMotion ? 0 : 180
    readonly property int expandDuration: reducedMotion ? 0 : 280
    readonly property var springCurve: [0.32, 1.15, 0.3, 1.0, 1.0, 1.0]
}
