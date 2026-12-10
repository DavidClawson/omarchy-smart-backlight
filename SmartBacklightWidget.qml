import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "components"

// Bar button for Smart Backlight. Click opens a card with a Keyboard / Screen
// switch; each light has its mode, its curve (the other light's curve is
// drawn faintly behind) and its fixed level. Idle and fade settings are
// shared. Right click cycles the keyboard's mode.
BarWidget {
  id: root
  moduleName: "smartbacklight.ambient"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property var service: bar && bar.shell ? bar.shell.serviceFor("smartbacklight.ambient") : null
  readonly property var prefs: service ? service.settings : Model.parseSettings("")
  readonly property var keyboard: service ? service.keyboardChannel : null
  readonly property var screen: service ? service.screenChannel : null
  readonly property bool anyAuto: prefs.keyboard.mode === "auto" || prefs.screen.mode === "auto"

  // Which light the card is showing.
  property string selected: "keyboard"
  readonly property string other: selected === "keyboard" ? "screen" : "keyboard"
  readonly property var light: prefs[selected]
  readonly property var channel: selected === "screen" ? screen : keyboard
  readonly property real level: channel ? channel.currentPercent : 0

  property bool popupOpen: false
  function close() { popupOpen = false }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function seconds(v) { return Commons.I18n.formatNumber(v, v % 1 === 0 ? 0 : 1) }
  function percent(v) { return Commons.I18n.formatNumber(Math.round(v)) + "%" }
  function modeLabel(name, mode) {
    return strings.t(name === "screen" && mode === "off" ? "mode.manual" : "mode." + mode)
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.anyAuto ? "\u{F00E1}" : "\u{F00DF}"
    tooltipText: strings.t("tooltip")
      .arg(root.modeLabel("keyboard", root.prefs.keyboard.mode))
      .arg(root.percent(root.keyboard ? root.keyboard.currentPercent : 0))
      .arg(root.modeLabel("screen", root.prefs.screen.mode))
      .arg(root.percent(root.screen ? root.screen.currentPercent : 0))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton && root.service) {
        var order = ["auto", "on", "off"]
        var m = root.prefs.keyboard.mode
        root.service.setMode("keyboard", order[(order.indexOf(m) + 1) % order.length])
      } else {
        root.popupOpen = !root.popupOpen
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(320))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      Item {
        width: parent.width
        height: titleText.implicitHeight
        Text {
          id: titleText
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }
        Text {
          anchors.right: parent.right
          anchors.baseline: titleText.baseline
          textFormat: Text.PlainText
          text: strings.t("status.room").arg(Model.formatLux(root.service ? root.service.lux : -1))
          color: Commons.Color.popups.text
          opacity: 0.8
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }

      ButtonGroup {
        width: parent.width
        options: [
          { value: "keyboard", label: strings.t("light.keyboard") + "  " + root.percent(root.keyboard ? root.keyboard.currentPercent : 0) },
          { value: "screen", label: strings.t("light.screen") + "  " + root.percent(root.screen ? root.screen.currentPercent : 0) }
        ]
        value: root.selected
        foreground: Commons.Color.popups.text
        background: Commons.Color.popups.background
        onChanged: function(v) { root.selected = v }
      }

      ButtonGroup {
        width: parent.width
        options: [
          { value: "auto", label: strings.t("mode.auto") },
          { value: "on", label: strings.t("mode.on") },
          { value: "off", label: root.modeLabel(root.selected, "off") }
        ]
        value: root.light.mode
        foreground: Commons.Color.popups.text
        background: Commons.Color.popups.background
        onChanged: function(v) { if (root.service) root.service.setMode(root.selected, v) }
      }

      Text {
        width: parent.width
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        visible: text !== ""
        text: {
          if (root.selected === "screen" && root.light.mode === "off") return strings.t("status.manual")
          if (root.selected === "keyboard" && root.service && root.service.idle && root.light.mode !== "off")
            return strings.t("status.idle")
          if (root.channel && root.channel.overrideActive) return strings.t("status.override")
          return ""
        }
        color: Commons.Color.popups.text
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      // A level set with the brightness keys is held until the laptop sleeps.
      Button {
        visible: !!root.channel && root.channel.overrideActive && root.light.mode === "auto"
        text: strings.t("resume")
        foreground: Commons.Color.popups.text
        bordered: true
        onClicked: if (root.service) root.service.resumeAuto(root.selected)
      }

      CurveEditor {
        width: parent.width
        curve: root.light.curve
        ghostCurve: root.prefs[root.other].curve
        ambient: root.service ? root.service.ambient : -1
        level: root.channel && (root.channel.overrideActive || root.light.mode !== "auto") ? root.level
          : (root.service && root.service.ambient >= 0 ? Model.curveAt(root.light.curve, root.service.ambient) : 0)
        dimmed: root.light.mode !== "auto"
        textColor: Commons.Color.popups.text
        onEdited: function(c) { if (root.service) root.service.previewCurve(root.selected, c) }
        onCommitted: function(c) { if (root.service) root.service.updateLight(root.selected, { curve: c }) }
      }

      Text {
        width: parent.width
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        text: strings.t("curve.hint").arg(strings.t("light." + root.other).toLowerCase())
        color: Commons.Color.popups.text
        opacity: 0.55
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      // Level used in "On" mode.
      Column {
        width: parent.width
        spacing: Style.space(2)
        visible: root.light.mode === "on"
        Text {
          textFormat: Text.PlainText
          text: strings.t("onLevel").arg(Commons.I18n.formatNumber(Math.round(onSlider.liveValue)))
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
        PanelSlider {
          id: onSlider
          width: parent.width
          height: Style.space(22)
          bar: root.bar
          minimum: 1; maximum: 100; step: 1; integer: true
          value: root.light.onLevel
          onReleased: function(v) { if (root.service) root.service.updateLight(root.selected, { onLevel: Math.round(v) }) }
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(2)
        visible: root.selected === "keyboard"
        Text {
          textFormat: Text.PlainText
          text: idleSlider.liveValue <= 0 ? strings.t("idle.never")
            : strings.t("idle.after").arg(root.seconds(Math.round(idleSlider.liveValue / 5) * 5))
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
        PanelSlider {
          id: idleSlider
          width: parent.width
          height: Style.space(22)
          bar: root.bar
          minimum: 0; maximum: 120; step: 5; integer: true
          value: root.prefs.idleSeconds
          onReleased: function(v) { if (root.service) root.service.updateSettings({ idleSeconds: Math.round(v / 5) * 5 }) }
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(2)
        Text {
          textFormat: Text.PlainText
          text: rampSlider.liveValue <= 0 ? strings.t("fade.instant")
            : strings.t("fade.over").arg(root.seconds(Math.round(rampSlider.liveValue * 4) / 4))
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
        PanelSlider {
          id: rampSlider
          width: parent.width
          height: Style.space(22)
          bar: root.bar
          minimum: 0; maximum: 5; step: 0.25
          value: root.prefs.rampSeconds
          onReleased: function(v) { if (root.service) root.service.updateSettings({ rampSeconds: Math.round(v * 4) / 4 }) }
        }
      }

      Button {
        text: strings.t("curve.reset").arg(strings.t("light." + root.selected).toLowerCase())
        foreground: Commons.Color.popups.text
        bordered: true
        onClicked: if (root.service) root.service.resetCurve(root.selected)
      }
    }
  }
}
