/*
 * /changelog entries, newest first (ChangelogPage board).
 * Each release has a title, a one-sentence lead and only the groups that have items,
 * always in the order New, Improved, Fixed. The page id of an entry is its version (/changelog#1.0.0, matching the app's release tag without the "v").
 */

export const V1_0_DATE = "19 November 2026";

export type ChangeItem = {
  /** Bold lead-in naming the feature, without the trailing full stop. Optional. */
  lead?: string;
  text: string;
};

export type Release = {
  version: string;
  date: string;
  title: string;
  lead: string;
  /** Shown in the Download row of the latest release only. */
  meta?: string;
  new?: ChangeItem[];
  improved?: ChangeItem[];
  fixed?: ChangeItem[];
  /** Optional note under the groups, e.g. a known issue. Rendered by the page. */
  knownIssue?: boolean;
};

export const releases: Release[] = [
  {
    version: "1.5.0",
    date: "5 December 2026",
    title: "Know your Mac",
    lead: "System Data explained, cloud files you can leave in the cloud, and a look at what starts with your Mac.",
    meta: "macOS 14 or later · Apple silicon and Intel · 15 MB",
    new: [
      { lead: "System Data", text: "Click macOS & system on the storage bar to see what's inside it: local Time Machine snapshots, app data, caches, swap and purgeable space, each with what it is and whether you can clear it. Old local snapshots can be thinned in one step." },
      { lead: "Cloud Cleanup", text: "Files already safe in iCloud Drive can become online-only, so they stop taking space on your Mac. Nothing is deleted, and they download again when you open them." },
      { lead: "Similar photos", text: "Duplicates also finds near-identical photos and old screenshots. Furl suggests the best shot to keep and never ticks it." },
      { lead: "Startup Items", text: "See everything that starts with your Mac, which app it belongs to, and which ones belong to apps you've already removed. Turn off your own with Undo." },
      { lead: "Security", text: "A short checklist of the protections built into macOS, such as FileVault, Gatekeeper and the firewall. Furl only reads them and links to System Settings." },
      { lead: "Command bar", text: "Press ⌘K to jump to any section or action from the keyboard." },
    ],
    improved: [
      { lead: "Signed by Apple", text: "Furl is now signed with a Developer ID and notarized by Apple, so it opens without the Open Anyway step. Because the signature changed, macOS may ask you to turn on Full Disk Access for Furl once more." },
    ],
  },
  {
    version: "1.4.0",
    date: "21 November 2026",
    title: "First ten minutes",
    lead: "Installing, the first scan and the first clean are shorter and calmer.",
    new: [
      { lead: "Move to Applications", text: "Opened from the disk image or Downloads, Furl offers to move itself to Applications, then ejects the disk image. Replacing an older copy moves it to the Trash first." },
      { lead: "Welcome", text: "First launch is two short screens: Furl's two promises, then Full Disk Access with the same steps as the website. Without it, each screen says calmly that totals will be lower." },
      { lead: "First scan", text: "Results show as each area finishes. The first safe number now appears in seconds instead of after the whole scan." },
      { lead: "First clean", text: "An optional first clean moves three safe items to the Trash and shows Undo putting them back." },
      { lead: "Developer tools", text: "Apps & Leftovers lists old Node, Python and Rust versions no project uses, older Homebrew versions, and packages you installed but may not need. Nothing is ticked that can't go to the Trash." },
      { lead: "App leftovers", text: "Drag an app to the Trash and Furl offers to remove what it left behind." },
      { lead: "Shortcuts", text: "Stop Leftover Servers and Tidy Project join the Shortcuts app. Each asks first." },
    ],
    improved: [
      { lead: "Trash", text: "The Overview shows how much of the Trash Furl put there. Empty Furl's Items deletes only those, and the old Empty Trash card is gone." },
      { lead: "Git Worktrees", text: "Merged worktrees start unticked, because removing one is permanent. Clean safe items in the menu bar leaves them out." },
      { lead: "Menu bar", text: "Closing the window keeps Furl running in the menu bar. You can turn this off in Settings." },
      { lead: "What's new", text: "After an update, Furl shows one sentence per change, once." },
    ],
  },
  {
    version: "1.3.0",
    date: "20 November 2026",
    title: "Get space back",
    lead: "One honest number to clean, a reason on every row, and simpler screens.",
    new: [
      { lead: "Get space back", text: "The Overview shows only what's safe to clean now and moves exactly that to the Trash in one step, with one Undo. The menu bar and the low-disk alert show the same number." },
      { lead: "Why it's safe", text: "Every row says Safe, Check first or Permanent, and a Why? button explains what it is and whether it comes back." },
      { lead: "Ask first", text: "Auto-Sweep can ask before each run and list what it would clean. Nothing is moved until you say Clean." },
      { lead: "Disk", text: "Space Map and Snapshots are one screen, What's big and What grew, and every row leads to a way to free it." },
      { lead: "Shortcuts", text: "Get safe space, Move safe items to Trash and Free up to… work in the Shortcuts app. Each asks before moving anything." },
    ],
    improved: [
      { lead: "Apps & Leftovers", text: "One list, with removed apps grouped at the end. Clear All is gone, and every confirm lists what goes and its size." },
      { lead: "Git Worktrees", text: "Worktrees with changes can only be removed one at a time, after Furl lists every changed file. Deleting merged branches is off unless you tick it." },
      { lead: "Settings on the screen", text: "The unused-after days and the Large Files size sit on their screens. Any row can be left out with Don't scan here, with Undo." },
      { lead: "Compress", text: "The technical details sit behind How. Removing photo location moved to Shrink and also removes place names." },
      { lead: "Faster rescans", text: "Rescans read only the files that changed, even in very large folders." },
    ],
    fixed: [
      { lead: "Cleanup tray", text: "Stays in step with each finished scan and no longer changes during a clean." },
      { lead: "Banners", text: "The update card and progress strips no longer push the page around." },
    ],
  },
  {
    version: "1.2.0",
    date: "19 November 2026",
    title: "Automatic updates",
    lead: "Furl now keeps itself up to date, and you can pay what you like for it.",
    new: [
      { lead: "Automatic updates", text: "Furl checks for a new version once a day and can install it and relaunch. Each update is checked against Furl's signature before anything is replaced. You can turn the check off in Settings." },
      { lead: "Pay what you like", text: "Support Furl with any amount you choose. Furl stays free, with every feature." },
    ],
  },
  {
    version: "1.0.1",
    date: "19 November 2026",
    title: "Fixes",
    lead: "The cleanup tray fits any window, and fixes for the sidebar, Smart Review and stopped scans.",
    improved: [
      { lead: "Cleanup tray", text: "Sits beside the page as a card, and on a small window takes over the page until you close it or pick another screen." },
      { lead: "Auto-Sweep", text: "With Auto-Sweep off, its rules fade out and the card says to turn it on, so it's clear nothing runs." },
    ],
    fixed: [
      { lead: "Sidebar", text: "Its top rows no longer scroll out of sight after you jump to a screen from the Overview." },
      { lead: "Review items first", text: "Opens the cleanup tray with exactly what the Overview total counts, instead of Smart Review. Only items rated Safe are ticked." },
      { lead: "Smart Review", text: "Opens on All when nothing is rated Likely useless, and stays on a tab you pick." },
      { lead: "Stopped scans", text: "A stopped scan no longer says nothing was found, and Stop now works while your home folder is being read." },
      { lead: "Cleanup tray", text: "Screens keep their layout with the tray open, instead of going blank or running off the edge." },
      { lead: "Overview", text: "The In use, Can free and Free line no longer jumps between one line and three while scanning." },
      { lead: "Settings", text: "Automation rules no longer wrap their names one letter per line." },
    ],
  },
  {
    version: "1.0.0",
    date: V1_0_DATE,
    title: "First release",
    lead: "Furl finds the caches, merged worktrees, forgotten downloads and leftover dev servers you don't need, tells you why, and uses the Trash by default so you can undo.",
    new: [
      { lead: "Overview", text: "One scan of projects, caches, apps and your home folder, then one number: how much you can get back, with a Clean button and Undo." },
      { lead: "Smart Review", text: "Finds installers for apps you already have, archives you already unzipped and recordings you never opened again, with a reason for each. Checked by Apple's on-device model." },
      { lead: "Caches & Junk", text: "node_modules, DerivedData, Docker build cache, Homebrew, package manager caches and local AI models, each rated Safe, Moderate or Review." },
      { lead: "Git Worktrees", text: "Finds merged and squash-merged worktrees and removes them with their local branches." },
      { lead: "Processes & Sessions", text: "Stops dev servers, watchers and simulators left running by closed Claude Code, Codex, Cursor, Gemini CLI and Copilot sessions, and ends idle ones." },
      { lead: "Compress and Shrink", text: "Lossless compression for PDFs, images, audio, Office files and folders; Shrink for smaller formats. Every file is checked before the original is replaced." },
      { lead: "Duplicates, Large Files, Apps & Leftovers, Space Map", text: "The rest of the toolkit for finding what takes up space." },
      { lead: "History, Snapshots, Find and the cleanup tray", text: "Undo past cleanups, see what grew over time, find any file, and clean items from every screen in one go." },
      { lead: "Menu bar, Auto-Sweep and low-disk alerts", text: "See free space at a glance, clean safe items on a schedule, and get warned before the disk fills up." },
      { lead: "Five themes", text: "Mint, Rosewood, Harbour, Sailcloth and Indigo Night, each in light and dark." },
    ],
    knownIssue: true,
  },
];
