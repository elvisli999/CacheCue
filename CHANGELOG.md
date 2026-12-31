# Changelog

## 1.5.0

- **Notes for new sessions.** A second switch under Memory in Settings, off until you turn it on. After each compaction, one small request to Haiku picks decisions, preferences, pitfalls and facts out of the summary, and new sessions in the same project start with them. The request goes through your own Claude Code and counts toward your own usage.
- **A page to look after what is kept.** Settings → Memory → Manage: read, search, change, delete and add notes by project, open the conversation a note came from, and see the saved conversations session by session, each with its own Move to Trash. A note you wrote or changed is never replaced, and one you delete is gone from every version kept.
- **Each message is saved once.** A copy now holds what is new since the session's last one and names the earlier file for the rest, so frequent compactions no longer save the same conversation again and again. No copy is ever overwritten, and each is read back after writing before Claude is told about it.
- **Saved copies take less room.** After a week the readable copies are compressed too, and an original is removed only once the compressed file has been seen to unpack to exactly the same bytes.
- **Back up to iCloud Drive, Google Drive or any folder.** Off until you choose a place. Saved conversations and notes are then copied there after each compaction, compressed and compared byte for byte, and Apple's or Google's own app carries them to your account; CacheCue asks for no sign-in and sends nothing itself. Deleting a conversation on this Mac leaves its backup in place. **Restore from backup** brings back what a Mac does not have, a new one included, and overwrites nothing.
- **Choose how long copies are kept.** For good, as before, or 365, 90 or 30 days. What is past its time goes to the Trash, except a copy a newer one still points to.
- **Told when saving fails.** If a conversation could not be saved before it was compacted, or no notes could be taken from a summary, the popover says so until the next one goes well.
- **A ninth lesson** in the guide: where the details go after a compaction, and how to get them back.
- **Fixed: the popover's drawings kept running after it closed**, which cost about 18% of a processor core for as long as the app was open. They now stop when the popover is out of sight.
- The settings page scrolls on small screens.
- **What the privacy promise now says.** With notes on, the plugin has Claude Code send the summary to Haiku, and the app reads the notes to show them to you. With a backup folder chosen, conversations and notes are also in that folder, and in your iCloud or Google account if it syncs. It writes to seven places, not five. With all three off, nothing has changed.
- Plugin 0.13.0.

## 1.4.0

- **Save conversations before compaction.** One switch in Settings, off until you turn it on. Before any compaction (your `/compact`, Claude Code's automatic one, the summary it prepares while idle, or one CacheCue runs) the full conversation is written to `~/Library/Application Support/CacheCue/archive/` on your Mac: a readable Markdown copy with the files changed, files read and commands run listed first, and a line-per-message copy for scripts. One line after the summary tells Claude where to look when a detail is missing. No skill or hook to set up.
- **Local, and yours to manage.** Nothing saved is sent anywhere, and the app never opens the files. API keys and tokens are masked before writing (a switch turns that off). Nothing is deleted for you: Settings shows the count and the size, with Show in Finder and Move to Trash by age. Copies older than a week are compressed.
- **How close auto-compact is.** A session's card says about how many turns are left before Claude Code compacts on its own, from what the last turns added to the context, and the cache notification (if on) tells you once at three.
- **What the privacy promise now says.** "No transcripts" becomes "No transcripts, unless you ask it to keep them", and the places the app and plugin write to go from four to five. With the switch off, nothing about how CacheCue handles your conversations has changed.
- **Which project used the limit.** The weekly ledger splits the 5-hour usage of this Mac's sessions by project (an estimate, shared by what each session spent).
- **The weekly limit going fast, and turns that fan out.** With the limit notification on: told once when the weekly limit rises five points within an hour, with the project behind most of it, and once when a turn starts ten or more subagents. A card says so from five. Nothing is stopped for you.
- **Cache breaks nothing explains.** Misses inside the cache's lifetime that Claude Code gives no cause for are listed in the weekly ledger, with a button that copies them as a plain-text report.
- **A version that makes turns heavier.** Said in the ledger when the newest Claude Code version adds at least half again as much context per turn as the one before.
- **A first page you can read at a glance.** The context bar now ends where Claude Code compacts on its own (the figure it reports for the session), not at the full window, with a dot for where you are and a mark for each turn left. Saved conversations get their own card: how many, how much, and a dot for each of the latest. The cache countdown is a ring, the two limits share one card, and the advice card appears only when there is something to do. The drawings move while a turn runs and stand still under Reduce Motion.
- **Where a turn's tokens went.** Under the cache ring, the last turn's tokens on one bar and what they cost on another, joined kind by kind: read from the cache, sent new, and output. Cache reads are most of the tokens and a small part of the cost, and now you can see it. Shares of cost use Anthropic's list multipliers; no dollar figure is implied.
- **Saved conversations, hardened.** A conversation too large for one file is kept as parts instead of not at all. More shapes of secret are masked: `.env` assignments, passwords in URLs, cut-off private keys, and more vendors' tokens. Projects with non-Latin names get their own folder. With saving off, a compaction CacheCue runs for you no longer reads the conversation at all.
- **Fixes.** A session set to compact before its cache goes cold is no longer compacted again every hour while nobody uses it. The status line command no longer stops on absurd numbers. A session kept warm is no longer counted as a cold start in the week's ledger. "Move to Trash" works off the main thread and never takes a copy made minutes ago for an old one; what was saved stays reachable in Settings after saving is turned off.
- **Who wants you first.** The header counts the sessions waiting for your reply, and the list of other sessions is ordered by attention: waiting on you, about to go cold, at work, warm, then cold. It holds eight.
- **How old a limit reading is.** The limits are read only when a session on this Mac gets a response, while Claude Duet, the web and other devices draw on the same limits. A reading older than ten minutes says its age, and one older than thirty gives no pace.
- **Usage from elsewhere.** The weekly ledger estimates what share of the 5-hour usage came from outside the sessions on this Mac.
- **A session on an older plugin** says so on its card, with what to do about it.
- **A request nobody answered.** If a session does not pick up a keep-warm or compact request within a minute, its card says it may be asleep.
- **Your week as a picture.** The weekly ledger has a **Copy as image** button: hit rate, the week's value at API prices, what going cold rewrote and what compacting took off, on one card to post. No project names are on it.
- **Keep large sessions warm by default.** A switch in Settings, off until you turn it on: sessions over 100k, 200k or 400k tokens are kept warm unless you chose otherwise on their card. The usual limits apply: one-hour caches only, three times in a row at most.
- **A session whose plugin has gone quiet** is told before it matters. The plugin says every five minutes that it is still looking for requests; when that stops, a session you asked to keep warm or compact says it may be asleep, without waiting for a request to go unanswered.
- Plugin 0.12.2.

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
