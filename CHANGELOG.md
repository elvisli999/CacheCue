# Changelog

## 1.2.1

Catches up with Claude Code 2.1.304 to 2.1.358.

- **Prices for the new default models.** Fable 5.2, Mythos 5.2, Opus 5.6 and Sonnet 5.6 were priced as older models, so "going cold costs 20×" was shown where the truth is 80× and 40×. Model names are now read as family and version, and a version newer than the price table takes the nearest one below it, marked `~`, instead of the family's oldest.
- **Context percentage.** Claude Code 2.1.336 changed the status line's percentage to count against the auto-compact window. CacheCue now shows the share of the whole window again, and the "compact now" advice goes by where auto-compact actually starts (near 400k tokens on most models with a window of a million), saying how many tokens away it is.
- **Ultra plans.** An account with a weekly limit and no 5-hour limit no longer shows an empty 5-hour card.
- **Idle compaction in the desktop app and VS Code.** Claude Code summarizes idle sessions there too since 2.1.314. CacheCue now leaves those sessions to it, as it already did in the terminal, and says so on the card. A threshold written as `64k` is understood.
- Plugin 0.7.1.

## 1.2.0 (2026-10-19)

- **Before a cache goes cold: keep it warm, compact it, or leave it**, chosen per session. Keeping warm rereads the cache once, adds nothing to the conversation, and runs at most three times in a row.
- What each choice costs at API prices, on the session card.
- **Keep warm** and **Compact** buttons on the cache notification.
- A line in Settings for what a compaction's summary should keep.
- Terminal sessions that Claude Code compacts itself when idle are left to it.
- Fixed: a subagent starting work no longer leaves its session marked as running.

## 1.1.1 (2026-10-13)

- The About page links to CacheCue's own page.

## 1.1.0 (2026-10-13)

- What a cold cache costs: tokens rewritten, the multiple, and the price, using the cache's real lifetime (five minutes or an hour).
- Notifications before a cache goes cold and at 80% and 95% of a limit, both off by default.
- The session about to go cold comes first.
- Keep your own status line running behind CacheCue's.
- Pace under each limit, and a weekly ledger.
- Compacting a session before its cache goes cold, per session, off by default.
- The plugin updates with the app.
- Settings and About pages; colours measured against WCAG 2.2 AA; VoiceOver, increased contrast, reduced motion.

## 1.0.7 (2026-10-12)

- Connect from the popover: the plugin for the Claude desktop app ships inside the app.
- CacheCue draws nothing inside Claude Code any more.

## 1.0.3 to 1.0.6 (2026-10-12)

- A sound and a mark when support replies to a ticket.
- Updates move to `elvisli.ca/cachecue/appcast.xml`; attachments upload under their real type.
- A Buy me a coffee button.

## 1.0.2 (2026-10-12)

- Support tickets inside the app.

## 1.0.1 (2026-10-12)

- Automatic updates; the crescent icon; the guide in 20 languages.

## 1.0.0 (2026-10-11)

- First release: cache countdown, 5-hour and 7-day limits, context size, cost, advice on when to `/compact`, and an eight-lesson guide.
