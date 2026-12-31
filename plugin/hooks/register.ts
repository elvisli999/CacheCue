import { atom, read, update } from 'claude-code'
import type { EngineInterface, ModelUsage, Register, SessionMessage, SessionUsage } from 'claude-code'

import type { CacheStats, Figures, Limit } from '../types'
import {
  ARCHIVE_DIR,
  INDEX_FILE,
  SETTINGS_FILE,
  firstLine,
  indexText,
  pointerText,
  projectFolder,
  readEntries,
  readSettings,
  inParts,
  markdownLines,
  partName,
  placesOf,
  readCopy,
  toRows,
  wellFormed,
  withPointer,
} from './archive'
import type { Entry, Ref } from './archive'
import { MEMORY_DIR, askText, givenText, memoryFolder, notesText, readAnswer, readNotes, summaryText, withLearned } from './memory'
import type { Note as MemoryNote } from './memory'

// The plugin draws nothing: it only leaves each session's figures, and what the session is
// doing, where the CacheCue menu bar app reads them. Where the person turned that on in the
// app, it also keeps the conversation a compaction is about to summarize (`archive.ts`), and
// a short list of notes for the project's next sessions (`memory.ts`).
const HOUR_MS = 60 * 60 * 1000
const FIVE_MINUTES_MS = 5 * 60 * 1000
// The windows only a subscription is told; a gateway's spend limit is kept too.
const PLAN_WINDOWS = ['five_hour', 'seven_day']
const LIMIT_KINDS = [...PLAN_WINDOWS, 'spend_limit']
// What Claude Code notifies about when it is the person's move.
const WAITING_ON = ['permission_prompt', 'idle_prompt', 'agent_needs_input', 'elicitation_dialog']
// This plugin's version, as in plugin.json: said in each note, so the menu bar app can tell a
// session still running an older copy.
const PLUGIN_VERSION = '0.13.0'
// Where the menu bar app looks; the terminal's status line command writes here too.
const SNAPSHOT_DIR = 'Library/Caches/CacheCue'
// How often the mod looks for something the menu bar app asked of this session.
const REQUEST_POLL_MS = 20 * 1000
// Every this many looks, five minutes, a quiet session says it is still looking: the app can
// then tell a session whose timers have stopped before it counts on one.
const PULSE_EVERY = 15
// A request older than this was meant for a moment that has passed.
const REQUEST_FRESH_S = 180
// What the mod does when the menu bar app asks; the app asks only of a session that says so.
// `instructions`: a compaction asked for may say what the summary should keep.
const ACCEPTS = ['compact', 'warm', 'instructions']
// What a keep-warm request adds after the transcript. The reply is thrown away: the request
// is only there to read the cache, which then lives another lifetime from that moment.
const WARM_PROMPT = 'Reply with the single word OK.'
// Claude Code compacts an idle conversation itself, above this many tokens unless
// `CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS` says otherwise: in a terminal from 2.1.299, in the
// desktop app and VS Code from 2.1.314.
const IDLE_COMPACT_SINCE = [2, 1, 299]
const IDLE_COMPACT_SINCE_APPS = [2, 1, 314]
const IDLE_COMPACT_MIN_TOKENS = 200_000
// A summary told more than this is being told too much.
const INSTRUCTIONS_MAX = 600

// Picks the notes out of a summary: a small job, on the smallest model.
const NOTES_MODEL = 'haiku'
const NOTES_TOKENS = 3_000
const NOTES_TIMEOUT_MS = 90_000
// When a session is given the notes: as it starts afresh, and once a summary took their place.
const GIVEN_AT = ['startup', 'clear', 'compact']

type SessionActivity = 'running' | 'idle' | 'waiting'

// Something the menu bar app asked of this session.
type Request = { id: string; action: 'compact' | 'warm'; instructions?: string }

// The last time a keep-warm request read the cache, and how many in a row there have been
// since the main conversation last moved.
type Warm = { at: number; request: string; read: number; count: number }

// The last compaction of the main conversation: its two sizes, never what was said.
type Compaction = {
  at: number
  before: number | null
  after: number | null
  trigger: string
  request?: string
}

const NO_STATS: CacheStats = {
  turnRead: 0,
  turnTotal: 0,
  sumRead: 0,
  sumTotal: 0,
  turnOutput: 0,
  writeAt: null,
}

const cache = atom({ plugin: 'cachecue', key: 'cache' } as const, NO_STATS)
const figures = atom({ plugin: 'cachecue', key: 'figures' } as const, null)

const hitPercent = (readTokens: number, total: number): number | null =>
  total > 0 ? Math.round((readTokens * 100) / total) : null

const inputTokens = (usage: ModelUsage): number =>
  usage.input_tokens + usage.cache_read_input_tokens + usage.cache_creation_input_tokens

const toFigures = (
  usage: Pick<SessionUsage, 'context' | 'rateLimits' | 'cost'>,
  measuredAt: number | null,
): Figures => ({
  measuredAt,
  tokens: usage.context.tokens,
  window: usage.context.window,
  percent: usage.context.percent,
  limits: usage.rateLimits.map(limit => ({
    kind: limit.kind,
    percentUsed: limit.percentUsed,
    resetsAt: limit.resetsAt,
  })),
  usd: usage.cost?.usd,
})

// The mod is never told how long a cache write lives. A subscription's main conversation
// gets an hour; an API key, a cloud provider or a gateway gets five minutes. Having a
// 5-hour or 7-day window is what tells a subscription apart: a guess, and the menu bar app
// treats it as one.
const cacheLifetimeMs = (limits: Limit[]): number =>
  limits.some(limit => PLAN_WINDOWS.includes(limit.kind)) ? HOUR_MS : FIVE_MINUTES_MS

const toEpochSeconds = (iso: string | undefined): number | null => {
  const ms = iso === undefined ? Number.NaN : Date.parse(iso)

  return Number.isNaN(ms) ? null : Math.round(ms / 1000)
}

// Leaves this session's figures for the menu bar app. A turn in flight is
// `active`: its requests keep the cache in use until it ends. Written only when the
// session did something, so `updated_at` says which session is the live one.
async function writeSnapshot($: EngineInterface, isActive: boolean, compactAt: number | null = null): Promise<void> {
  try {
    const surface = await $.session.surface()
    const home = await $.env.get('HOME')
    // In a terminal the status line command writes this session's file.
    if (surface === 'terminal' || home === undefined) {
      return
    }
    const id = await $.session.id()
    const stats = await read($, cache)
    const held = await read($, figures)
    const limits: Record<string, { used: number; resets_at: number | null }> = {}
    for (const limit of held?.limits ?? []) {
      if (LIMIT_KINDS.includes(limit.kind)) {
        limits[limit.kind] = { used: limit.percentUsed, resets_at: toEpochSeconds(limit.resetsAt) }
      }
    }
    const lifetime = cacheLifetimeMs(held?.limits ?? [])
    const snapshot = {
      // Still 1: fields were only added, and an app older than this plugin must keep reading.
      v: 1,
      source: surface ?? 'desktop',
      session_id: id,
      // The project root, which names the session; a shell `cd` mid-session moves cwd, not this.
      cwd: await $.session.root(),
      model_id: await $.session.model(),
      ...(await claudeCode($)),
      cache: {
        turn_hit: hitPercent(stats.turnRead, stats.turnTotal),
        avg_hit: hitPercent(stats.sumRead, stats.sumTotal),
        expires_at: stats.writeAt === null ? null : Math.round((stats.writeAt + lifetime) / 1000),
        active: isActive,
        ttl: lifetime / 1000,
        // The last turn's tokens by what each was billed as, for the app's drawing of them.
        ...(stats.turnTotal > 0 && stats.turnWrite !== undefined && stats.turnInput !== undefined
          ? { turn: { read: stats.turnRead, write: stats.turnWrite, input: stats.turnInput, output: stats.turnOutput } }
          : {}),
      },
      limits,
      // The limits are the account's and every session holds its own last reading:
      // this is how the app tells the freshest one.
      limits_at: held?.measuredAt == null ? null : Math.round(held.measuredAt / 1000),
      context: {
        tokens: held?.tokens ?? 0,
        output: stats.turnOutput,
        window: held?.window ?? 0,
        percent: held?.percent ?? null,
        ...(compactAt === null ? {} : { compact_at: compactAt }),
      },
      cost_usd: held?.usd ?? null,
      updated_at: Math.round((await $.clock.now()) / 1000),
    }
    await $.fs.write(`${home}/${SNAPSHOT_DIR}/${id}.json`, JSON.stringify(snapshot))
  } catch (error) {
    // The menu bar going stale must not cost the session its hook.
    $.ui.log(`cachecue: snapshot not written: ${String(error)}`, { to: 'debug' })
  }
}

// What the mod says beside the snapshot (`<session_id>.state.json`): what the session is
// doing, how many turns it has finished, and how its last compaction went. In a terminal
// this is all the mod writes: the status line command there is never told whether a turn is
// running or Claude Code is waiting on the person.
// The Claude Code version the session runs on, for the app to tell versions apart; nothing
// where the engine does not say.
async function claudeCode($: EngineInterface): Promise<{ claude_code?: string }> {
  try {
    const { base } = await $.session.version()

    return base === undefined ? {} : { claude_code: base }
  } catch {
    return {}
  }
}

type Note = {
  state: SessionActivity
  turns: number
  /** Subagents started in the turn now running, or the last one. */
  agents: number
  compact: Compaction | null
  failed: { at: number; request: string } | null
  warm: Warm | null
  warmFailed: { at: number; request: string; reason: string } | null
  /** Claude Code's own idle compaction will take this session above this many tokens. */
  idleCompactMin: number | null
  archiveFailed: number | null
  notesFailed: { at: number; reason: string } | null
  /** When the session came to be doing this, where the note only repeats it; null for now. */
  since: number | null
}

// Writes the note and answers the time it gives for the state, in epoch seconds.
async function writeNote($: EngineInterface, note: Note): Promise<number | null> {
  try {
    const home = await $.env.get('HOME')
    if (home === undefined) {
      return null
    }
    const id = await $.session.id()
    const now = Math.round((await $.clock.now()) / 1000)
    const at = note.since ?? now
    const file = {
      session_id: id,
      state: note.state,
      at,
      seen: now,
      turns: note.turns,
      accepts: ACCEPTS,
      plugin: PLUGIN_VERSION,
      ...(note.agents > 0 ? { agents: note.agents } : {}),
      ...(note.compact === null ? {} : { compact: note.compact }),
      ...(note.failed === null ? {} : { compact_failed: note.failed }),
      ...(note.warm === null ? {} : { warm: note.warm }),
      ...(note.warmFailed === null ? {} : { warm_failed: note.warmFailed }),
      ...(note.archiveFailed === null ? {} : { archive_failed: { at: note.archiveFailed } }),
      ...(note.notesFailed === null ? {} : { notes_failed: note.notesFailed }),
      ...(note.idleCompactMin === null ? {} : { idle_compact: { min_tokens: note.idleCompactMin } }),
    }
    await $.fs.write(`${home}/${SNAPSHOT_DIR}/${id}.state.json`, JSON.stringify(file))

    return at
  } catch (error) {
    $.ui.log(`cachecue: state not written: ${String(error)}`, { to: 'debug' })

    return null
  }
}

// What the menu bar app asked of this session, if it asked just now. The app decides when;
// the rules and thresholds are its own.
async function pendingRequest($: EngineInterface): Promise<Request | null> {
  const home = await $.env.get('HOME')
  if (home === undefined) {
    return null
  }
  const id = await $.session.id()
  const path = `${home}/${SNAPSHOT_DIR}/${id}.request.json`
  if (!(await $.fs.exists(path))) {
    return null
  }
  const request: unknown = JSON.parse(await $.fs.read(path))
  if (typeof request !== 'object' || request === null) {
    return null
  }
  const { action, session_id: sessionId, id: requestId, at, instructions } = request as Record<string, unknown>
  const now = (await $.clock.now()) / 1000
  if (
    (action !== 'compact' && action !== 'warm') ||
    sessionId !== id ||
    typeof requestId !== 'string' ||
    typeof at !== 'number' ||
    now - at > REQUEST_FRESH_S
  ) {
    return null
  }
  const told = typeof instructions === 'string' ? instructions.trim().slice(0, INSTRUCTIONS_MAX) : ''

  return { id: requestId, action, ...(action === 'compact' && told !== '' ? { instructions: told } : {}) }
}

// `2.1.303` or `2.1.303-dev` against a release such as [2, 1, 299].
function isAtLeast(base: string, least: number[]): boolean {
  const parts = (base.split('-')[0] ?? '').split('.').map(Number)
  for (const [index, part] of least.entries()) {
    const own = parts[index] ?? 0
    if (Number.isNaN(own)) {
      return false
    }
    if (own !== part) {
      return own > part
    }
  }

  return true
}

// `200000`, `64k` or `1M`, as Claude Code reads its numeric settings; null for anything else.
function tokenCount(text: string | undefined): number | null {
  const found = /^\s*(\d+(?:\.\d+)?)\s*([km]?)\s*$/i.exec(text ?? '')
  if (found === null) {
    return null
  }
  const unit = (found[2] ?? '').toLowerCase()
  const count = Number(found[1]) * (unit === 'k' ? 1_000 : unit === 'm' ? 1_000_000 : 1)

  return count > 0 ? count : null
}

// Whether Claude Code will compact this session itself once it sits idle, and above what
// size: from the release that brought it to this surface, and not where the settings turn it off.
async function idleCompaction($: EngineInterface): Promise<number | null> {
  try {
    const surface = await $.session.surface()
    const since =
      surface === 'terminal' ? IDLE_COMPACT_SINCE : surface === 'desktop' || surface === 'vscode' ? IDLE_COMPACT_SINCE_APPS : null
    const { base } = await $.session.version()
    if (since === null || base === undefined || !isAtLeast(base, since)) {
      return null
    }
    const settings = await $.settings.read()
    if (settings.idleCompaction === false) {
      return null
    }
    return tokenCount(await $.env.get('CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS')) ?? IDLE_COMPACT_MIN_TOKENS
  } catch {
    // An engine that cannot say is taken not to do it.
    return null
  }
}

// About how many tokens of context set automatic compaction off: on most models with a
// window of a million, far below the window. The engine's local estimate; null where it
// gives none, or automatic compaction is off.
async function compactionPoint($: EngineInterface): Promise<number | null> {
  try {
    const { context } = await $.session.usage({ breakdown: 'summary' })
    const found = context.breakdown as { autoCompactThreshold?: number; isAutoCompactEnabled?: boolean } | undefined
    const at = found?.isAutoCompactEnabled === false ? undefined : found?.autoCompactThreshold

    return at !== undefined && at > 0 ? at : null
  } catch {
    return null
  }
}

// What the mod keeps between hooks. A reload starts it over, and reloads fall between turns.
type Live = {
  /** Main-thread turn in flight. */
  isWorking: boolean
  activity: SessionActivity
  /** Main-thread turns finished since the mod loaded. */
  turns: number
  /** Subagents started since the main turn now running, or the last one, began. */
  agents: number
  compaction: Compaction | null
  /** `turns` as the last compaction ended: until a turn follows, the engine has no size of its own. */
  turnsAtCompaction: number | null
  failed: { at: number; request: string } | null
  warm: Warm | null
  warmFailed: { at: number; request: string; reason: string } | null
  idleCompactMin: number | null
  /** Where automatic compaction starts, as last worked out. */
  compactAt: number | null
  /** The request being carried out, and the last one taken up: each is acted on once. */
  carrying: string | null
  /** What was kept before a compaction the app asked for, while that compaction runs. */
  prekept: Archived | null
  /** When a conversation could last not be kept, epoch seconds; null once one was again. */
  archiveFailed: number | null
  notesFailed: { at: number; reason: string } | null
  lastRequest: string | null
  isWatching: boolean
  /** When the note last gave the state, epoch seconds; null before the first note. */
  saidAt: number | null
  /** Looks for a request since the note was last written. */
  looks: number
}

async function say($: EngineInterface, live: Live, state: SessionActivity, since: number | null = null): Promise<void> {
  live.activity = state
  live.looks = 0
  const at = await writeNote($, {
    state,
    turns: live.turns,
    agents: live.agents,
    compact: live.compaction,
    failed: live.failed,
    warm: live.warm,
    warmFailed: live.warmFailed,
    archiveFailed: live.archiveFailed,
    notesFailed: live.notesFailed,
    idleCompactMin: live.idleCompactMin,
    since,
  })
  live.saidAt = at ?? live.saidAt
}

// Keeps a compaction's two sizes. Where the engine recorded none, the context as last
// measured stands for the size before, and the next measure fills in the size after.
async function noteCompaction(
  $: EngineInterface,
  live: Live,
  trigger: string,
  before: number | undefined,
  after: number | undefined,
): Promise<void> {
  try {
    const at = await $.clock.now()
    const held = await read($, figures)
    live.compaction = {
      at: Math.round(at / 1000),
      before: before ?? held?.tokens ?? null,
      after: after ?? null,
      trigger,
      ...(live.carrying === null ? {} : { request: live.carrying }),
    }
    live.failed = null
    // Keeping warm starts counting again from a conversation that moved.
    live.warm = null
    live.warmFailed = null
    live.turnsAtCompaction = live.turns
    // The summarising request read the cache, which keeps it for another lifetime.
    await update($, cache, stats => ({ ...stats, writeAt: at }))
    if (after !== undefined) {
      await update($, figures, kept => (kept === null ? kept : { ...kept, tokens: after }))
    }
    await say($, live, live.activity)
    await writeSnapshot($, live.isWorking, live.compactAt)
  } catch (error) {
    $.ui.log(`cachecue: compaction not noted: ${String(error)}`, { to: 'debug' })
  }
}

// What a compaction's conversation was kept as.
type Archived = { md: string; dir: string; isWhole: boolean }

// The most messages `$.session.messages()` hands over: at that many, older ones may be missing.
const MESSAGES_MOST = 4096

// What the person said in the menu bar app about keeping conversations: null unless they
// turned it on. Asked before the conversation is so much as read.
async function keeping($: EngineInterface): Promise<{ home: string; isMasking: boolean; isLearning: boolean } | null> {
  const home = await $.env.get('HOME')
  const told = `${home}/${ARCHIVE_DIR}/${SETTINGS_FILE}`
  // No such file, nothing kept: the menu bar app writes it when the person says so.
  if (home === undefined || !(await $.fs.exists(told))) {
    return null
  }
  const { isOn, isMasking, isLearning } = readSettings(await $.fs.read(told))

  return isOn ? { home, isMasking, isLearning } : null
}

async function archiveEntries($: EngineInterface, dir: string): Promise<Entry[]> {
  const path = `${dir}/${INDEX_FILE}`

  return (await $.fs.exists(path)) ? readEntries(await $.fs.read(path)) : []
}

// One copy as it stands on the disk, its parts in order, or null where it cannot be read
// (compressed since, moved to the Trash, damaged): what was in it is then written again.
async function copyAt($: EngineInterface, dir: string, stem: string, parts: number): Promise<(string | Ref)[] | null> {
  try {
    const texts: string[] = []
    for (let part = 1; part <= parts; part += 1) {
      const path = `${dir}/${partName(stem, part, 'jsonl')}`
      // The word-for-word copy may be in fewer parts than the readable one.
      if (part > 1 && !(await $.fs.exists(path))) {
        break
      }
      texts.push(await $.fs.read(path))
    }

    return readCopy(texts)
  } catch {
    return null
  }
}

const stemOf = (entry: Entry): string => entry.jsonl.replace(/\.jsonl$/, '')

// The last copy and those it points to, by name: what a new copy need not write again.
async function copiesBefore($: EngineInterface, dir: string, entries: Entry[]): Promise<Map<string, (string | Ref)[]>> {
  const copies = new Map<string, (string | Ref)[]>()
  const last = entries.at(-1)
  const kept = last === undefined ? null : await copyAt($, dir, stemOf(last), last.parts ?? 1)
  if (last === undefined || kept === null) {
    return copies
  }
  copies.set(stemOf(last), kept)
  for (const stem of new Set(kept.flatMap(line => (typeof line === 'string' ? [] : [line.ref])))) {
    const entry = entries.find(found => stemOf(found) === stem)
    const older = entry === undefined ? null : await copyAt($, dir, stem, entry.parts ?? 1)
    if (older !== null) {
      copies.set(stem, older)
    }
  }

  return copies
}

// Writes a file and reads it back: one that does not hold what was written was not kept.
async function writeChecked($: EngineInterface, path: string, text: string): Promise<void> {
  await $.fs.write(path, text)
  if ((await $.fs.read(path)) !== text) {
    throw new Error(`not on the disk as written: ${path}`)
  }
}

// Keeps the conversation a compaction is about to summarize: every message and every tool
// call, as the model read them. What the session's last copy already holds, letter for
// letter, is pointed to and not written again; no copy is ever written over. Answers where it
// was kept, or null where the person has not turned keeping on in the menu bar app, or it
// could not be written, which the note then says. It never fails the compaction it runs before.
async function archive(
  $: EngineInterface,
  live: Live,
  messages: readonly SessionMessage[],
  trigger: string,
  isWhole = true,
): Promise<Archived | null> {
  try {
    const told = await keeping($)
    if (told === null || messages.length === 0) {
      live.archiveFailed = null

      return null
    }
    const { home, isMasking } = told
    const id = await $.session.id()
    const cwd = (await $.session.root()) ?? ''
    const dir = `${home}/${ARCHIVE_DIR}/${projectFolder(cwd)}/${id}`
    const tally = { masked: 0 }
    const rows = toRows(messages, isMasking, tally)
    const lines = rows.map(row => JSON.stringify(row))
    const entries = await archiveEntries($, dir)
    const copies = await copiesBefore($, dir, entries)
    // An ahead-of-time compaction and the one that follows it may be handed the same conversation.
    const last = entries.at(-1)
    if (last !== undefined && isSame(lines, copies.get(stemOf(last)), copies)) {
      if (last.trigger === 'precompute' && trigger !== 'precompute' && last.then === undefined) {
        last.then = trigger
        await $.fs.write(`${dir}/${INDEX_FILE}`, indexText(id, cwd, entries))
      }
      live.archiveFailed = null

      return { md: `${dir}/${last.md}`, dir, isWhole }
    }
    const refs = placesOf(lines, copies)
    const { base } = await $.session.version()
    // Example: `2026-12-26T14-32-05Z-manual`. A name already taken (two compactions in one
    // second) moves on a second, so that neither copy is written over the other.
    let moment = await $.clock.now()
    let at = ''
    let stem = ''
    for (;;) {
      at = `${new Date(moment).toISOString().slice(0, 19)}Z`
      stem = `${at.replace(/:/g, '-')}-${trigger}`
      if (!entries.some(entry => entry.md === `${stem}.md`) && !(await $.fs.exists(`${dir}/${stem}.md`)) && !(await $.fs.exists(`${dir}/${stem}.jsonl`))) {
        break
      }
      moment += 1000
    }
    const heading = { id, cwd, at, trigger, version: base ?? '', masked: tally.masked, ...(isWhole ? {} : { isCut: true }) }
    // One file holds 4 MiB at most: a longer conversation is kept as several, in order.
    const word = inParts([firstLine(heading, rows.length), ...lines.map((line, index) => (refs[index] == null ? line : JSON.stringify(refs[index])))])
    const readable = inParts(markdownLines(rows, heading, refs).map(wellFormed))
    for (const [index, text] of word.entries()) {
      await writeChecked($, `${dir}/${partName(stem, index + 1, 'jsonl')}`, `${text}\n`)
    }
    for (const [index, text] of readable.entries()) {
      const others = readable.map((_, part) => partName(stem, part + 1, 'md')).join(', ')
      const note = readable.length > 1 ? `> Part ${index + 1} of ${readable.length} of one conversation, in order: ${others}\n\n` : ''
      await writeChecked($, `${dir}/${partName(stem, index + 1, 'md')}`, note + text)
    }
    const parts = Math.max(word.length, readable.length)
    const uses = [...new Set(refs.flatMap(ref => (ref === null ? [] : [ref.ref])))]
    // Read again: another compaction may have added its line while these files were written.
    const listed = await archiveEntries($, dir)
    listed.push({
      at,
      trigger,
      messages: rows.length,
      masked: tally.masked,
      md: `${stem}.md`,
      jsonl: `${stem}.jsonl`,
      ...(parts > 1 ? { parts } : {}),
      ...(uses.length === 0 ? {} : { uses }),
    })
    await $.fs.write(`${dir}/${INDEX_FILE}`, indexText(id, cwd, listed))
    live.archiveFailed = null

    return { md: `${dir}/${stem}.md`, dir, isWhole }
  } catch (error) {
    $.ui.log(`cachecue: conversation not kept: ${String(error)}`, { to: 'debug' })
    live.archiveFailed = Math.round((await $.clock.now()) / 1000)

    return null
  }
}

// Whether a copy, followed to where its messages are, is this very conversation.
function isSame(lines: readonly string[], kept: (string | Ref)[] | undefined, copies: ReadonlyMap<string, (string | Ref)[]>): boolean {
  return (
    kept !== undefined &&
    kept.length === lines.length &&
    kept.every((line, index) => (typeof line === 'string' ? line : copies.get(line.ref)?.[line.n - 1]) === lines[index])
  )
}

// The newest whole version of a project's notes. A version cut short is passed over for the one before.
async function newestNotes($: EngineInterface, folder: string): Promise<MemoryNote[]> {
  if (!(await $.fs.exists(folder))) {
    return []
  }
  const names = (await $.fs.list(folder)).map(entry => entry.name).filter(name => name.endsWith('.json'))
  for (const name of names.sort().reverse()) {
    const notes = readNotes(await $.fs.read(`${folder}/${name}`).catch(() => ''))
    if (notes !== null) {
      return notes
    }
  }

  return []
}

// Picks what a later session should know out of the summary that just took the conversation's
// place, where the person turned that on: one small request through Claude Code, off to the
// side of the session. The summary goes where the session itself goes and nowhere else.
async function learn($: EngineInterface, live: Live, messages: readonly SessionMessage[], source: string): Promise<void> {
  try {
    const told = await keeping($)
    const summary = summaryText(messages)
    if (told === null || !told.isLearning || summary === '') {
      return
    }
    const cwd = (await $.session.root()) ?? ''
    const folder = `${told.home}/${MEMORY_DIR}/${memoryFolder(cwd)}`
    const reply = await $.model.complete({
      model: NOTES_MODEL,
      prompt: askText(summary, await newestNotes($, folder)),
      maxTokens: NOTES_TOKENS,
      timeoutMs: NOTES_TIMEOUT_MS,
    })
    const learned = reply.isAnswered ? readAnswer(reply.text) : null
    if (learned === null) {
      throw new Error(reply.isAnswered ? 'unreadable' : reply.reason)
    }
    // Read again: another session of the project, or the person, may have changed the list meanwhile.
    const at = new Date(await $.clock.now()).toISOString()
    const notes = withLearned(await newestNotes($, folder), learned, at, source)
    if (notes !== null) {
      const name = `${at.replace(/[:.]/g, '-')}-${(await $.session.id()).slice(0, 8)}.json`
      await writeChecked($, `${folder}/${name}`, notesText(cwd, at, notes))
    }
    live.notesFailed = null
  } catch (error) {
    $.ui.log(`cachecue: notes not taken: ${String(error)}`, { to: 'debug' })
    live.notesFailed = { at: Math.round((await $.clock.now()) / 1000), reason: error instanceof Error ? error.message.slice(0, 80) : 'unknown' }
  }
  await say($, live, live.activity, live.saidAt)
}

// Adds a compaction's two sizes to its line of the index, once they are known.
async function noteSizes($: EngineInterface, kept: Archived, before: number | undefined, after: number | undefined): Promise<void> {
  try {
    const entries = await archiveEntries($, kept.dir)
    const entry = entries.find(found => `${kept.dir}/${found.md}` === kept.md)
    if (entry === undefined || (before === undefined && after === undefined)) {
      return
    }
    if (before !== undefined) {
      entry.tokens_before = before
    }
    if (after !== undefined) {
      entry.tokens_after = after
    }
    await $.fs.write(`${kept.dir}/${INDEX_FILE}`, indexText(await $.session.id(), (await $.session.root()) ?? '', entries))
  } catch (error) {
    $.ui.log(`cachecue: sizes not added to the archive's index: ${String(error)}`, { to: 'debug' })
  }
}

// The main conversation as it stands, kept before a compaction the mod itself starts.
// Where keeping is off the conversation is not read at all.
async function keepBefore($: EngineInterface, live: Live): Promise<Archived | null> {
  try {
    if ((await keeping($)) === null) {
      return null
    }
    const messages = await $.session.messages()
    if (!Array.isArray(messages)) {
      return null
    }

    return await archive($, live, messages, 'plugin', messages.length < MESSAGES_MOST)
  } catch {
    return null
  }
}

// Compacts the conversation because the menu bar app asked: the person turned that on
// for this session there. `$.session.compact` is the direct call; a session with no
// interface of its own (the desktop app's) refuses it and runs the command instead.
async function compactFor($: EngineInterface, live: Live, request: string, instructions?: string): Promise<void> {
  live.carrying = request
  try {
    let direct: Awaited<ReturnType<typeof $.session.compact>> | null = null
    // The mod's own call does not come through its own hook: what the hook would keep is
    // kept here. Run as a command instead, the hook finds the same conversation already kept.
    const kept = await keepBefore($, live)
    live.prekept = kept
    try {
      direct = await $.session.compact(instructions === undefined ? undefined : { instructions })
    } catch {
      await $.command.run({ command: 'compact', ...(instructions === undefined ? {} : { args: instructions }) })
    }
    if (direct !== null && direct.skip === undefined) {
      await noteCompaction($, live, 'plugin', direct.tokensBefore, direct.tokensAfter)
      if (kept !== null) {
        await noteSizes($, kept, direct.tokensBefore, direct.tokensAfter)
        // Goes to the model with the next turn, as a reminder under the plugin's name.
        await $.session.append({ message: { type: 'user', content: [{ type: 'text', text: pointerText(kept.md) }] } })
        void learn($, live, direct.messages ?? [], kept.md)
      }
    }
  } catch (error) {
    $.ui.log(`cachecue: compaction asked for did not run: ${String(error)}`, { to: 'debug' })
  }
  // Run as a command, a compaction that stood came through the `session.compact` hook.
  if (live.compaction?.request !== request) {
    live.failed = { at: Math.round((await $.clock.now()) / 1000), request }
    await say($, live, live.activity)
  }
  live.prekept = null
  live.carrying = null
}

// Keeps the cache warm because the menu bar app asked: the person chose that for this
// session there. A fork of the conversation as last sent reads the whole prefix from the
// cache and is never added to the conversation; only a read that the cache served counts.
async function warmFor($: EngineInterface, live: Live, request: string): Promise<void> {
  live.carrying = request
  const now = await $.clock.now()
  const at = Math.round(now / 1000)
  try {
    const reply = await $.model.fork({ prompt: WARM_PROMPT })
    const read = reply.isAnswered ? reply.usage.cache_read_input_tokens : 0
    if (read > 0) {
      live.warm = { at, request, read, count: (live.warm?.count ?? 0) + 1 }
      live.warmFailed = null
      // The read keeps the cache for another lifetime from now.
      await update($, cache, stats => ({ ...stats, writeAt: now }))
    } else {
      // Answered with nothing read, the cache had already gone: the whole prefix was written again.
      live.warmFailed = { at, request, reason: reply.isAnswered ? 'cold' : reply.reason }
    }
  } catch (error) {
    live.warmFailed = { at, request, reason: 'unavailable' }
    $.ui.log(`cachecue: keeping warm did not run: ${String(error)}`, { to: 'debug' })
  }
  await say($, live, live.activity)
  live.carrying = null
}

function watchRequests($: EngineInterface, live: Live): void {
  if (live.isWatching) {
    return
  }
  live.isWatching = true
  $.clock.every(REQUEST_POLL_MS, () => {
    // Nothing can be compacted while a turn runs, or while one compaction is under way.
    if (live.isWorking || live.carrying !== null) {
      return
    }
    void (async () => {
      try {
        // The same note again, with only its `seen` moved: the state is as old as it was.
        live.looks += 1
        if (live.looks >= PULSE_EVERY && live.saidAt !== null) {
          await say($, live, live.activity, live.saidAt)
        }
        const request = await pendingRequest($)
        if (request !== null && request.id !== live.lastRequest) {
          live.lastRequest = request.id
          if (request.action === 'warm') {
            await warmFor($, live, request.id)
          } else {
            await compactFor($, live, request.id, request.instructions)
          }
        }
      } catch (error) {
        $.ui.log(`cachecue: request not read: ${String(error)}`, { to: 'debug' })
      }
    })()
  })
}

export const register: Register = on => {
  const live: Live = {
    isWorking: false,
    activity: 'idle',
    turns: 0,
    agents: 0,
    compaction: null,
    turnsAtCompaction: null,
    failed: null,
    warm: null,
    warmFailed: null,
    idleCompactMin: null,
    compactAt: null,
    carrying: null,
    prekept: null,
    archiveFailed: null,
    notesFailed: null,
    lastRequest: null,
    isWatching: false,
    saidAt: null,
    looks: 0,
  }

  on('session.start', async ($, e, next) => {
    watchRequests($, live)
    live.idleCompactMin = await idleCompaction($)
    live.compactAt = await compactionPoint($)
    // What the engine holds as the mod loads is its last reading, of unknown age:
    // keep the time of one the mod itself saw arrive, when it is the same reading.
    const loaded = toFigures(await $.session.usage(), null)
    await update($, figures, held =>
      held !== null && JSON.stringify(held.limits) === JSON.stringify(loaded.limits)
        ? { ...loaded, measuredAt: held.measuredAt }
        : loaded,
    )

    // Loaded mid-session, the last turn's hit rate is still on the live window.
    const stats = await read($, cache)
    // What a mod older than 0.12.0 stored has no split of the turn's tokens: read it again.
    if (stats.turnTotal === 0 || stats.turnWrite === undefined) {
      const { context } = await $.session.usage({ breakdown: 'summary' })
      const last = context.breakdown?.apiUsage
      if (last) {
        await update($, cache, held => ({
          ...held,
          turnRead: last.cache_read_input_tokens,
          turnTotal: inputTokens(last),
          turnOutput: last.output_tokens,
          turnWrite: last.cache_creation_input_tokens,
          turnInput: last.input_tokens,
        }))
      }
    }

    return next(e)
  })

  on('session.measure', async ($, e, next) => {
    const at = await $.clock.now()
    const measured = toFigures(e, at)
    // Right after a compaction the engine has no size to give until the next response
    // arrives: the size the compaction itself reported stands, not a nought.
    const known = live.turnsAtCompaction === live.turns ? live.compaction?.after : null
    await update($, figures, () =>
      measured.tokens === undefined && known != null ? { ...measured, tokens: known } : measured,
    )
    // The first measure after a compaction says how small the conversation became.
    if (live.compaction !== null && live.compaction.after === null && e.context.tokens !== undefined) {
      live.compaction = { ...live.compaction, after: e.context.tokens }
      await say($, live, live.activity)
    }
    await writeSnapshot($, live.isWorking, live.compactAt)

    return next(e)
  })

  on('turn.start', async ($, e, next) => {
    // A subagent's turn is not the main conversation's: Claude Code 2.1.299 began telling
    // plugins of those too, and only the main turn's end would ever mark the session idle.
    // Read through a cast, since the builds before 2.1.299 do not declare the field.
    if ((e as { agentId?: string }).agentId === undefined) {
      live.isWorking = true
      live.agents = 0
      await say($, live, 'running')
      await writeSnapshot($, true, live.compactAt)
    }

    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    // A subagent's turn is not the main conversation's.
    if (e.agentId === undefined) {
      const usage = e.usage
      // An interrupted turn ends with no usage to count, and ends all the same.
      if (usage !== undefined) {
        const at = await $.clock.now()
        const total = inputTokens(usage)
        await update($, cache, held => ({
          turnRead: usage.cache_read_input_tokens,
          turnTotal: total,
          sumRead: held.sumRead + usage.cache_read_input_tokens,
          sumTotal: held.sumTotal + total,
          turnOutput: usage.output_tokens,
          turnWrite: usage.cache_creation_input_tokens,
          turnInput: usage.input_tokens,
          writeAt: usage.cache_creation_input_tokens > 0 ? at : held.writeAt,
        }))
        live.turns += 1
      }
      live.warm = null
      live.warmFailed = null
      // `/config` may have turned Claude Code's idle compaction on or off since.
      live.idleCompactMin = await idleCompaction($)
      // `/autocompact` or a change of model may have moved it.
      live.compactAt = await compactionPoint($)
      live.isWorking = false
      await say($, live, 'idle')
      await writeSnapshot($, false, live.compactAt)
    }

    return next(e)
  })

  // How many subagents a turn starts, since a turn that fans out is where a limit goes
  // fastest. Only counted: the spawn itself is handed on as it came.
  on('agent.spawn', async ($, e, next) => {
    live.agents += 1
    await say($, live, live.activity, live.saidAt)

    return next(e)
  })

  // Every compaction of the main conversation, whoever asked for it. The event carries the
  // conversation itself: it is handed on untouched, and only its two sizes are kept. Where
  // the person turned keeping on in the menu bar app, it is first saved on this Mac, and
  // one line after the summary says where. A summary computed ahead of time gets the line
  // as well: it is kept for the compaction that comes, and if this hook hears that one too
  // the line is replaced, not doubled. Nothing after `next` may fail: the `.catch` below
  // would run the compaction a second time.
  on('session.compact', async ($, e, next) => {
    const isMain = e.agentId === undefined
    // A compaction the app asked for, run as a command, comes through here with the
    // conversation already kept: a whole copy is not made twice.
    const before = live.carrying === null ? null : live.prekept
    const kept = !isMain ? null : before !== null && before.isWhole ? before : await archive($, live, e.messages, e.trigger)
    const result = await next(e)
    if (!isMain || result.skip !== undefined) {
      return result
    }
    // Computed ahead of time, a summary stands only once the compaction that uses it comes.
    if (e.trigger !== 'precompute') {
      await noteCompaction($, live, e.trigger, result.tokensBefore, result.tokensAfter)
    }
    if (kept === null) {
      // A conversation that could not be kept is said, not passed over.
      if (live.archiveFailed !== null) {
        await say($, live, live.activity, live.saidAt)
      }

      return result
    }
    if (e.trigger !== 'precompute') {
      void learn($, live, result.messages ?? [], kept.md)
    }
    await noteSizes($, kept, result.tokensBefore, result.tokensAfter)
    try {
      return { ...result, messages: withPointer(result.messages, kept.md) }
    } catch {
      return result
    }
  }).catch((_, e, next) => next(e))

  // A session starting afresh is given the project's notes, as text beside its first message;
  // one resumed has them already. Where that is off, nothing is read.
  on('classic.SessionStart', async ($, e, next) => {
    const result = await next(e)
    if (!GIVEN_AT.includes(e.source)) {
      return result
    }
    try {
      const told = await keeping($)
      if (told === null || !told.isLearning) {
        return result
      }
      const folder = `${told.home}/${MEMORY_DIR}/${memoryFolder((await $.session.root()) ?? '')}`
      const given = givenText(await newestNotes($, folder), folder)

      return given === null ? result : { ...result, additionalContext: [...(result.additionalContext ?? []), given] }
    } catch (error) {
      $.ui.log(`cachecue: notes not given: ${String(error)}`, { to: 'debug' })

      return result
    }
  }).catch((_, e, next) => next(e))

  // Claude Code's own notifications say when it is the person's move.
  on('classic.Notification', async ($, e, next) => {
    if (WAITING_ON.includes(e.notification_type)) {
      await say($, live, 'waiting')
    }

    return next(e)
    // Whatever goes wrong here, the notification itself must still go out.
  }).catch((_, e, next) => next(e))
}
