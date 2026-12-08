// Pure logic for the auto keyboard backlight: ambient scale, curve, settings.
// No QML here, so it can be tested with node (see tests/model.test.js).

var MAX_LUX = 10000

var LIGHTS = ["keyboard", "screen"]

// Ambient is 0-100 on a log scale of lux:
// 7 ≈ 1 lux, 19 ≈ 5 lux, 35 ≈ 25 lux, 46 ≈ 67 lux (lit room), 62 ≈ 300 lux.
var DEFAULTS = {
  keyboard: {
    mode: "auto",        // "auto" | "on" | "off"
    onLevel: 50,         // % used in "on" mode
    // A bell: dim in the dark (eyes adapted), brightest in a dim room, off
    // once the keycaps are readable by room light.
    curve: [[0, 20], [15, 40], [27, 60], [37, 30], [43, 0], [100, 0]]
  },
  screen: {
    mode: "auto",
    onLevel: 70,
    // Rises with the room: dim in the dark, full in daylight.
    curve: [[0, 8], [20, 20], [40, 45], [55, 70], [70, 100], [100, 100]]
  },
  idleSeconds: 30,       // keyboard fades out after this long without input; 0 = never
  rampSeconds: 1.5,      // time a full 0-100 change takes
  smoothing: 0.25,       // weight of each new sensor sample (0-1]
  overrideDelta: 15      // ambient change that ends a manual override
}

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v))
}

// Lux to a 0-100 perceptual scale (log10), so the dark end gets room.
function ambientFromLux(lux) {
  var l = Number(lux)
  if (!(l >= 0)) return 0
  return clamp(100 * Math.log(1 + l) / Math.log(1 + MAX_LUX), 0, 100)
}

function luxFromAmbient(ambient) {
  return Math.pow(1 + MAX_LUX, clamp(ambient, 0, 100) / 100) - 1
}

// "(9,0)" from applesmc, or a plain number from iio.
function parseSensor(text) {
  var s = String(text || "").trim()
  var m = s.match(/^\(?\s*(-?\d+(?:\.\d+)?)/)
  return m ? Number(m[1]) : NaN
}

// Linear interpolation through points sorted by ambient.
function curveAt(curve, ambient) {
  var pts = normalizeCurve(curve)
  var a = clamp(ambient, 0, 100)
  if (a <= pts[0][0]) return pts[0][1]
  for (var i = 1; i < pts.length; i++) {
    if (a <= pts[i][0]) {
      var p = pts[i - 1], q = pts[i]
      var span = q[0] - p[0]
      return span <= 0 ? q[1] : p[1] + (q[1] - p[1]) * (a - p[0]) / span
    }
  }
  return pts[pts.length - 1][1]
}

function normalizeCurve(curve, fallback) {
  var out = []
  if (Array.isArray(curve)) {
    for (var i = 0; i < curve.length && out.length < 16; i++) {
      var c = curve[i]
      if (!Array.isArray(c) || c.length < 2) continue
      var x = Number(c[0]), y = Number(c[1])
      if (!isFinite(x) || !isFinite(y)) continue
      out.push([clamp(x, 0, 100), clamp(y, 0, 100)])
    }
  }
  if (out.length < 2) out = (fallback || DEFAULTS.keyboard.curve).map(function(p) { return p.slice() })
  out.sort(function(p, q) { return p[0] - q[0] })
  return out
}

function num(v, fallback, lo, hi) {
  var n = Number(v)
  return isFinite(n) ? clamp(n, lo, hi) : fallback
}

function parseLight(raw, defaults) {
  var r = raw && typeof raw === "object" && !Array.isArray(raw) ? raw : {}
  return {
    mode: ["auto", "on", "off"].indexOf(r.mode) >= 0 ? r.mode : defaults.mode,
    onLevel: num(r.onLevel, defaults.onLevel, 0, 100),
    curve: normalizeCurve(r.curve, defaults.curve)
  }
}

function parseSettings(text) {
  var raw = {}
  try { raw = JSON.parse(String(text || "")) || {} } catch (e) { raw = {} }
  if (typeof raw !== "object" || Array.isArray(raw)) raw = {}
  // Version 0.1 kept the keyboard's mode, level and curve at the top level.
  var keyboard = raw.keyboard
  if (!keyboard && (raw.mode || raw.curve || raw.onLevel !== undefined))
    keyboard = { mode: raw.mode, onLevel: raw.onLevel, curve: raw.curve }
  return {
    keyboard: parseLight(keyboard, DEFAULTS.keyboard),
    screen: parseLight(raw.screen, DEFAULTS.screen),
    idleSeconds: Math.round(num(raw.idleSeconds, DEFAULTS.idleSeconds, 0, 3600)),
    rampSeconds: num(raw.rampSeconds, DEFAULTS.rampSeconds, 0, 10),
    smoothing: num(raw.smoothing, DEFAULTS.smoothing, 0.02, 1),
    overrideDelta: num(raw.overrideDelta, DEFAULTS.overrideDelta, 1, 100)
  }
}

// One ramp tick: move current toward target by at most maxStep.
function stepToward(current, target, maxStep) {
  if (Math.abs(target - current) <= maxStep) return target
  return current + (target > current ? maxStep : -maxStep)
}

// minRaw keeps a light from reaching 0 (the screen: raw 0 is backlight off).
function percentToRaw(percent, max, minRaw) {
  return Math.max(minRaw || 0, Math.round(clamp(percent, 0, 100) * max / 100))
}

// ------------------------------------------------------------ curve editing
// The first and last points stay pinned at ambient 0 and 100 (only their
// level moves); interior points stay between their neighbours.

function copyCurve(curve) {
  return normalizeCurve(curve).map(function(p) { return p.slice() })
}

function movePoint(curve, index, x, y) {
  var pts = copyCurve(curve)
  if (index < 0 || index >= pts.length) return pts
  var last = pts.length - 1
  var nx
  if (index === 0) nx = 0
  else if (index === last) nx = 100
  else nx = clamp(x, pts[index - 1][0] + 1, pts[index + 1][0] - 1)
  pts[index] = [Math.round(nx), Math.round(clamp(y, 0, 100))]
  return pts
}

function addPoint(curve, x, y) {
  var pts = copyCurve(curve)
  if (pts.length >= 16) return pts
  var nx = Math.round(clamp(x, 1, 99))
  for (var i = 0; i < pts.length; i++) if (pts[i][0] === nx) return pts
  pts.push([nx, Math.round(clamp(y, 0, 100))])
  pts.sort(function(p, q) { return p[0] - q[0] })
  return pts
}

function removePoint(curve, index) {
  var pts = copyCurve(curve)
  if (index <= 0 || index >= pts.length - 1 || pts.length <= 2) return pts
  pts.splice(index, 1)
  return pts
}

// Index of the point nearest (px, py) in pixels within radius, else -1.
function hitPoint(curve, px, py, width, height, radius) {
  var pts = normalizeCurve(curve)
  var best = -1, bestD = radius * radius
  for (var i = 0; i < pts.length; i++) {
    var dx = pts[i][0] / 100 * width - px
    var dy = (1 - pts[i][1] / 100) * height - py
    var d = dx * dx + dy * dy
    if (d <= bestD) { bestD = d; best = i }
  }
  return best
}

function formatLux(lux) {
  if (!(lux >= 0)) return "–"
  if (lux >= 1000) return (Math.round(lux / 100) / 10) + "k"
  return String(Math.round(lux))
}

if (typeof module !== "undefined") {
  module.exports = {
    DEFAULTS: DEFAULTS, LIGHTS: LIGHTS, parseLight: parseLight, ambientFromLux: ambientFromLux, luxFromAmbient: luxFromAmbient,
    parseSensor: parseSensor, curveAt: curveAt, normalizeCurve: normalizeCurve,
    parseSettings: parseSettings, stepToward: stepToward, percentToRaw: percentToRaw,
    movePoint: movePoint, addPoint: addPoint, removePoint: removePoint,
    hitPoint: hitPoint, formatLux: formatLux
  }
}
