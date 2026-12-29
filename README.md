# Noctalia plugins

![Panels of both plugins side by side: touchpad settings, cloud drives and what takes up space](assets/hero.webp)

Things I missed on my laptop and then made for [Noctalia](https://github.com/noctalia-dev/noctalia). There are two now, so the plural is finally true.

## Niri Touchpad

![Niri Touchpad](niri-touchpad/thumbnail.webp)

On Christmas Day I was setting up a fresh Solus with niri and went looking for the key that turns the touchpad off. My laptop doesn't seem to have one, and niri has no command for it either. All I wanted was a button, so here is a button. It came with a few switches and a slider.

[How it works and what it does to your config](niri-touchpad/README.md)

## Cloud Drives

![Cloud Drives](cloud-drives/thumbnail.webp)

My cloud drives and syncs run in the background and never say a word, not even when they stop. Now I can see which ones work, what's eating the space and when the next sync runs. When one breaks, I get a notification and a button instead of a surprise.

[More pictures and what it does to your computer](cloud-drives/README.md)

## Getting it

Niri Touchpad needs niri and Noctalia 5.4 or newer. Cloud Drives needs Noctalia 5.6 or newer and systemd. I've only tried them on Noctalia 5.8.0 and niri 26.04.

```sh
noctalia msg plugins source add mountaindave27 git https://github.com/MountainDave27/noctalia-plugins
noctalia msg plugins enable mountaindave27/niri-touchpad
noctalia msg plugins enable mountaindave27/cloud-drives
```

Enable just the one you want. Then go to Settings → Control Center → Shortcuts and add **Touchpad** or **Cloud Drives**.

Changed your mind? No hard feelings:

```sh
noctalia msg plugins disable mountaindave27/niri-touchpad
noctalia msg plugins disable mountaindave27/cloud-drives
noctalia msg plugins source remove mountaindave27
```

## Something broke?

[Open an issue](https://github.com/MountainDave27/noctalia-plugins/issues) and tell me your niri version, your Noctalia version and, for the touchpad, what the `touchpad` part of your niri config looks like. I have one laptop with one touchpad, so yours will know things mine doesn't.

I made these together with Claude and use them on my own laptop. The code is readable, so have a look before you let it near your config or your drives. I would.

MIT licence, do what you like with it.
