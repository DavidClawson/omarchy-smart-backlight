# Smart Backlight

An [Omarchy](https://omarchy.org) shell plugin that sets your keyboard backlight and screen brightness from the laptop's ambient light sensor, each on a curve you can drag, and fades the keyboard out when you stop typing.

![The Smart Backlight panel](docs/panel.png)

- **Keyboard and screen, linked.** Both follow the same smoothed reading of the room, so they change together.
- **A curve for each, that you can drag.** The keyboard's default is a bell: dim in pitch dark (your eyes have adjusted), brightest in a dim room, and off once room light is enough to read the keys. The screen's rises with the room, from its lowest lit level in the dark to full in daylight. The panel shows the other light's curve dashed behind the one you're editing.
- **A mode for each.** Keyboard: Auto, On or Off. Screen: Auto, On or Manual (left to your brightness keys). In Auto the screen never goes below its lowest lit level.
- **The keyboard fades out when you're idle**, after a set time without keyboard or touchpad input, and comes straight back when you touch a key.
- **Respects your keys.** If you change either light yourself while it's in Auto, including all the way to dark, your level is kept until the laptop next wakes from sleep, or until you press Resume auto in the panel.

Click the sun icon in the bar to open the panel. Right-click it to cycle the keyboard's mode.

## Install

```sh
omarchy plugin add https://github.com/DavidClawson/omarchy-smart-backlight --enable
```

The sun icon appears on the right of the bar.

## Requirements

- An ambient light sensor that Linux exposes through IIO (`/sys/bus/iio/devices/*/in_illuminance_input`), or the Apple SMC sensor on older MacBooks
- A keyboard backlight in `/sys/class/leds/*kbd_backlight*`, a built-in screen backlight in `/sys/class/backlight/`, or both
- `brightnessctl`, which Omarchy ships. It sets the backlight through logind, so no root access or udev rules are needed.

To check your laptop:

```sh
cat /sys/bus/iio/devices/*/in_illuminance_input   # a number that changes when you cover the sensor
ls /sys/class/leds/ | grep kbd_backlight
ls /sys/class/backlight/
```

Tested on a MacBook Air (MacBookAir6,1) with the `acpi-als` sensor, `smc::kbd_backlight` and `acpi_video0`. If it works, or doesn't, on your machine, please open an issue with the model.

If there's no sensor, or neither backlight is found, the plugin logs a warning and does nothing. The screen is the backlight Omarchy uses for the built-in display (`omarchy-hw-display`); external monitors are left alone.

## Settings

The panel writes to `~/.local/state/smartbacklight/settings.json`, and the plugin picks up edits to that file immediately.

| Key | Default | Meaning |
|---|---|---|
| `keyboard.mode` | `"auto"` | `"auto"`, `"on"` or `"off"` |
| `keyboard.onLevel` | `50` | Keyboard level (%) in On mode |
| `keyboard.curve` | bell | `[room, level]` points, both 0–100 |
| `screen.mode` | `"auto"` | `"auto"`, `"on"` or `"off"` (shown as Manual: the plugin leaves the screen alone) |
| `screen.onLevel` | `70` | Screen level (%) in On mode |
| `screen.curve` | rising | `[room, level]` points, both 0–100 |
| `idleSeconds` | `30` | Keyboard fades out after this long without input; `0` = never |
| `rampSeconds` | `1.5` | How long a full 0–100% fade takes |
| `smoothing` | `0.25` | Weight of each new sensor reading (lower is steadier) |

Room light is on a log scale of lux: 7 ≈ 1 lux, 19 ≈ 5, 35 ≈ 25, 46 ≈ 67 (a lit room), 62 ≈ 300, 100 = 10,000 (daylight).

## Commands

Other plugins and scripts can talk to Smart Backlight with `omarchy-shell`:

| Command | What it does |
|---|---|
| `omarchy-shell smartbacklight dimScreen 20` | Fades the screen to at most 20%, whatever the mode. Isn't taken as your own change. |
| `omarchy-shell smartbacklight undimScreen` | Lifts that cap and fades back to where the screen was, or to the Auto level. |
| `omarchy-shell smartbacklight resume screen` | Ends a manual hold (`keyboard` or `screen`) and goes back to Auto. |
| `omarchy-shell smartbacklight status` | Prints each light's level, whether it's held and any cap, as JSON. |

A screensaver can call `dimScreen` when it shows and `undimScreen` when it hides.

## Notes

- Idle detection counts any input, including the touchpad. Telling typing apart from other input would need access to raw input devices.
- When the screen locks, Omarchy turns the keyboard light off. Smart Backlight takes over again when you're back.
- Screens with few brightness levels (15 on older MacBooks) step rather than glide; a fade of about 2 seconds hides it well.
- Dimming the screen when you're idle is left to Omarchy's screensaver and lock, or to a screensaver that uses `dimScreen`.

## Development

The logic that doesn't touch the screen or hardware (light scale, curve, curve editing, settings parsing) is in `Model.js`, with tests:

```sh
node tests/model.test.js
```

Set `SMARTBACKLIGHT_DEBUG=1` in the shell's environment for detailed logs (`journalctl --user -f | grep smartbacklight`).

After changing the bar widget's QML, restart the shell (`omarchy restart shell`) to load it. The shell keeps the old widget code cached when a plugin reloads. Changes to the service and the settings apply on their own.

## License

MIT
