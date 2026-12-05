---
title: "What starts with your Mac: login items and launch agents"
description: "Login items, launch agents and launch daemons start with your Mac, and some stay behind after you delete their app. Where they live, how to spot leftovers, and how to turn them off safely."
metaDescription: "Login items, launch agents and launch daemons on a Mac: where they live, how to spot ones left by deleted apps, and how to turn them off safely."
cover: /guides/startup.svg
order: 16
audience: developers
readingMinutes: 5
tldr:
  - "System Settings › General › Login Items shows apps that open at login and apps allowed in the background."
  - "Launch agents are small files in `~/Library/LaunchAgents`, `/Library/LaunchAgents` and `/Library/LaunchDaemons`. Deleting an app often leaves them behind."
  - "Stop an agent with `launchctl bootout` before you remove its file. The ones in `/Library` need an administrator."
updated: 2026-12-05
---

Two kinds of things start with your Mac: login items you can see in **System Settings › General › Login Items**, and launch agents and daemons, small files in three Library folders that tell macOS to run a program. Deleted apps often leave launch agents behind. They waste a little memory, or keep trying to run a program that's gone.

A Mac that's been in use for a few years usually has a handful of these from apps you no longer use: updaters, license checkers, menu bar helpers and sync tools.

## Login Items in System Settings

Open **System Settings › General › Login Items** (on macOS 15 and later, **Login Items & Extensions**). There are two lists:

- **Open at Login:** apps that open when you log in. Remove one with the **–** button.
- **Allow in the Background:** apps and helpers allowed to run in the background. Turn one off with its switch.

This is the safe place to start. Turning something off here is easy to undo, and macOS tells you when an app adds a new background item.

## Launch agents and daemons

Behind the scenes, many background items are **launchd** jobs: property list (`.plist`) files that say what program to run and when.

| Folder | Runs as | Who can change it |
|---|---|---|
| `~/Library/LaunchAgents` | You, after you log in | You |
| `/Library/LaunchAgents` | Every user, after they log in | An administrator |
| `/Library/LaunchDaemons` | root, from startup, without anyone logged in | An administrator |

There's also `/System/Library`, which belongs to macOS. Leave it alone. System Integrity Protection won't let you change it anyway.

To see what's there:

```sh
ls ~/Library/LaunchAgents /Library/LaunchAgents /Library/LaunchDaemons
```

To see which of your own agents are loaded right now:

```sh
launchctl list | grep -v com.apple
```

Homebrew services, like a database you started with `brew services start`, live in `~/Library/LaunchAgents` too, named `homebrew.mxcl.<name>.plist`. Manage those with `brew services list` and `brew services stop <name>`.

## Spot the leftovers

A file name like `com.example.updater.plist` usually names the vendor. To see which program a file runs:

```sh
plutil -p ~/Library/LaunchAgents/com.example.updater.plist
```

Look at `Program` or the first item of `ProgramArguments`. If that path points into an app you deleted, like `/Applications/Example.app/...`, and the app isn't there any more, the agent is a leftover.

Be careful with the name alone. Vendors reuse one helper for several apps, and an agent from a company you don't recognise may belong to a printer driver or a VPN you still use.

## Turn one off safely

Stop the job first, then move its file to the Trash. If you only delete the file, the job keeps running until you log out, or until you restart for a daemon.

For one of your own agents:

```sh
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.example.updater.plist
```

For an agent in `/Library/LaunchAgents`, it runs in your login session, so stop it the same way:

```sh
launchctl bootout gui/$(id -u) /Library/LaunchAgents/com.example.helper.plist
```

For a daemon in `/Library/LaunchDaemons`, you need an administrator password, because it runs for the whole system:

```sh
sudo launchctl bootout system /Library/LaunchDaemons/com.example.helper.plist
```

Files in `/Library` also need your password to move to the Trash.

Then drag the file to the Trash. Before doing this for an app you still use, check its own settings for an option to stop opening at login. That's the cleaner way.

## How Furl does it

**Startup Items** lists every launch agent and daemon in the three folders, with the app it belongs to and whether it's running. It never reads `/System`.

- **Leftovers first.** An item counts as a leftover only when the program it runs is gone **and** no installed app matches it. Leftovers are marked Safe; items whose app is still installed are marked Check first.
- **Only your own agents.** Turn Off works only for items in `~/Library/LaunchAgents`. Items in `/Library` show a lock and **Needs admin**, and Apple's own items are never changed.
- **Turn Off with Undo.** Turn Off stops the agent with `launchctl bootout`, then moves its file to the Trash, never a permanent delete. Undo puts the file back and starts it again if it was running.
- **Checked right before.** If the file changed since Furl read it, nothing is moved. Furl doesn't follow shortcuts, and treats every file as untrusted.

Apps you allowed in System Settings start with your Mac too. macOS keeps that list to itself, so Furl links you to **Login Items** to turn those off there.

When you remove an app, take its leftovers with it. See [Uninstall Mac apps completely](/guides/uninstall-mac-apps-completely/). For servers that run only while you work, see [Stop dev servers your AI agents left running](/guides/stop-leftover-dev-servers/).
