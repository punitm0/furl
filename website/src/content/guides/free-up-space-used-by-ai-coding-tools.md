---
title: "Free up disk space used by AI coding tools"
description: "Claude Code, Cursor, Codex, Ollama and LM Studio all keep data on your Mac, and agents leave worktrees and servers behind. Where it all lives, what's safe to remove and what to keep."
metaDescription: "Where Claude Code, Cursor, Codex, Ollama and LM Studio keep data on a Mac, what's safe to delete, and how to clear agent worktrees and leftover servers."
cover: /guides/ai-tools.svg
order: 9
audience: developers
featured: true
readingMinutes: 7
tldr:
  - "Local models are the big one: `ollama list` and LM Studio's My Models show what you can remove."
  - "Agent worktrees are full checkouts, often with their own `node_modules`. Remove merged ones with `git worktree remove`."
  - "Session history and settings in `~/.claude`, `~/.codex` and Cursor's folder are small. Keep them unless you mean to lose your chats."
updated: 2026-12-05
---

AI coding tools take space in four places: local models, git worktrees made by agents, caches, and processes left running. Models and worktrees are where the gigabytes are. Chat history and settings are small, and usually worth keeping.

A few weeks of agent work can add tens of gigabytes without you noticing. Each parallel task gets its own checkout. Each checkout gets its own dependencies. A model you tried once stays on disk for good.

## Local models: the biggest win

Models run from 2 GB to well over 40 GB each, and nothing removes them for you.

**Ollama** keeps models in `~/.ollama/models` (or wherever `OLLAMA_MODELS` points). List them, then remove the ones you've stopped using:

```sh
ollama list
ollama rm <model>
```

Use `ollama rm` rather than deleting files by hand. Models share layers, and Ollama only removes the ones nothing else needs.

**LM Studio** keeps models in `~/.lmstudio/models` (older versions used `~/.cache/lm-studio/models`). Delete them from the **My Models** tab in the app.

**Hugging Face** downloads from Python tools land in `~/.cache/huggingface/hub`. See how big it is with:

```sh
du -sh ~/.cache/huggingface/hub
```

Every model can be downloaded again. The only cost is time and bandwidth.

## Worktrees agents leave behind

Agents that run tasks in parallel give each one its own git worktree. Each is a full checkout, and once an agent has installed dependencies or built in it, it can be hundreds of megabytes or more.

| Tool | Where its worktrees go |
|---|---|
| Claude Code | `.claude/worktrees/` inside the repository |
| Codex | `~/.codex/worktrees/` |
| Cursor | `~/.cursor/worktrees/<repo>/` |

Claude Code and Cursor clean up some of these themselves, but ones you chose to keep, or ones from crashed sessions, stay. From inside the repository, list every worktree, wherever it lives:

```sh
git worktree list
```

Remove one with `git worktree remove <path>`. Git refuses if there are uncommitted changes, which is what you want. For how to tell which ones are merged, see [Remove merged git worktrees safely](/guides/remove-merged-git-worktrees/).

Don't just delete the folder. Git keeps a record of every worktree, and a stale record can block that branch from being checked out again. If you already did, `git worktree prune` tidies it up.

## Session history and settings: mostly keep

Each tool keeps your settings and past sessions in a hidden folder. These are usually a few hundred megabytes at most.

- **Claude Code:** `~/.claude`. Transcripts live in `~/.claude/projects` and are deleted after 30 days by default (the `cleanupPeriodDays` setting). Keep `settings.json`, `CLAUDE.md` and your agents, skills and commands.
- **Codex:** `~/.codex`. Each session is a file in `~/.codex/sessions`, and `codex resume` reads them. Keep `config.toml`, `AGENTS.md` and `auth.json`.
- **Gemini CLI:** `~/.gemini`. Saved chats and checkpoints live in `~/.gemini/tmp`. Keep `settings.json` and `GEMINI.md`.
- **Cursor:** `~/Library/Application Support/Cursor` holds your settings and chat history, and `~/.cursor` holds extensions. Inside the first, `Cache`, `CachedData`, `GPUCache` and `logs` are safe to clear while Cursor is closed.

Deleting a sessions folder frees little and loses your chats, so you can no longer resume them. Leave these alone unless one has grown large and you're sure you don't need the history.

## Servers, simulators and sessions left running

Agents start dev servers, test watchers, containers and simulators, and don't always stop them. That costs memory rather than disk, but heavy memory use pushes macOS into swap, which shows up as System Data.

```sh
lsof -nP -iTCP -sTCP:LISTEN
xcrun simctl shutdown all
```

The first shows what's listening on a port. The second shuts down every booted iOS simulator. For the full routine, see [Stop dev servers your AI agents left running](/guides/stop-leftover-dev-servers/) and [Leftover dev servers and agent sessions](/guides/leftover-dev-servers-and-agent-sessions/).

## How Furl handles it

- **Local AI models** from Ollama, LM Studio and Hugging Face appear in **Caches & Junk**. Each one shows its size and, where Furl can tell, when it was downloaded or last run. They're always marked for review, so they're never ticked for you or cleaned by Auto-Sweep. Removing an Ollama model only removes layers no other model uses.
- **Git Worktrees** finds worktrees wherever an agent put them, as long as the main repository is in one of your project folders. It marks each as merged, squash-merged or active from your local git history. Nothing starts ticked, ones with uncommitted changes are never ticked, and removal runs `git worktree remove`. Removing a worktree can't be undone. A worktree with no branch, which some agents create, can only be removed when its commit is already on a branch.
- **Processes & Sessions** lists open sessions of Claude Code, Codex, Cursor, Gemini CLI, Copilot and others, and the servers, watchers, emulators and containers they left behind after exiting. It only calls something a leftover when it can tie it to an agent that's gone, and it never stops databases, tunnels or terminal multiplexers automatically.
- **App caches** larger than 50 MB in `~/Library/Caches` show up in Caches & Junk. Furl never offers the tools' own settings or session folders as junk.

Everything is worked out on your Mac. File names and paths never leave it.
