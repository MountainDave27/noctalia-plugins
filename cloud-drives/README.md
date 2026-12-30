# Cloud Drives

I have three cloud drives mounted with rclone and two syncs on a timer. They all run quietly in the background, so quietly that I'd only find out one had stopped when I needed a file from it. This panel tells me sooner.

![Three Cloud Drives panels: a drive that failed, everything connected, and what takes up space on Google Drive](screenshots/overview.webp)

The files in the pictures are made up. You don't need to see my Google Drive. Nobody does.

## When something breaks

![Mega failed to connect, with its log and a Connect button](screenshots/broken.webp)

It moves to the top, shows the last lines of its log and gives you a button to try again.

You also get a notification if a drive stays down for more than a minute and a half, or if a sync fails. Just one, not one every minute. A drive that's nearly full gets one too.

## Where did all the space go?

![Folders on Google Drive, the biggest first](screenshots/space.webp)

The pie icon scans a drive and lists its folders, biggest first. Click one to look inside. If the cloud counts more than your files add up to, it says so, because that's often a full trash. That's how I found out why my smallest drive had 114 MB left.

It only shows you the mess. Deleting is up to you.

## Syncs, on your schedule

![Choosing the times when the Dropbox sync runs](screenshots/times.webp)

You see when each one last finished, whether it went through and when it runs next. The play button runs it now. The clock changes when it runs: every 15 minutes, every few hours, or every day at the times you type.

Your timer file stays as you wrote it. The new times go into a small drop-in file of their own, and **Original times** takes it away again.

## Adding your own

rclone services that are in use show up on their own. For anything else, click the list icon at the top and switch it on. The search goes through all your user services, so you don't have to remember what you called that script two years ago.

![Giving Jellyfin a name and a logo](screenshots/logo.webp)

A new service can get a nicer name and a logo. **Find** looks the brand up on [Simple Icons](https://simpleicons.org), or you can use any picture you have. The well-known clouds bring their own. And if you'd rather not have a row of colourful squares, you can turn logos off.

It doesn't have to be rclone. One of my own two syncs is a plain script, and a restic backup or a Jellyfin server would fit in just as well. You see if it runs, you get its log and a notification when it fails, and you can start it again. If it has a timer, you can change the times too.

Apps like Nextcloud or Dropbox can be on the list too, if systemd starts them when you log in. But then the panel only knows that the app is running. If it's stuck on a conflict or wants you to sign in again, you'll have to hear that from the app itself.

Free space, the pie and the folder button are only for rclone drives. Other mounts, like sshfs or a Samba share, won't show up as drives.

## Making it yours

Colours, fonts and corners come from your Noctalia theme. The gear opens the settings, where you can pick another accent colour, make the rows compact, or hide what you don't need. You can also choose how often it checks and whether the panel hangs from the bar or floats. It speaks English and Slovak.

There's an icon for the bar, which can stay hidden until something goes wrong, and a tile for the Control Center (Settings → Control Center → Shortcuts, **Cloud Drives**).

For a key, **Keyboard shortcut** at the bottom of the list copies a ready line for niri, Umbriel, Hyprland or Sway. On niri, for example:

```kdl
Mod+Shift+C repeat=false { spawn "noctalia" "msg" "panel-toggle" "mountaindave27/cloud-drives:panel"; }
```

## rclone's own GUI

To add a cloud or move files around, rclone has a web GUI of its own (`rclone gui`), so I didn't try to make a second one. The button at the bottom opens it in your browser. It runs only on your computer, behind a password rclone makes up for you.

It can also delete things, and it keeps running after you close the tab. The panel shows it for as long as it runs and gives you a Stop button.

## Getting it

```sh
noctalia msg plugins source add mountaindave27 git https://github.com/MountainDave27/noctalia-plugins
noctalia msg plugins enable mountaindave27/cloud-drives
```

Then add the tile or the bar icon in Noctalia's settings.

## What it needs

Noctalia 5.6 or newer, and drives and syncs that run as systemd user services (`systemctl --user`). If you start rclone by hand, from your compositor's autostart, or as a system service, the plugin won't see it. The GUI button needs an rclone that knows `rclone gui`. I've only tried it all on Noctalia 5.8.0 with rclone 1.76.

## The small print, in normal print

- **It's light.** Once a minute it asks systemd how things are, which takes a few milliseconds. On my laptop it added about 3 MB of memory to Noctalia. Free space is checked once an hour, or every five minutes while the panel is open, one drive at a time.
- **It doesn't touch your files.** Scanning a drive reads names and sizes, not what's inside. The list stays on your computer.
- **It doesn't ask for passwords.** It asks rclone only for the names and types of your remotes.
- **It asks first.** Services start or restart only when you click, and reconnecting a drive wants a second click, because it cuts off open files.
- **It contacts one website itself:** simpleicons.org, and only when you click Find. It gets the name you're looking for. Everything else goes through your own rclone.
- **"Connected" means mounted, not online.** rclone is running and the folder is there. If your internet drops while rclone keeps running, it will still say connected.

## Before you remove it

**Sync times you changed stay changed.** Click **Original times** first. If the plugin is already gone, delete `cloud-drives.conf` from `~/.config/systemd/user/<your timer>.timer.d/` and run `systemctl --user daemon-reload`.

Your list, names and logos are in `~/.local/state/noctalia/plugins/data/mountaindave27/cloud-drives/`.

The logos come from Simple Icons and belong to the companies behind them.
