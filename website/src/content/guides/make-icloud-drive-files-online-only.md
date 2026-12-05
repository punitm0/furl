---
title: "Make iCloud Drive files online-only"
description: "Files in iCloud Drive can live only in the cloud and download when you open them. How to free space that way without deleting anything, and how it differs from Optimize Mac Storage."
metaDescription: "Free space by making iCloud Drive files online-only. How Remove Download works, how it differs from Optimize Mac Storage, and what happens with shared files."
cover: /guides/icloud.svg
order: 4
audience: everyone
readingMinutes: 5
tldr:
  - "In Finder, right-click a file or folder in iCloud Drive and choose Remove Download. It stays in iCloud and downloads again when you open it."
  - "Remove Download frees space on this Mac only. Move to Trash deletes the file from iCloud and every device."
  - "Optimize Mac Storage does the same thing automatically, but macOS picks the files and only when space runs low."
updated: 2026-12-05
---

To free space without deleting anything, make iCloud Drive files online-only. In Finder, right-click a file or folder in iCloud Drive and choose **Remove Download**. The file stays in iCloud, keeps its place in the folder, and downloads again when you open it.

If you sync your Desktop and Documents with iCloud, a lot of your files live in iCloud Drive without you thinking about it. By default most of them are also stored on your Mac, which is why iCloud can quietly take tens of gigabytes of local space.

## Downloaded vs online-only

Every file in iCloud Drive is in one of two states:

- **Downloaded.** There's a full copy on your Mac and one in iCloud. It opens instantly, even offline, and it uses space on your disk.
- **Online-only.** Only iCloud has the file. Finder still lists it, with a small cloud icon next to the name. It uses almost no space on your Mac, and opening it downloads it first.

Turn on the **iCloud Status** column in Finder (View › Show View Options, in list view) to see which is which at a glance.

## Remove Download

Right-click any file or folder in iCloud Drive and choose **Remove Download**. That's all. macOS removes the local copy and leaves the file in iCloud. On macOS 15 and later you can also choose **Keep Downloaded** for files you always want on hand.

Remove Download is not the same as deleting:

- **Remove Download** frees space on this Mac only. The file stays in iCloud and on your other devices.
- **Move to Trash** deletes the file from iCloud, and from every device signed in to your account. You can get it back from iCloud.com for about 30 days.

Only remove downloads of files that have finished uploading. A file still uploading shows a progress indicator; wait for it to finish.

## Optimize Mac Storage

In **System Settings**, click your name, then **iCloud**, and look for **Optimize Mac Storage**. With it on, macOS keeps everything downloaded while there's room, then removes downloads of files you haven't opened in a while when space runs low.

The difference:

| | Remove Download | Optimize Mac Storage |
|---|---|---|
| Who picks the files | You | macOS |
| When it happens | Right away | Only when space runs low |
| Works on | Any file or folder you choose | Files macOS thinks you won't miss |

Optimize Mac Storage is a good default. Remove Download is for when you need the space now, or want a big folder of old projects or videos out of the way.

## Shared files and folders

Removing the download of a shared file only affects your Mac. Everyone else keeps their copy and can keep editing. When you next open it, you download the latest version. For files people work on together every day, removing the download saves little, since you'll soon download it again.

## What to keep downloaded

- Anything you need offline, like on a flight.
- Files an app opens in the background, such as a music library or a project folder your editor watches.
- Files you open every day. They'll only download again.

## How Furl does it

**Cloud Cleanup** lists files in iCloud Drive that are downloaded and fully uploaded, grouped by top folder, largest first. Making them online-only frees the space and deletes nothing.

- **Only files the cloud has confirmed.** A file still uploading, in conflict, excluded from sync, or with a newer version in the cloud isn't offered.
- **Recent files are never picked for you.** Files you opened or changed in the last 30 days are never selected for you, and neither are shared files. You can still choose them yourself under **All downloaded files**.
- **Checked again right before.** Furl re-checks each file is still uploaded and unchanged just before it frees it. Anything that changed is left alone.
- **Download Again.** After a run, Download Again starts downloading those files back, from the message or from History.
- **App data is left alone.** Furl looks at iCloud Drive and the Documents folders of Apple's document apps, like Pages and Keynote. Other apps' iCloud folders often hold backups or app data, so they're never offered.

Cloud Cleanup also lists other cloud folders in `~/Library/CloudStorage`, like Dropbox, Google Drive and OneDrive. If one doesn't tell macOS which files are uploaded, Furl only shows how much it uses and leaves it alone.

For other places space hides, see [Where did my Mac's disk space go?](/guides/where-did-my-disk-space-go/) To slim down a photo library itself, see [Find similar and duplicate photos safely](/guides/find-similar-and-duplicate-photos/).
