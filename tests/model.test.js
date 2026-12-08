const assert = require("assert")
const M = require("../Model.js")
// scale
assert.strictEqual(M.ambientFromLux(0), 0)
assert.ok(Math.abs(M.ambientFromLux(10000) - 100) < 1e-9)
assert.ok(Math.abs(M.luxFromAmbient(M.ambientFromLux(67)) - 67) < 1e-6)
// sensor parsing
assert.strictEqual(M.parseSensor("(9,0)"), 9)
assert.strictEqual(M.parseSensor("67\n"), 67)
assert.ok(isNaN(M.parseSensor("garbage")))
// curve
const c = M.DEFAULTS.keyboard.curve
assert.strictEqual(M.curveAt(c, 0), 20)          // pitch dark -> dim
assert.strictEqual(M.curveAt(c, 46), 0)          // lit room -> off
assert.strictEqual(M.curveAt(c, 27), 60)         // dim room -> peak
assert.strictEqual(M.curveAt(c, 32), 45)         // interpolated
assert.strictEqual(M.curveAt([[50, 10], [0, 90]], 25), 50) // unsorted input
// settings
const s = M.parseSettings('{"keyboard":{"mode":"bogus","curve":[[1]]},"idleSeconds":-5}')
assert.strictEqual(s.keyboard.mode, "auto"); assert.strictEqual(s.idleSeconds, 0); assert.strictEqual(s.keyboard.curve.length, 6)
assert.strictEqual(M.parseSettings("not json").screen.mode, "auto")
assert.deepStrictEqual(M.parseSettings("{}").screen.curve, M.DEFAULTS.screen.curve)
// 0.1 settings migrate into keyboard
const old = M.parseSettings('{"mode":"on","onLevel":33,"curve":[[0,5],[100,9]],"idleSeconds":10}')
assert.strictEqual(old.keyboard.mode, "on"); assert.strictEqual(old.keyboard.onLevel, 33)
assert.deepStrictEqual(old.keyboard.curve, [[0, 5], [100, 9]]); assert.strictEqual(old.screen.mode, "auto")
// ramp
assert.strictEqual(M.stepToward(0, 50, 10), 10); assert.strictEqual(M.stepToward(45, 50, 10), 50)
assert.strictEqual(M.percentToRaw(100, 255), 255); assert.strictEqual(M.percentToRaw(-3, 255), 0)
assert.strictEqual(M.percentToRaw(1, 15, 1), 1)   // screen never reaches raw 0
assert.strictEqual(M.percentToRaw(0, 15), 0)
console.log("all model tests pass")
// editing
const bell = M.DEFAULTS.keyboard.curve
let e = M.movePoint(bell, 0, 30, 35)
assert.deepStrictEqual(e[0], [0, 35])                       // endpoint x pinned
e = M.movePoint(bell, 2, 99, 70)
assert.deepStrictEqual(e[2], [36, 70])                      // clamped below next point (37)
assert.strictEqual(M.addPoint(bell, 50, 10).length, 7)
assert.strictEqual(M.addPoint(bell, 27, 10).length, 6)      // duplicate x ignored
assert.strictEqual(M.removePoint(bell, 0).length, 6)        // endpoint kept
assert.strictEqual(M.removePoint(bell, 2).length, 5)
assert.strictEqual(M.hitPoint(bell, 0, 80, 100, 100, 6), 0) // (0,20) at px (0,80)
assert.strictEqual(M.hitPoint(bell, 50, 50, 100, 100, 6), -1)
assert.strictEqual(M.formatLux(67.4), "67"); assert.strictEqual(M.formatLux(1530), "1.5k")
console.log("editing tests pass")
