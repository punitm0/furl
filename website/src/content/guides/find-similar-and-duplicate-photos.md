---
title: "Find similar and duplicate photos safely"
description: "Exact copies, near-identical shots, bursts and piles of old screenshots. How to tell them apart, why you should never delete inside the Photos library from Finder, and how to keep the best shot."
metaDescription: "Find exact duplicate photos, near-identical shots, bursts and old screenshots on a Mac, keep the best one, and leave the Photos library to the Photos app."
cover: /guides/photos.svg
order: 5
audience: everyone
readingMinutes: 5
tldr:
  - "Exact duplicates are the same bytes. Similar photos are different files of nearly the same picture, so someone has to pick which to keep."
  - "Never delete files inside the Photos library from Finder. Use the Duplicates album in Photos instead."
  - "Old screenshots on the Desktop are often the easiest space to get back."
updated: 2026-12-05
---

For photos in the Photos app, use its **Duplicates** album, under Utilities in the sidebar. For photos in ordinary folders, sort exact copies from near-identical shots, keep the sharpest, largest one of each group, and move the rest to the Trash. Never delete files inside the Photos library from Finder.

Photos pile up in more places than the Photos app: AirDrop and downloads, exports for a project, phone backups copied over "just in case", and screenshots on the Desktop. Some are copies. Many more are almost-copies.

## Two kinds of duplicate

**Exact duplicates** are byte-for-byte the same file, often with different names: `IMG_2041.HEIC` and `IMG_2041 copy.HEIC`. Keeping one loses nothing. To check two files are really identical:

```sh
shasum -a 256 photo1.heic photo2.heic
```

Matching hashes mean identical files. A matching name or size alone doesn't.

**Similar photos** are different files of nearly the same picture:

- **Bursts:** several shots taken seconds apart.
- **Re-saves and resizes:** the same photo exported as JPEG, shrunk for email, or converted from HEIC.
- **Edits and crops:** the original plus an edited version.

These aren't copies. One may be sharper, or have the edit you wanted, so someone has to choose which to keep.

One more thing about copies on a Mac: when you duplicate a file in Finder, APFS often makes a **clone** that shares its data with the original. Removing a clone frees almost nothing, so a duplicate finder that counts it at full size will promise more space than you get back.

## Leave the Photos library to Photos

Your Photos library is one file in Finder, `Photos Library.photoslibrary`, but it's really a folder with a database inside. Deleting or moving files inside it from Finder, or with any other tool, can damage the library, and Photos may lose track of albums, edits and faces.

For photos in the library, Photos has its own tool. Open **Photos**, find **Duplicates** under **Utilities** in the sidebar, and click **Merge** on each set. Photos keeps the best-quality version, combines the details from the others, and moves the rest to **Recently Deleted**, where they stay for 30 days.

## Pick the keeper

When you sort through similar shots yourself, keep the one with:

1. **The most pixels.** A resized copy is always the worse one.
2. **The sharpest focus.** In a burst, zoom in on faces or text.
3. **Your edits,** if you made any you want.

Delete the rest. If you're unsure about a group, keep it. A few megabytes isn't worth losing the one shot that mattered.

## Old screenshots

macOS saves screenshots to the Desktop by default, named like `Screenshot 2026-08-04 at 10.12.33.png`. Most are useful for a day and then forgotten. Sort the Desktop by date and move old ones to the Trash. To save them somewhere tidier, press ⇧⌘5, click **Options** and pick a folder.

## How Furl does it

**Duplicates** has two tabs.

**Identical files** compares each file's full contents, so names don't matter. It knows about hard links and clones, so a copy that shares its space isn't counted as space you'd get back. Furl never removes the last copy: if you tick them all, it keeps the oldest.

**Similar photos** finds near-identical photos, bursts and old screenshots in your Desktop, Documents, Downloads and Pictures folders, plus any folder you add.

- **Compared on your Mac.** It reads each image's size and date, then uses Apple's Vision framework to compare likely pairs. No photo leaves your Mac.
- **The keeper is never ticked.** In each group Furl picks one to keep: the most pixels, then the sharpest, then the newest. The keeper can't be selected, and if it changes or disappears before you remove the others, that whole group is left alone.
- **Only very close copies start ticked.** Re-saves and resizes start ticked. Crops, edits and shots a moment apart are marked Review, so you decide.
- **Screenshots are kept apart.** Ones older than 30 days are listed on their own and never ticked for you.
- **Your Photos library is skipped.** Furl never opens it, and says so. Code projects are skipped too, since their images are assets other files need.

Removed photos go to the Trash unless you've switched Furl to delete permanently, and anything that went to the Trash can be put back from History.

If your photos live in iCloud, see [Make iCloud Drive files online-only](/guides/make-icloud-drive-files-online-only/). To make the photos you keep smaller, see [Shrink photos, videos and PDFs safely](/guides/shrink-photos-and-videos-safely/).
