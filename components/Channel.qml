import QtQuick
import Quickshell.Io
import "../Model.js" as Model

// One light (keyboard or screen): works out its target from the room, fades
// toward it, and notices when something else sets the light. A level set by
// hand (the brightness keys) in auto mode is held until the service clears it:
// on wake from sleep, or "Resume auto" in the panel.
Item {
  id: ch

  property string name: ""
  property string device: ""         // brightnessctl device name
  property string sysfsPath: ""      // /sys/class/<class>/<device>
  property int max: 0
  property int minRaw: 0             // floor in auto and on (screen: 1)
  property bool fadesWhenIdle: false // keyboard: off after idleSeconds
  property real deadband: 2          // % change in target worth acting on
  // The lock screen turns the keyboard light off when it blanks and restores
  // it on wake; those writes are adopted rather than taken as the user's.
  // Nothing outside the user touches the screen's backlight, so it is false there.
  property bool adoptAfterWake: false

  // Fed by the service.
  property var light: ({ mode: "auto", onLevel: 50, curve: [] })
  property real ambient: -1
  property bool idle: false
  property double activeSince: 0
  property real rampSeconds: 1.5
  property var log: function(msg) {}

  readonly property bool ready: device !== "" && max > 0
  property real targetPercent: 0
  property real currentPercent: 0
  property int lastWrittenRaw: -1
  property bool overrideActive: false
  property real overridePercent: 0
  property bool fastRamp: false

  // A temporary ceiling another plugin can ask for (a screensaver dimming
  // the screen while it shows). While set, the light fades to at most
  // capPercent, whatever the mode; lifting it fades back. In Manual mode the
  // light goes back to where it was before the cap.
  property real capPercent: -1
  property real beforeCapPercent: -1
  property real restorePercent: -1

  function readRaw() {
    brightnessFile.reload()
    brightnessFile.waitForJob()
    var raw = parseInt(String(brightnessFile.text() || "").trim())
    return isFinite(raw) ? raw : -1
  }

  function start() {
    if (!ready) return
    var raw = readRaw()
    lastWrittenRaw = raw >= 0 ? raw : 0
    currentPercent = 100 * lastWrittenRaw / max
    targetPercent = currentPercent
    recompute(true)
  }

  function clearOverride() { overrideActive = false }

  function resumeAuto() {
    if (!overrideActive) return
    log(name + " resume auto")
    overrideActive = false
    recompute(true)
  }

  function setCap(percent) {
    if (!ready) return
    if (capPercent < 0) beforeCapPercent = currentPercent
    restorePercent = -1
    capPercent = Math.max(0, Math.min(100, percent))
    log(name + " capped at " + capPercent + "%")
    recompute(true)
  }

  function clearCap() {
    if (capPercent < 0) return
    capPercent = -1
    if (light.mode === "off") restorePercent = beforeCapPercent
    fastRamp = true
    log(name + " cap lifted")
    recompute(true)
  }

  function recompute(force) {
    if (!ready) return
    var t
    var mode = light.mode
    if (mode === "off") t = fadesWhenIdle ? 0 : -1
    else if (fadesWhenIdle && idle) t = 0
    else if (mode === "on") t = light.onLevel
    else if (overrideActive) t = overridePercent
    else if (ambient < 0 && capPercent < 0) return
    else t = ambient < 0 ? currentPercent : Model.curveAt(light.curve, ambient)

    if (capPercent >= 0) t = Math.min(t < 0 ? beforeCapPercent : t, capPercent)
    else if (t < 0 && restorePercent >= 0) t = restorePercent

    // The screen in "off" is left alone (a dark screen is the lock's job).
    if (t < 0) { rampTimer.stop(); return }

    if (force || Math.abs(t - targetPercent) >= deadband || (t === 0) !== (targetPercent === 0))
      targetPercent = t
    if (Math.abs(targetPercent - currentPercent) > 0.01 && !rampTimer.running) rampTimer.start()
  }

  // Called once a second by the service, after the room has been read.
  function tick() {
    if (!ready) return
    detectExternalChange()
    recompute(false)
  }

  // Returns true when something other than this channel set the light.
  // Checked once a second, and before every step of a fade so a key press
  // in the middle of one is not written over.
  function detectExternalChange() {
    if (writer.running || lastWrittenRaw < 0) return false
    var raw = readRaw()
    if (raw < 0 || Math.abs(raw - lastWrittenRaw) <= (max > 50 ? 1 : 0)) return false

    var pct = 100 * raw / max
    lastWrittenRaw = raw
    currentPercent = pct
    if (adoptAfterWake && (idle || Date.now() - activeSince < 5000)) {
      log(name + " external write " + raw + " adopted (idle or just woke)")
      return true
    }
    rampTimer.stop()
    if (light.mode === "auto") {
      overrideActive = true
      overridePercent = pct
      targetPercent = pct
      log(name + " manual level " + raw + " held until wake")
    } else if (light.mode === "on") {
      targetPercent = pct
    }
    return true
  }

  function writeRaw(raw) {
    if (raw === lastWrittenRaw) return true
    if (writer.running) return false
    writer.command = ["brightnessctl", "-q", "-d", device, "set", String(raw)]
    writer.running = true
    lastWrittenRaw = raw
    return true
  }

  onIdleChanged: {
    fastRamp = !idle && fadesWhenIdle
    if (fadesWhenIdle) recompute(true)
  }
  onLightChanged: recompute(true)

  FileView {
    id: brightnessFile
    path: ch.sysfsPath ? ch.sysfsPath + "/brightness" : ""
    blockLoading: true
    printErrors: false
  }

  Process { id: writer }

  // 25 ticks a second, only while a fade is under way.
  Timer {
    id: rampTimer
    interval: 40
    repeat: true
    onTriggered: {
      if (ch.detectExternalChange()) {
        if (Math.abs(ch.targetPercent - ch.currentPercent) < 0.01) stop()
        return
      }
      var seconds = ch.fastRamp ? Math.min(0.3, ch.rampSeconds) : ch.rampSeconds
      var maxStep = seconds <= 0 ? 100 : 100 / (seconds * 25)
      var next = Model.stepToward(ch.currentPercent, ch.targetPercent, maxStep)
      // The floor applies except when fading the keyboard fully off.
      var floor = ch.targetPercent <= 0 && ch.fadesWhenIdle ? 0 : ch.minRaw
      if (!ch.writeRaw(Model.percentToRaw(next, ch.max, floor))) return
      ch.currentPercent = next
      if (Math.abs(next - ch.targetPercent) < 0.01) {
        ch.currentPercent = ch.targetPercent
        ch.fastRamp = false
        if (ch.restorePercent >= 0 && Math.abs(ch.targetPercent - ch.restorePercent) < 0.01) ch.restorePercent = -1
        stop()
      }
    }
  }
}
