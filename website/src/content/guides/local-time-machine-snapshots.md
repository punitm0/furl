---
title: "Local Time Machine snapshots: what they are and how to thin them"
description: "Time Machine keeps snapshots on your Mac between backups, and they can hold space you thought you freed. How to see them, why macOS removes them on its own, and when thinning them makes sense."
metaDescription: "What local Time Machine snapshots are, how to list them with tmutil, why macOS removes them on its own, and when it's worth thinning them yourself."
cover: /guides/snapshots.svg
order: 3
audience: everyone
readingMinutes: 5
tldr:
  - "Local snapshots let Time Machine restore files between backups. They're kept for about 24 hours."
  - "`tmutil listlocalsnapshots /` lists them. They count as purgeable, so macOS removes them when it needs room."
  - "Thin them only when you need the space right now, for example when an installer checks free space instead of available space."
updated: 2026-12-05
---

Local Time Machine snapshots are copies of your disk's state that macOS keeps on your Mac between backups. They're kept for about a day, and macOS removes them on its own when it needs room. Thin them only when you need the space this minute.

They're one reason the space you freed doesn't always come back right away, and one reason System Data looks bigger than it should.

## Why they exist

When Time Machine is set to back up automatically, macOS takes a snapshot of your disk about every hour and keeps it for 24 hours. It also keeps one snapshot of your last successful backup until the space is needed. That way you can restore a file you changed this morning even if your backup disk isn't plugged in. macOS updates also make a snapshot before they install.

A snapshot is cheap to make. It doesn't copy anything at first. It just holds on to the blocks that existed at that moment. The cost shows up later: every file you change or delete afterwards keeps its old version on disk until the snapshot goes away.

So if you delete a 20 GB folder, the space may not come back until the snapshots that still hold it expire.

## See them

```sh
tmutil listlocalsnapshots /
```

Each line is one snapshot, named with its date and time, like `com.apple.TimeMachine.2026-12-05-101530.local`. If the list is empty, snapshots aren't what's using your space.

In Finder, select your disk and press ⌘I. The gap between **Available** and the free space other tools report is **purgeable** space, and local snapshots are part of it.

## macOS removes them on its own

Snapshots count as purgeable space. When space is needed, macOS deletes snapshots without asking. They also expire after 24 hours anyway.

That's why, most of the time, the right move is to do nothing. Your backups on the external disk are separate and aren't affected either way.

## When thinning makes sense

- **A tool refuses to start.** Some third-party installers and tools check *free* space, not *available* space, so they don't see the room snapshots would give back.
- **You just deleted something big** and need the space now, not tomorrow.
- **You're about to copy a large file** and the disk is close to full.

To ask macOS to free as much as it can from local snapshots:

```sh
tmutil thinlocalsnapshots / 999999999999 4
```

The first number is how many bytes you'd like back, here "as much as possible". The `4` is the highest urgency. macOS still decides which snapshots to remove.

To delete one specific snapshot, use the date from its name:

```sh
sudo tmutil deletelocalsnapshots 2026-12-05-101530
```

This can't be undone. Your backup disk isn't affected.

Apple's own way to clear them all: turn off **Back Up Automatically** in Time Machine settings, wait a few minutes, then turn it back on. Don't use `diskutil apfs deleteSnapshot` on snapshots you didn't make: some belong to macOS updates or backup apps.

## Other apps make snapshots too

Some backup tools make their own APFS snapshots. They don't show up in Time Machine's settings, and they stay until the app removes them. If space never comes back, check your backup app's settings.

## How Furl shows it

In Furl 1.5 and later, click **macOS & system** on the storage bar in the Overview, then **See what's in System Data**. The **System Data, explained** sheet lists what macOS lumps together, including how many local Time Machine snapshots you have right now.

**Thin snapshots** runs `tmutil thinlocalsnapshots` for you. It asks first, lists the snapshots again right before it acts, and does nothing if there are none left. macOS still picks which ones go, so Furl tells you if it kept them all. It can't be undone, but your backups on the Time Machine disk aren't touched. It needs no administrator password.

For the rest of that grey slice, see [What is System Data on a Mac?](/guides/what-is-system-data-on-mac/)
