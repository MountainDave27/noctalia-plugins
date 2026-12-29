# Noctalia plugins

Things I missed on my laptop and then made for [Noctalia](https://github.com/noctalia-dev/noctalia). There is exactly one so far, so the plural is optimism.

## Niri Touchpad

![Niri Touchpad](niri-touchpad/thumbnail.webp)

On Christmas Day I was setting up a fresh Solus with niri. Almost everything worked. The key that locks the touchpad did nothing at all, and niri has no command for it either. All I wanted was a button, so here is a button. It came with a few switches and a slider.

[How it works and what it does to your config](niri-touchpad/README.md)

## Getting it

You need Noctalia 5 and niri. I use it on Noctalia 5.8.0 and niri 26.04, older versions I haven't tried.

```sh
noctalia msg plugins source add mountaindave27 git https://github.com/MountainDave27/noctalia-plugins
noctalia msg plugins enable mountaindave27/niri-touchpad
```

Then go to Settings → Control Center → Shortcuts and add **Touchpad**.

Changed your mind? No hard feelings:

```sh
noctalia msg plugins disable mountaindave27/niri-touchpad
noctalia msg plugins source remove mountaindave27
```

## Something broke?

[Open an issue](https://github.com/MountainDave27/noctalia-plugins/issues) and tell me your niri version, your Noctalia version and what the `touchpad` part of your niri config looks like. I have one laptop with one touchpad, so yours will know things mine doesn't.

I made this together with Claude, and I use it every day. The code is short and readable, so have a look before you let it near your config. I would.

MIT licence, do what you like with it.
