import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import "Model.js" as Model
import "components"

// Smart Backlight. Reads the ambient light sensor once a second, smooths it,
// and drives two lights from it, each through its own curve: the keyboard
// backlight (which also fades out after idleSeconds without input) and the
// built-in screen's backlight (never below its lowest lit level).
Item {
  id: root

  // Injected by omarchy-shell.
  property var shell: null

  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/smartbacklight"
  readonly property string settingsPath: stateDir + "/settings.json"

  property var settings: Model.parseSettings("")

  property string sensorPath: ""
  readonly property bool ready: sensorPath !== "" && (keyboard.ready || screen.ready)

  property real lux: -1
  property real ambient: -1            // smoothed, 0-100
  property double activeSince: 0
  readonly property bool idle: idleMonitor.isIdle

  // Detail logging only with SMARTBACKLIGHT_DEBUG=1 in the shell's environment.
  readonly property bool debug: Quickshell.env("SMARTBACKLIGHT_DEBUG") === "1"
  function log(msg) { if (root.debug) console.log("smartbacklight " + msg) }

  // ----------------------------------------------------------- public API
  readonly property var keyboardChannel: keyboard
  readonly property var screenChannel: screen
  function channel(name) { return name === "screen" ? screen : keyboard }

  function setMode(light, mode) { updateLight(light, { mode: mode }) }

  function updateLight(light, patch) {
    var next = JSON.parse(JSON.stringify(root.settings))
    for (var k in patch) next[light][k] = patch[k]
    channel(light).clearOverride()
    save(next)
  }

  function updateSettings(patch) {
    var next = JSON.parse(JSON.stringify(root.settings))
    for (var k in patch) next[k] = patch[k]
    save(next)
  }

  // Try a curve live without saving it (while a point is being dragged).
  function previewCurve(light, curve) {
    var next = JSON.parse(JSON.stringify(root.settings))
    next[light].curve = Model.normalizeCurve(curve, Model.DEFAULTS[light].curve)
    channel(light).clearOverride()
    root.settings = next
  }

  function resumeAuto(light) { channel(light).resumeAuto() }

  function resetCurve(light) { updateLight(light, { curve: Model.DEFAULTS[light].curve }) }

  function save(next) {
    var parsed = Model.parseSettings(JSON.stringify(next))
    root.settings = parsed
    settingsFile.setText(JSON.stringify(parsed, null, 2) + "\n")
  }

  // ------------------------------------------------------------- sampling
  function readSensor() {
    sensorFile.reload()
    sensorFile.waitForJob()
    return Model.parseSensor(sensorFile.text())
  }

  // The sample timer stops while the laptop sleeps, so a long gap between
  // samples means it just woke: levels set by hand go back to auto.
  property double lastSampleAt: 0

  function sample() {
    if (!root.ready) return
    var now = Date.now()
    if (root.lastSampleAt > 0 && now - root.lastSampleAt > 20000) {
      log("woke from sleep; back to auto")
      root.activeSince = now
      keyboard.clearOverride()
      screen.clearOverride()
    }
    root.lastSampleAt = now
    var value = readSensor()
    if (isFinite(value) && value >= 0) {
      root.lux = value
      var a = Model.ambientFromLux(value)
      root.ambient = root.ambient < 0 ? a : root.ambient + (a - root.ambient) * root.settings.smoothing
    }
    keyboard.tick()
    screen.tick()
  }

  onIdleChanged: {
    if (!idle) root.activeSince = Date.now()
    log(idle ? "idle" : "active")
  }

  // ------------------------------------------------------------- lights
  Channel {
    id: keyboard
    name: "keyboard"
    fadesWhenIdle: true
    adoptAfterWake: true
    deadband: 2
    light: root.settings.keyboard
    ambient: root.ambient
    idle: root.idle
    activeSince: root.activeSince
    rampSeconds: root.settings.rampSeconds
    log: root.log
  }

  Channel {
    id: screen
    name: "screen"
    minRaw: 1
    // About two-thirds of one hardware level, so the room's flicker
    // can't hop the screen between neighbouring levels.
    deadband: max > 0 ? Math.max(2, 66 / max) : 5
    light: root.settings.screen
    ambient: root.ambient
    idle: root.idle
    activeSince: root.activeSince
    rampSeconds: root.settings.rampSeconds
    log: root.log
  }

  // ------------------------------------------------------------- hardware
  Process {
    id: discover
    running: true
    command: ["bash", "-c",
      "for f in /sys/bus/iio/devices/iio:device*/in_illuminance_input /sys/bus/iio/devices/iio:device*/in_illuminance_raw /sys/devices/platform/applesmc.*/light; do [ -r \"$f\" ] && { echo \"sensor $f\"; break; }; done; " +
      "for l in /sys/class/leds/*kbd_backlight*; do [ -e \"$l\" ] && { echo \"keyboard ${l##*/} $(cat \"$l/max_brightness\")\"; break; }; done; " +
      "d=$(omarchy-hw-display 2>/dev/null) || d=$(ls /sys/class/backlight | head -1); " +
      "[ -n \"$d\" ] && [ -e \"/sys/class/backlight/$d\" ] && echo \"screen $d $(cat /sys/class/backlight/$d/max_brightness)\""]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = String(text || "").trim().split("\n")
        for (var i = 0; i < lines.length; i++) {
          var f = lines[i].split(" ")
          if (f[0] === "sensor" && f[1] && f[1].indexOf("/sys/") === 0) root.sensorPath = f[1]
          else if (f[0] === "keyboard" && f.length >= 3) {
            keyboard.sysfsPath = "/sys/class/leds/" + f[1]
            keyboard.device = f[1]
            keyboard.max = parseInt(f[2]) || 0
          } else if (f[0] === "screen" && f.length >= 3) {
            screen.sysfsPath = "/sys/class/backlight/" + f[1]
            screen.device = f[1]
            screen.max = parseInt(f[2]) || 0
          }
        }
        var saved = String(settingsFile.text() || "")
        if (saved.trim()) root.settings = Model.parseSettings(saved)

        if (root.ready) {
          console.info("smartbacklight: sensor " + root.sensorPath
            + ", keyboard " + (keyboard.ready ? keyboard.device + " (max " + keyboard.max + ")" : "none")
            + ", screen " + (screen.ready ? screen.device + " (max " + screen.max + ")" : "none"))
          root.activeSince = Date.now()
          keyboard.start()
          screen.start()
          root.sample()
        } else {
          console.warn("smartbacklight: " + (root.sensorPath ? "no keyboard or screen backlight" : "no ambient light sensor") + " found; idle")
        }
      }
    }
  }

  FileView {
    id: sensorFile
    path: root.sensorPath
    blockLoading: true
    printErrors: false
  }

  FileView {
    id: settingsFile
    path: root.settingsPath
    blockLoading: true
    atomicWrites: true
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.settings = Model.parseSettings(text())
      root.log("settings loaded")
    }
    onLoadFailed: {
      Quickshell.execDetached(["mkdir", "-p", root.stateDir])
      setText(JSON.stringify(Model.DEFAULTS, null, 2) + "\n")
    }
  }

  Timer {
    id: sampleTimer
    interval: 1000
    repeat: true
    running: root.ready
    onTriggered: root.sample()
  }

  IdleMonitor {
    id: idleMonitor
    enabled: root.ready && root.settings.idleSeconds > 0 && !idleRearm.running
    respectInhibitors: false
    timeout: Math.max(1, root.settings.idleSeconds)
  }

  // A retimed IdleMonitor may not rebind; pulse it off (as omarchy.idle does).
  Timer {
    id: idleRearm
    interval: 150
  }
  property int lastIdleSeconds: -1
  onSettingsChanged: {
    if (settings.idleSeconds !== lastIdleSeconds) {
      lastIdleSeconds = settings.idleSeconds
      idleRearm.restart()
    }
  }

  // For other plugins and scripts:
  //   omarchy-shell smartbacklight dimScreen 20   fade the screen to at most 20%
  //   omarchy-shell smartbacklight undimScreen    lift that again
  //   omarchy-shell smartbacklight resume screen  drop a held manual level
  ShellIpc {
    target: "smartbacklight"
    function dimScreen(percent: string): string {
      var p = parseFloat(percent)
      if (!isFinite(p)) return "bad percent"
      screen.setCap(p)
      return "dimmed"
    }
    function undimScreen(): string {
      screen.clearCap()
      return "undimmed"
    }
    function resume(light: string): string {
      if (light !== "screen" && light !== "keyboard") return "unknown light"
      channel(light).resumeAuto()
      return "resumed"
    }
    function status(): string {
      return JSON.stringify({
        lux: root.lux, ambient: Math.round(root.ambient), idle: root.idle,
        keyboard: { percent: Math.round(keyboard.currentPercent), held: keyboard.overrideActive },
        screen: { percent: Math.round(screen.currentPercent), held: screen.overrideActive, cap: screen.capPercent }
      })
    }
  }
}
