# Niri Touchpad

A button that turns your touchpad off. And on again, which is the part you'll be glad about.

My laptop doesn't seem to have a key for it, and niri has no command for it either. But niri reloads its config the moment you save it. So the plugin edits the `touchpad` block for you and niri does the rest.

![The Touchpad panel with its switches and the pointer speed slider](screenshots/panel.webp)

## The button

It's a tile for the Control Center (Settings → Control Center → Shortcuts, **Touchpad**). Right click turns the touchpad off or on, left click opens the panel. The tile is lit while the touchpad works.

## The rest of the switches

The plugin was already in that part of the config, so it got a few more switches: tap to click, natural scrolling, what happens while you type or when a mouse is connected, left-handed buttons and pointer speed. If you get lost with the speed, Reset takes you back to niri's default.

<details>
<summary>What each switch is called in niri</summary>

| Switch | In your config |
| --- | --- |
| Touchpad enabled | `off`, only the other way round |
| Disable when a mouse is connected | `disabled-on-external-mouse` |
| Disable while typing | `dwt` |
| Tap to click | `tap` |
| Natural scrolling | `natural-scroll` |
| Middle click with two buttons | `middle-emulation` |
| Left-handed | `left-handed` |
| Speed | `accel-speed` |

</details>

## A key for it

Set one up before you turn the touchpad off with no mouse around. **Keyboard shortcut** at the bottom of the panel copies a ready line for the `binds` part of your niri config. For example:

```kdl
Mod+F9 repeat=false { spawn "noctalia" "msg" "plugin" "mountaindave27/niri-touchpad:service" "all" "toggle"; }
```

Too late, and the touchpad is already off? This in a terminal brings it back:

```sh
noctalia msg plugin mountaindave27/niri-touchpad:service all enable
```

## With a mouse plugged in

Say the touchpad turns itself off when a mouse is connected, the mouse is in, and you want the touchpad anyway. Right click the tile or press the key. The plugin puts the mouse rule aside and brings it back the next time you turn the touchpad off.

The tile doesn't notice when you plug a mouse in or pull it out. It catches up the next time you use it.

## Making it yours

Colours, fonts and corners come from your Noctalia theme. The gear opens the settings, where you can pick another accent colour, make the rows compact, or drop the background behind the groups. You can also choose whether the panel hangs from the bar or floats.

## Getting it

```sh
noctalia msg plugins source add mountaindave27 git https://github.com/MountainDave27/noctalia-plugins
noctalia msg plugins enable mountaindave27/niri-touchpad
```

It needs niri and Noctalia 5.4 or newer. I've only tried it on Noctalia 5.8.0 with niri 26.04, on one laptop.

Your niri config also needs a `touchpad` block inside `input`, with the braces on separate lines. niri's default config has one. If yours doesn't, this is enough:

```kdl
input {
    touchpad {
    }
}
```

A block squeezed onto one line is too much for it. It tells you so and changes nothing.

## What it does to your config

It's your config, so this part is the longest.

- **It keeps the original.** Before the first change to a file it saves a copy as `<file>.orig` in `~/.local/state/noctalia/plugins/data/mountaindave27/niri-touchpad/` and never overwrites it.
- **It changes only the lines it needs,** and only inside the `touchpad` block. Your comments stay. Switching an option off means putting `//` in front of it.
- **niri has the last word.** Every change goes through `niri validate`, on a temporary copy, before your main config is touched. If the block lives in an included file, the change is written first and taken back if niri doesn't like it.
- **You win.** If you save the main config yourself during that check, the plugin writes nothing.
- **It does nothing until you click.** It doesn't check anything in the background, never goes online, and the only program it runs is `niri`.
- **It can mistake a keyboard for a mouse.** Some keyboards and USB receivers claim to be mice. This matters only with "Disable when a mouse is connected" on: the tile may then show the wrong state, and the right click or the key may do the opposite. The first switch in the panel doesn't guess.

It looks for the config where niri does: `$NIRI_CONFIG`, then `$XDG_CONFIG_HOME/niri/config.kdl`, then `~/.config/niri/config.kdl`. It follows includes one level deep.

## Before you remove it

**Turn the touchpad on first.** Your config stays the way you left it, so a touchpad that was off stays off. If the plugin is already gone, delete the `off` line from the `touchpad` block, or put `//` in front of it.
