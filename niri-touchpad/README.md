# Niri Touchpad

A button that turns your touchpad off. And on again, which is the part you'll be glad about.

niri can't switch a touchpad off with a command, but it does reload its config the moment you save it. So the plugin edits the `touchpad` block for you and niri does the rest.

## The button

Add **Touchpad** in Settings → Control Center → Shortcuts.

- Left click opens the panel.
- Right click turns the touchpad off or on.

The tile is lit while the touchpad works.

## The panel

![The Touchpad panel with its switches and the pointer speed slider](screenshots/panel.webp)

| Switch | What it's called in niri |
| --- | --- |
| Touchpad enabled | `off`, only the other way round |
| Disable when a mouse is connected | `disabled-on-external-mouse` |
| Tap to click | `tap` |
| Natural scrolling | `natural-scroll` |
| Disable while typing | `dwt` |
| Middle click with two buttons | `middle-emulation` |
| Left-handed | `left-handed` |

Under the switches is a slider for pointer speed (`accel-speed`). If you get lost in it, Reset takes you back to niri's default.

You can also open the panel without the tile:

```sh
noctalia msg panel-toggle mountaindave27/niri-touchpad:panel
```

## A key for it

If your laptop has no key for the touchpad, or has one that does nothing, give the job to another one. **Keyboard shortcut** at the bottom of the panel copies this line, and you paste it into `binds` in your niri config:

```kdl
binds {
    Mod+F9 { spawn "noctalia" "msg" "plugin" "mountaindave27/niri-touchpad:service" "all" "toggle"; }
}
```

Instead of `toggle` you can also use `enable`, `disable` or `refresh`. The last one just reads the config again and updates the tile.

## Making it yours

Colours, fonts and corners come from your Noctalia theme. The gear in the panel opens the settings: another accent colour from the theme, compact rows, or no background behind the groups. That's also where you choose if the panel hangs from the bar or floats, and where on the screen.

Noctalia panels can't be dragged with the mouse, so the position setting is the way to move it.

## With a mouse plugged in

Say you have "Disable when a mouse is connected" on, the mouse is plugged in, and you want the touchpad anyway. Turn it on with the right click or the key. The plugin puts the mouse rule aside and brings it back the next time you turn the touchpad off.

The tile doesn't notice when you plug a mouse in or pull it out. Nothing runs in the background to check, so it catches up the next time you use it.

## What it does to your config

It's your config, so you should know:

- It only touches the lines it needs inside the `touchpad` block and leaves the rest alone, your comments too. Switching an option off means putting `//` in front of it.
- Before the first change it saves the original as `<file>.orig` in the plugin's data folder and never overwrites it.
- niri checks every change with `niri validate`. For the main config that happens on a temporary copy, `.niri-touchpad-check.kdl`, before your file is touched. If the block lives in an included file, the change is written first and taken back if niri doesn't like it.
- If you save the main config yourself during that check, your version wins and the plugin writes nothing.
- It keeps one small note of its own in the data folder, `mouse-rule-suspended`, so it remembers that the mouse rule is on a break.
- It never goes online, and the only program it runs is `niri`.

It looks for the config where niri does: `$NIRI_CONFIG`, then `$XDG_CONFIG_HOME/niri/config.kdl`, then `~/.config/niri/config.kdl`. It follows includes one level deep.

## What it can't do

It needs a `touchpad` block inside `input`, with the braces on separate lines. niri's default config has one. If yours doesn't, this is enough:

```kdl
input {
    touchpad {
    }
}
```

The whole block on one line, or several options on one line, is too much for it. It tells you so and changes nothing.

It also guesses whether a mouse is connected from what the system reports, and some keyboards and USB receivers claim to be mice. This only plays a part when "Disable when a mouse is connected" is on. If the guess is wrong, the tile and the top of the panel show the wrong state, and the right click or the key may do the opposite of what you expect. The first switch in the panel doesn't guess.
