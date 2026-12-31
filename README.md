<img src="docs/screenshots/icon.png" width="96" alt="CacheCue icon">

# CacheCue

**Your Claude Code limits and prompt cache, in the Mac menu bar.** See how much of your 5-hour and weekly limits is left, which session's cache is about to go cold, and what that will cost you. Rewriting a cold cache costs 40 to 80 times what reading it warm does.

<img src="docs/screenshots/demo.gif" width="396" alt="The CacheCue popover over four moments: the cache warm with 47 minutes left, 8 minutes left with advice to compact, the cache kept warm for another hour, and the cache gone cold">

## Install

```bash
brew install --cask elvisli999/tap/cachecue
```

Homebrew 7 and later asks you to trust a tap that is not its own before installing from it: run `brew trust --cask elvisli999/tap/cachecue` first.

Or download [CacheCue.dmg](https://github.com/elvisli999/CacheCue/releases/latest/download/CacheCue.dmg) and drag it to Applications. Then open it and press **Connect** in the popover. macOS 13 or later, Apple silicon and Intel, signed and notarized; it updates itself.

## What it shows

<img src="docs/screenshots/label-en-dark.png" width="272" alt="Menu bar item: a crescent, a 5h gauge, a 7d gauge, a dot and a clock reading 08:12">

- **Your limits.** The 5-hour and weekly windows, when each resets, and where your current pace leads: "runs out at 14:32" or "lasts until the reset".
- **A clock on every session's cache.** With several sessions open, the one about to go cold comes first.
- **What going cold costs.** The tokens the next message would rewrite, the multiple over reading them warm, and the price at API rates.
- **When to `/compact`.** One line of advice for the session in view, with the reason, and a button that copies the command.
- **How close auto-compact is.** About how many turns are left before Claude Code compacts on its own, so the moment stays yours to pick.
- **This week.** Cold starts, unexpected cache rebuilds, what compacting saved, and cost by project.
- **Where the limit went.** Which projects used your 5-hour limit, a warning when the weekly limit is going fast or one turn starts many subagents, and a list of cache breaks nothing explains that you can copy into a bug report.

## What it can do for you

Each session has a choice for when its cache is about to go cold, and nothing happens unless you pick one:

- **Keep warm.** Rereads the cache once so it lives another hour. Nothing is added to the conversation and nothing is lost.
- **Compact.** Runs `/compact` while reading the history is still cheap, with your own note on what the summary should keep.
- **Leave it.** The default.

A notification before a cache goes cold, off until you turn it on, carries the same two buttons.

And one switch for every session, off until you turn it on:

- **Save conversations before compaction.** Before any compaction (yours, Claude Code's own, or one CacheCue runs) the full conversation is written to a folder on your Mac, and one line after the summary tells Claude where to look when a detail is missing. No skill or hook to set up. Nothing leaves your Mac unless you choose a backup folder, and nothing is deleted unless you choose for how long to keep it.
- **Notes for new sessions.** Turn it on, and after each compaction one small request to Haiku, on your own usage, picks decisions, preferences and pitfalls out of the summary. New sessions in the project start with them, and you can read, change and delete every one.

## What it never does

- **No credentials.** It never reads your Claude login, Keychain items or cookies.
- **No transcripts, unless you ask it to keep them.** It works only from the figures Claude Code hands to a status line command or a plugin. If you turn on *Save conversations before compaction*, the plugin writes the conversation being compacted to a folder on your Mac. The app never shows or reads what was said, and sends none of it anywhere. If you choose a backup folder in iCloud Drive or Google Drive, copies go into it, and Apple's or Google's app carries them to your account. If you also turn on notes, the plugin has your own Claude Code send each compaction's summary to Haiku.
- **Nothing drawn inside Claude Code.** No status line, no band. Everything is in the menu bar. (With saving on, one line of text follows each compaction's summary, for Claude to read.)
- **No network for your sessions.** The app goes online only to check for updates, and for support tickets you send yourself.

<p>
  <img src="docs/screenshots/popover-en-light.png" width="300" alt="The CacheCue popover in light mode: advice on compacting; the current session with its context bar ending at auto-compact, a cache countdown ring, a drawing of where the last turn's tokens and cost went, hit rates, cost and its choice for when the cache goes cold; saved compactions; the 5-hour and 7-day limits; other sessions; the week">
  <img src="docs/screenshots/popover-en-dark.png" width="300" alt="The same popover in dark mode">
</p>

## More

- [Manual](docs/manual.md): [how the advice is worked out](docs/manual.md#what-cachecue-advises), [keeping warm and compacting](docs/manual.md#before-a-cache-goes-cold-keep-it-warm-compact-it-or-leave-it), [what the Connect buttons change](docs/manual.md#what-the-two-buttons-do), [what it reads and writes](docs/manual.md#what-it-reads-and-what-it-does-not), [building from source](docs/manual.md#build-from-source)
- A nine-lesson guide to spending fewer tokens is built into the app, in 20 languages.
- [Website](https://elvisli.ca/cachecue) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md)
- Help: **Support** on the app's About page, or [open an issue](https://github.com/elvisli999/CacheCue/issues).

CacheCue is free, MIT licensed, and not affiliated with Anthropic. If it saves you tokens, [a coffee](https://ko-fi.com/elvislica) is welcome.
