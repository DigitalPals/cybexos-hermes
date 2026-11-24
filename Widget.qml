pragma ComponentBehavior: Bound

import QtQuick
import qs.Ui as Ui
import "qml"

// Hermes Agent for the Cybex OS menubar: the activity chip, and the
// conversation popover in the shared keyboard panel. One widget per output;
// they share the Hermes singletons, the bridge process and its socket.
Ui.Panel {
  id: root
  moduleName: "digitalpals.hermes"
  manageIpc: false

  readonly property bool showLabel: setting("showLabel", true) !== false
  readonly property string activityDetail: {
    const value = String(setting("activityDetail", "verb"))
    return ["full", "verb", "generic"].indexOf(value) >= 0 ? value : "verb"
  }

  // Read-only state for diagnostics and the engine check.
  readonly property string connectionState: HermesConnection.state
  readonly property string connectionError: HermesConnection.connectionError
  readonly property bool bridgeReady: Hermes.bridgeReady
  readonly property string chipLabel: chip.label
  readonly property bool popoverShown: !!panel.popover && panel.visible

  implicitWidth: chip.implicitWidth
  implicitHeight: chip.implicitHeight

  function publishOptions() {
    Hermes.opts = { showLabel: root.showLabel, activityDetail: root.activityDetail }
  }
  onShowLabelChanged: publishOptions()
  onActivityDetailChanged: publishOptions()

  // The bridge runs while at least one Hermes widget exists: it starts when
  // the plugin is enabled and stops when it is disabled or reloaded.
  Component.onCompleted: {
    publishOptions()
    HermesConnection.retain()
  }
  Component.onDestruction: HermesConnection.release()

  HermesChip {
    id: chip
    anchors.centerIn: parent
    bar: root.bar
    maxWidth: root.width
    held: root.opened
    displayMode: root.showLabel ? 2 : 0
    onClicked: root.toggle()
  }

  Ui.KeyboardPanel {
    id: panel
    anchorItem: chip
    owner: root
    bar: root.bar
    open: root.opened
    padding: 0
    focusTarget: keys
    readonly property var popover: popoverLoader.item
    contentWidth: popover ? panel.fittedContentWidth(popover.implicitWidth) : Theme.scaled(520)
    contentHeight: popover
      ? panel.fittedContentHeight(popover.implicitHeight - popover.detachedOverflowHeight)
      : Theme.scaled(200)

    FocusScope {
      id: keys
      anchors.fill: parent
      focus: true

      Keys.onPressed: event => {
        if (event.key !== Qt.Key_Escape)
          return
        event.accepted = true
        if (!panel.popover || !panel.popover.handleEscape())
          root.close()
      }

      // Built on open and kept through the fade-out, like the shell's
      // popouts: a closed popover holds no timers or text fields.
      Loader {
        id: popoverLoader
        active: panel.visible
        width: parent.width
        focus: true
        sourceComponent: HermesPopover {
          width: popoverLoader.width
          focus: true
          availableWidth: panel.availableCardWidth
          availableHeight: panel.availableCardHeight
        }
      }
    }
  }
}
