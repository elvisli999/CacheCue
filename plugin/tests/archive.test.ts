import { expect, mock, test } from 'claude-code/testing'
import type { On, SessionMessage } from 'claude-code'

import { PART_MAX, POINTER_MARK, inParts, maskSecrets, partName, placesOf, projectFolder, readCopy, readEntries, utf8Bytes, wellFormed, withPointer } from '../hooks/archive'
import type { Ref } from '../hooks/archive'
import { MEMORY_MARK, NOTES_KEPT, givenText, memoryFolder, readAnswer, readNotes, withLearned } from '../hooks/memory'
import type { Note } from '../hooks/memory'

const START = Date.parse('2026-10-11T12:00:00Z')
const MINUTE = 60_000
const ARCHIVE = '/Users/t/Library/Application Support/CacheCue/archive'
const KEPT = `${ARCHIVE}/project/s1`
const TOKEN = `ghp_${'a1B2'.repeat(9)}`

// A conversation with a tool call in it: the result sits on the call and on the message
// that carried it back.
const TALK: SessionMessage[] = [
  { role: 'user', text: 'Rename the helper.', toolUses: [] },
  {
    role: 'assistant',
    text: 'Reading it first.',
    toolUses: [
      { tool_use_id: 'u1', tool: 'Read', input: { file_path: '/Users/t/project/helper.ts' }, text: `export const key = "${TOKEN}"` },
      { tool_use_id: 'u2', tool: 'Bash', input: { command: 'npm test\necho done' }, text: 'ok' },
      { tool_use_id: 'u3', tool: 'Edit', input: { file_path: '/Users/t/project/helper.ts', old_string: 'a', new_string: 'b' }, text: 'edited' },
    ],
  },
  {
    role: 'user',
    text: '',
    toolUses: [],
    toolResults: [{ tool_use_id: 'u1', text: `export const key = "${TOKEN}"`, isError: false }],
  },
]

// The engine beneath the mod, with a disk that remembers what was written.
const host = (on: On, files: Map<string, string>, order: string[] = [], isDiskFull = false) => {
  mock.env(on, { HOME: '/Users/t' })
  on('session.id', () => ({ value: 's1' }))
  on('session.root', () => ({ value: '/Users/t/project' }))
  on('session.model', () => ({ value: 'claude-opus-5-5' }))
  on('session.surface', () => ({ value: 'terminal' }))
  on('session.version', () => ({ value: { version: '2.1.358', base: '2.1.358', builtAt: '2026-12-24T00:00:00Z' } }))
  on('settings.read', () => ({ value: {} }))
  on('session.usage', () => ({
    value: { startedAt: START, context: { tokens: 310_000, window: 1_000_000, percent: 31 }, rateLimits: [], cost: { usd: 1 } },
  }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('fs.exists', (_, e) => ({ value: files.has(e.path) || [...files.keys()].some(path => path.startsWith(`${e.path}/`)) }))
  on('fs.read', (_, e) => ({ value: files.get(e.path) ?? '' }))
  on('fs.list', (_, e) => ({
    value: [...files.keys()]
      .filter(path => path.startsWith(`${e.path}/`))
      .map(path => ({ name: path.slice((e.path ?? '').length + 1), kind: 'file' as const, size: 1, mtimeMs: 0, isLink: false })),
  }))
  on('fs.write', (_, e) => {
    if (isDiskFull && e.path.startsWith(KEPT)) {
      throw new Error('disk full')
    }
    // The engine's own limit on one write.
    if (utf8Bytes(e.text) > 4 * 1024 * 1024) {
      throw new Error('over 4 MiB')
    }
    files.set(e.path, e.text)
    order.push(e.path)

    return { value: undefined }
  })
}

const START_INPUT = { cwd: '/tmp', surface: 'terminal', isInteractive: true } as const
const SUMMARY: SessionMessage[] = [{ role: 'user', text: 'summary', toolUses: [] }]
const keeping = (over: Record<string, unknown> = {}) =>
  new Map([[`${ARCHIVE}/archive.json`, JSON.stringify({ v: 1, on: true, redact: true, ...over })]])
const kept = (files: Map<string, string>, ending: string) => [...files.keys()].filter(path => path.startsWith(KEPT) && path.endsWith(ending))

test('keeps nothing of the conversation where the menu bar app has left no word', async ($, on) => {
  mock.clock(on, { now: START })
  const files = new Map<string, string>()
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY }))
  await $.session.start(START_INPUT)
  const result = await $.session.compact({ trigger: 'manual', messages: TALK })

  expect(kept(files, '')).toEqual([])
  expect(result.messages).toEqual(SUMMARY)
})

test('keeps nothing once the person has turned keeping off again', async ($, on) => {
  mock.clock(on, { now: START })
  const files = keeping({ on: false })
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY }))
  await $.session.start(START_INPUT)
  const result = await $.session.compact({ trigger: 'manual', messages: TALK })

  expect(kept(files, '')).toEqual([])
  expect(result.messages).toEqual(SUMMARY)
})

test('with keeping on, the conversation is saved before the summary is made and one line after it says where', async ($, on) => {
  mock.clock(on, { now: START })
  const files = keeping()
  const order: string[] = []
  host(on, files, order)
  on('session.compact', () => {
    order.push('summary')

    return { messages: SUMMARY, tokensBefore: 310_000, tokensAfter: 24_000 }
  })
  await $.session.start(START_INPUT)
  const result = await $.session.compact({ trigger: 'manual', messages: TALK })

  const md = `${KEPT}/2026-10-11T12-00-00Z-manual.md`
  // Both copies are on disk before the summarizer is asked for anything.
  expect(order.indexOf(md)).toBeGreaterThanOrEqual(0)
  expect(order.indexOf(md)).toBeLessThan(order.indexOf('summary'))
  expect(order.indexOf(`${KEPT}/2026-10-11T12-00-00Z-manual.jsonl`)).toBeLessThan(order.indexOf('summary'))

  const readable = files.get(md) ?? ''
  expect(readable).toContain('Rename the helper.')
  expect(readable).toContain('## Files changed')
  expect(readable).toContain('- `/Users/t/project/helper.ts`')
  expect(readable).toContain('- `npm test`')
  // The token is masked, in the result as in everything else.
  expect(readable).not.toContain(TOKEN)
  expect(readable).toContain('[redacted:github]')

  // Word for word: a first line saying what follows, then one message a line. The result a
  // user message only carried back is kept once, on its call.
  const lines = (files.get(`${KEPT}/2026-10-11T12-00-00Z-manual.jsonl`) ?? '').trim().split('\n')
  expect(JSON.parse(lines[0] ?? '{}')).toMatchObject({ kind: 'cachecue-archive', session_id: 's1', trigger: 'manual', messages: 2, masked: 1 })
  expect(lines).toHaveLength(3)
  expect(JSON.parse(lines[2] ?? '{}').tools).toHaveLength(3)

  expect(JSON.parse(files.get(`${KEPT}/index.json`) ?? '{}')).toMatchObject({
    session_id: 's1',
    compactions: [{ trigger: 'manual', messages: 2, masked: 1, md: '2026-10-11T12-00-00Z-manual.md', tokens_before: 310_000, tokens_after: 24_000 }],
  })

  expect(result.messages).toHaveLength(2)
  expect(result.messages?.[0]).toEqual(SUMMARY[0])
  expect(result.messages?.[1]?.text.startsWith(POINTER_MARK)).toBe(true)
  expect(result.messages?.[1]?.text).toContain(md)
})

test('with masking turned off the conversation is kept exactly as it was', async ($, on) => {
  mock.clock(on, { now: START })
  const files = keeping({ redact: false })
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY }))
  await $.session.start(START_INPUT)
  await $.session.compact({ trigger: 'manual', messages: TALK })

  expect(files.get(`${KEPT}/2026-10-11T12-00-00Z-manual.md`)).toContain(TOKEN)
})

test('a summary made ahead of time keeps the conversation and carries the line; the compaction that follows keeps neither twice', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping()
  host(on, files)
  // The engine hands back what was kept ahead of time when the compaction comes.
  let prepared: SessionMessage[] | null = null
  on('session.compact', () => ({ messages: prepared ?? SUMMARY }))
  await $.session.start(START_INPUT)
  const ahead = await $.session.compact({ trigger: 'precompute', messages: TALK })
  expect(ahead.messages).toHaveLength(2)
  expect(ahead.messages?.[1]?.text).toContain('2026-10-11T12-00-00Z-precompute.md')
  expect(kept(files, '.md')).toEqual([`${KEPT}/2026-10-11T12-00-00Z-precompute.md`])
  // A summary not yet in place is not a compaction that happened.
  expect(JSON.parse(files.get('/Users/t/Library/Caches/CacheCue/s1.state.json') ?? '{}')).not.toHaveProperty('compact')

  await clock.advance(MINUTE)
  prepared = [...(ahead.messages ?? [])]
  const result = await $.session.compact({ trigger: 'auto', messages: TALK })
  expect(kept(files, '.md')).toHaveLength(1)
  // One line, naming the copy that was already there.
  expect(result.messages).toHaveLength(2)
  expect(result.messages?.at(-1)?.text).toContain('2026-10-11T12-00-00Z-precompute.md')
  prepared = null

  // A conversation that has moved on since is another one, kept beside the first.
  await clock.advance(MINUTE)
  await $.session.compact({ trigger: 'auto', messages: [...TALK, { role: 'user', text: 'And the tests.', toolUses: [] }] })
  expect(kept(files, '.md')).toHaveLength(2)
  expect(JSON.parse(files.get(`${KEPT}/index.json`) ?? '{}').compactions).toHaveLength(2)
})

// The conversation a copy holds, its pointers followed: what anyone reading it back would get.
const restored = (files: Map<string, string>, stem: string): string[] => {
  const copy = (name: string): (string | Ref)[] => {
    const parts = [files.get(`${KEPT}/${name}.jsonl`) ?? '']
    for (let part = 2; files.has(`${KEPT}/${name}.part${part}.jsonl`); part += 1) {
      parts.push(files.get(`${KEPT}/${name}.part${part}.jsonl`) ?? '')
    }

    return readCopy(parts)
  }

  return copy(stem).map(line => {
    const held = typeof line === 'string' ? line : copy(line.ref)[line.n - 1]
    if (typeof held !== 'string') {
      throw new Error('a pointer that leads nowhere')
    }

    return held
  })
}
const listed = (files: Map<string, string>) => readEntries(files.get(`${KEPT}/index.json`) ?? '{}')

test('a later copy points to what the last one holds, writes the rest, and leaves the last one as it was', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping()
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY, tokensBefore: 310_000, tokensAfter: 24_000 }))
  await $.session.start(START_INPUT)
  const long = 'A message long enough to be worth pointing to. '.repeat(8)
  const running = { tool_use_id: 'u9', tool: 'Bash', input: { command: 'npm run build' } }
  // Made ahead of time while a tool still runs: its result is not there yet.
  const ahead: SessionMessage[] = [
    { role: 'user', text: `one ${long}`, toolUses: [] },
    { role: 'assistant', text: `two ${long}`, toolUses: [running] },
  ]
  await $.session.compact({ trigger: 'precompute', messages: ahead })
  const first = new Map([...files].filter(([path]) => path.startsWith(KEPT) && !path.endsWith('index.json')))

  await clock.advance(MINUTE)
  const after: SessionMessage[] = [
    { role: 'user', text: `one ${long}`, toolUses: [] },
    { role: 'assistant', text: `two ${long}`, toolUses: [{ ...running, text: 'built' }] },
    { role: 'user', text: `three ${long}`, toolUses: [] },
  ]
  await $.session.compact({ trigger: 'auto', messages: after })

  // Nothing already written is touched.
  for (const [path, text] of first) {
    expect(files.get(path)).toBe(text)
  }
  const word = files.get(`${KEPT}/2026-10-11T12-01-00Z-auto.jsonl`) ?? ''
  expect(word).toContain('{"ref":"2026-10-11T12-00-00Z-precompute","n":1}')
  expect(word).not.toContain('one A message')
  const back = restored(files, '2026-10-11T12-01-00Z-auto').map(line => JSON.parse(line))
  expect(back.map(row => row.text)).toEqual(after.map(message => message.text))
  // The call that had no result ahead of time is written again, with it.
  expect(back[1].tools[0].text).toBe('built')
  const readable = files.get(`${KEPT}/2026-10-11T12-01-00Z-auto.md`) ?? ''
  expect(readable).toContain('*Messages 1: saved already in `2026-10-11T12-00-00Z-precompute.md`, as messages 1 there.*')
  expect(readable).toContain('built')
  expect(listed(files).map(entry => entry.uses)).toEqual([undefined, ['2026-10-11T12-00-00Z-precompute']])

  // A third copy points to the copies that hold the text, never to one that points on.
  await clock.advance(MINUTE)
  await $.session.compact({ trigger: 'manual', messages: [...after, { role: 'user', text: `four ${long}`, toolUses: [] }] })
  expect(restored(files, '2026-10-11T12-02-00Z-manual').map(line => JSON.parse(line).text)).toEqual([...after.map(message => message.text), `four ${long}`])
  expect(listed(files).at(-1)?.uses).toEqual(['2026-10-11T12-00-00Z-precompute', '2026-10-11T12-01-00Z-auto'])
})

test('where the last copy is gone or damaged, or the index is, the conversation is written whole', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping()
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY }))
  await $.session.start(START_INPUT)
  const long = 'word '.repeat(60)
  const say = (count: number): SessionMessage[] => Array.from({ length: count }, (_, index) => ({ role: 'user', text: `${index} ${long}`, toolUses: [] }))
  const breaks: ((path: string) => void)[] = [
    path => files.delete(path),
    path => files.set(path, (files.get(path) ?? '').slice(0, -90)),
    () => files.set(`${KEPT}/index.json`, '{"v":1,"compac'),
  ]
  let count = 1
  for (const damage of breaks) {
    await $.session.compact({ trigger: 'auto', messages: say(count) })
    damage(kept(files, '.jsonl').sort().at(-1) ?? '')
    await clock.advance(MINUTE)
    count += 1
    await $.session.compact({ trigger: 'auto', messages: say(count) })
    const newest = kept(files, '.jsonl').sort().at(-1) ?? ''
    expect(files.get(newest)).not.toContain('"ref"')
    expect(readCopy([files.get(newest) ?? ''])).toHaveLength(count)
    await clock.advance(MINUTE)
    count += 1
  }
})

test('a copy that does not read back as written is not counted as kept, and the note says so until one is', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping()
  let isFailing = true
  // A disk that hands back less than it was given.
  const disk = {
    has: (path: string) => files.has(path),
    keys: () => files.keys(),
    set: (path: string, text: string) => files.set(path, text),
    get: (path: string) => (isFailing && path.endsWith('.md') ? 'cut sh' : files.get(path)),
  }
  host(on, disk as unknown as Map<string, string>)
  on('session.compact', () => ({ messages: SUMMARY }))
  await $.session.start(START_INPUT)
  const result = await $.session.compact({ trigger: 'manual', messages: TALK })
  const state = () => JSON.parse(files.get('/Users/t/Library/Caches/CacheCue/s1.state.json') ?? '{}')

  expect(result.messages).toEqual(SUMMARY)
  expect(listed(files)).toHaveLength(0)
  expect(state().archive_failed).toEqual({ at: START / 1000 })

  isFailing = false
  await clock.advance(MINUTE)
  await $.session.compact({ trigger: 'manual', messages: TALK })
  expect(listed(files)).toHaveLength(1)
  expect(state()).not.toHaveProperty('archive_failed')
})

test('a message is pointed to only where the text is the same to the letter', () => {
  const line = JSON.stringify({ role: 'user', text: 'x'.repeat(100) })
  const copies = new Map([['a', [line, { ref: 'b', n: 1 }]]])
  expect(placesOf([line, `${line} `, '{"role":"user","text":"short"}'], copies)).toEqual([{ ref: 'a', n: 1 }, null, null])
  // Emoji at a cut stay whole; half of one becomes a mark a file can hold.
  const parts = inParts(['😀'.repeat(100)], 90)
  expect(parts.join('')).toBe('😀'.repeat(100))
  expect(parts.every(part => wellFormed(part) === part)).toBe(true)
  expect(wellFormed('a\ud83d b')).toBe('a\ufffd b')
})

const LONG_SUMMARY: SessionMessage[] = [{ role: 'user', text: `The person wants pnpm. ${'More of the summary. '.repeat(40)}`, toolUses: [] }]
const MEMORY = `/Users/t/Library/Application Support/CacheCue/memory/${memoryFolder('/Users/t/project')}`
const answer = (text: string) => ({
  value: { isAnswered: true as const, text, usage: { input_tokens: 10, output_tokens: 5, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 } },
})

test('with notes on, one small request picks them from the summary, and the next session starts with them', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping({ notes: true })
  host(on, files)
  const asked: { model: string; prompt: string }[] = []
  on('model.complete', (_, e) => {
    asked.push({ model: e.model, prompt: JSON.stringify(e.prompt) })

    return answer(`Sure:\n{"add":[{"kind":"preference","text":"Use pnpm, never npm. ${TOKEN}"},{"kind":"nonsense","text":"x"}],"replaced":[]}`)
  })
  on('session.compact', () => ({ messages: LONG_SUMMARY }))
  on('classic.SessionStart', () => ({}))
  await $.session.start(START_INPUT)
  await $.session.compact({ trigger: 'precompute', messages: TALK })
  await clock.advance(MINUTE)
  // A summary not in use yet teaches nothing.
  expect(asked).toHaveLength(0)
  await $.session.compact({ trigger: 'auto', messages: [...TALK, { role: 'user', text: 'Go on.', toolUses: [] }] })
  await clock.advance(MINUTE)

  expect(asked).toHaveLength(1)
  expect(asked[0]?.model).toBe('haiku')
  expect(asked[0]?.prompt).toContain('The person wants pnpm.')
  // The request holds the summary, not the conversation, nor the line about the saved copy.
  expect(asked[0]?.prompt).not.toContain('Rename the helper.')
  expect(asked[0]?.prompt).not.toContain(POINTER_MARK)

  const versions = [...files.keys()].filter(path => path.startsWith(MEMORY))
  expect(versions).toHaveLength(1)
  const notes = readNotes(files.get(versions[0] ?? '') ?? '') ?? []
  expect(notes).toHaveLength(1)
  expect(notes[0]?.text).toBe('Use pnpm, never npm. [redacted:github]')
  expect(notes[0]?.source).toContain('-auto.md')

  const started = await $.classic.SessionStart({ source: 'startup' })
  expect(started.additionalContext).toHaveLength(1)
  expect(started.additionalContext?.[0]).toContain(MEMORY_MARK)
  expect(started.additionalContext?.[0]).toContain('- preference: Use pnpm, never npm.')
  // A session picked up again has them already.
  expect((await $.classic.SessionStart({ source: 'resume' })).additionalContext).toBeUndefined()
})

test('with notes off nothing is asked, read or given', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping()
  files.set(`${MEMORY}/2026-10-11T00-00-00-000Z-app.json`, JSON.stringify({ v: 1, notes: [{ id: '1', kind: 'fact', text: 'Known.', at: '' }] }))
  host(on, files)
  let asks = 0
  on('model.complete', () => {
    asks += 1

    return answer('{"add":[]}')
  })
  on('session.compact', () => ({ messages: LONG_SUMMARY }))
  on('classic.SessionStart', () => ({}))
  await $.session.start(START_INPUT)
  await $.session.compact({ trigger: 'manual', messages: TALK })
  await clock.advance(MINUTE)
  expect(asks).toBe(0)
  expect((await $.classic.SessionStart({ source: 'startup' })).additionalContext).toBeUndefined()
})

test('an answer that is no list leaves the notes alone and is said; a version cut short is passed over', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping({ notes: true })
  const good = `${MEMORY}/2026-10-10T00-00-00-000Z-app.json`
  files.set(good, JSON.stringify({ v: 1, notes: [{ id: '1', kind: 'fact', text: 'Known.', at: '' }] }))
  files.set(`${MEMORY}/2026-10-10T01-00-00-000Z-s0.json`, '{"v":1,"notes":[{"id"')
  host(on, files)
  on('model.complete', () => answer('I would rather not.'))
  on('session.compact', () => ({ messages: LONG_SUMMARY }))
  on('classic.SessionStart', () => ({}))
  await $.session.start(START_INPUT)
  await $.session.compact({ trigger: 'manual', messages: TALK })
  await clock.advance(MINUTE)
  expect([...files.keys()].filter(path => path.startsWith(MEMORY))).toHaveLength(2)
  expect(JSON.parse(files.get('/Users/t/Library/Caches/CacheCue/s1.state.json') ?? '{}').notes_failed).toMatchObject({ reason: 'unreadable' })
  expect((await $.classic.SessionStart({ source: 'clear' })).additionalContext?.[0]).toContain('Known.')
})

test("the person's notes are never replaced or pushed out, and come first", () => {
  const note = (id: string, over: Partial<Note> = {}): Note => ({ id, kind: 'fact', text: `note ${id}`, at: '', ...over })
  const mine = note('mine', { by: 'person' })
  const changed = withLearned([mine, note('old')], { add: [{ kind: 'decision', text: 'new' }], replaced: ['mine', 'old'] }, '2026-10-11T12:00:00Z', undefined)
  expect(changed?.map(kept => kept.text)).toEqual(['note mine', 'new'])
  expect(withLearned([mine], { add: [{ kind: 'fact', text: 'note mine' }], replaced: [] }, '2026-10-11T12:00:00Z', undefined)).toBeNull()

  const full = [mine, ...Array.from({ length: NOTES_KEPT - 1 }, (_, index) => note(`${index}`))]
  const over = withLearned(full, { add: [{ kind: 'fact', text: 'newest' }], replaced: [] }, '2026-10-11T12:00:00Z', undefined) ?? []
  expect(over).toHaveLength(NOTES_KEPT)
  expect(over[0]).toEqual(mine)
  expect(over[1]?.id).toBe('1')
  expect(over.at(-1)?.text).toBe('newest')

  const given = givenText(over, '/m') ?? ''
  expect(given.indexOf('note mine')).toBeLessThan(given.indexOf('newest'))
  expect(given.length).toBeLessThan(7_500)
  expect(givenText([], '/m')).toBeNull()
  expect(readAnswer(`{"add":[{"kind":"fact","text":"${'长'.repeat(400)}"}]}`)?.add[0]?.text).toHaveLength(300)
  expect(memoryFolder('/Users/t/app')).not.toBe(memoryFolder('/Users/t/old/app'))
})

test('two compactions in the same second are both kept', async ($, on) => {
  mock.clock(on, { now: START })
  const files = keeping()
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY, tokensBefore: 310_000, tokensAfter: 24_000 }))
  await $.session.start(START_INPUT)
  await $.session.compact({ trigger: 'manual', messages: TALK })
  await $.session.compact({ trigger: 'manual', messages: [{ role: 'user', text: 'Another conversation.', toolUses: [] }] })

  expect(kept(files, '.md')).toHaveLength(2)
  expect(JSON.parse(files.get(`${KEPT}/index.json`) ?? '{}').compactions).toHaveLength(2)
})

test("a subagent's own conversation is not kept", async ($, on) => {
  mock.clock(on, { now: START })
  const files = keeping()
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY }))
  await $.session.start(START_INPUT)
  const result = await $.session.compact({ trigger: 'auto', agentId: 'a1', messages: TALK })

  expect(kept(files, '')).toEqual([])
  expect(result.messages).toEqual(SUMMARY)
})

test('a conversation that cannot be written leaves the compaction as it would have been', async ($, on) => {
  mock.clock(on, { now: START })
  const files = keeping()
  host(on, files, [], true)
  let compactions = 0
  on('session.compact', () => {
    compactions += 1

    return { messages: SUMMARY }
  })
  await $.session.start(START_INPUT)
  const result = await $.session.compact({ trigger: 'manual', messages: TALK })

  expect(compactions).toBe(1)
  expect(result.messages).toEqual(SUMMARY)
})

test('a compaction the app asks for keeps the conversation first, and the line reaches the model as a reminder', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping()
  files.set(
    '/Users/t/Library/Caches/CacheCue/s1.request.json',
    JSON.stringify({ v: 1, session_id: 's1', action: 'compact', id: 'r1', at: START / 1000 }),
  )
  const order: string[] = []
  host(on, files, order)
  on('session.messages', () => ({ value: TALK }))
  on('session.compact', () => {
    order.push('summary')

    return { messages: SUMMARY, tokensBefore: 310_000, tokensAfter: 24_000 }
  })
  const reminders: string[] = []
  on('session.append', (_, e, next) => {
    reminders.push(JSON.stringify(e.message.content))

    return next(e)
  })
  await $.session.start(START_INPUT)
  await clock.advance(MINUTE)

  const md = kept(files, '.md')
  expect(md).toHaveLength(1)
  expect(md[0]).toContain('-plugin.md')
  expect(order.indexOf(md[0] ?? '')).toBeLessThan(order.indexOf('summary'))
  expect(reminders).toHaveLength(1)
  expect(reminders[0]).toContain(POINTER_MARK)
  expect(reminders[0]).toContain(md[0])
  expect(JSON.parse(files.get(`${KEPT}/index.json`) ?? '{}').compactions[0]).toMatchObject({ tokens_before: 310_000, tokens_after: 24_000 })
})

test('masks what looks like a credential and leaves the rest alone', () => {
  const tally = { masked: 0 }
  const text = [
    'anthropic sk-ant-api03-abcdefghijklmnopqrstuvwxyz',
    'aws AKIAIOSFODNN7EXAMPLE',
    'header Authorization: Bearer abcdefghijklmnopqrstuvwxyz012345',
    '-----BEGIN RSA PRIVATE KEY-----\nMIIEow\n-----END RSA PRIVATE KEY-----',
    'not a key: sk-learn, task-12, a commit 9fceb02d0ae598e95dc970b74767f19372d61af8',
  ].join('\n')
  const masked = maskSecrets(text, tally)

  expect(tally.masked).toBe(4)
  expect(masked).toContain('anthropic [redacted:anthropic]')
  expect(masked).toContain('aws [redacted:aws]')
  expect(masked).toContain('Authorization: Bearer [redacted:authorization]')
  expect(masked).toContain('[redacted:private-key]')
  expect(masked).toContain('not a key: sk-learn, task-12, a commit 9fceb02d0ae598e95dc970b74767f19372d61af8')
})

test('masks the shapes a session really meets: env files, URLs with a password, cut-off keys', () => {
  const secrets = [
    'AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
    'CLOUDFLARE_API_TOKEN="v1.0-abcdef0123456789abcdef"',
    'export DB_PASSWORD=correct-horse-battery',
    '"password": "hunter2hunter2"',
    'postgres://app:s3cretPassw0rd@db.example.com:5432/app',
    'https://deploy:ghx_notATokenShape123@github.com/t/repo.git',
    'authorization: bearer abcdefghijklmnopqrstuvwxyz012345',
    'Authorization: Basic dXNlcjpwYXNzd29yZHBhc3N3b3Jk',
    'openrouter sk-or-v1-0123456789abcdef0123456789abcdef',
    `MY_KEY_sk-ant-api03-${'x'.repeat(24)}`,
    `gitlab glpat-${'a'.repeat(20)} npm npm_${'b'.repeat(36)} hf hf_${'c'.repeat(34)} hook whsec_${'d'.repeat(24)}`,
    '-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAAB\nAAAAMwAAAAtzc2gtZWQyNTUxOQ',
  ]
  const tally = { masked: 0 }
  const masked = maskSecrets(secrets.join('\n'), tally)

  for (const secret of ['wJalrXUtnFEMI', 'v1.0-abcdef', 'correct-horse', 'hunter2', 's3cretPassw0rd', 'ghx_notAToken', 'abcdefghijklmnopqrstuvwxyz012345',
    'dXNlcjpwYXNz', '0123456789abcdef0123', 'xxxxxxxxxxxx', 'aaaaaaaaaaaa', 'bbbbbbbbbbbb', 'cccccccccccc', 'dddddddddddd', 'b3BlbnNzaC1rZXk', 'AAAAMwAAAAtzc2g']) {
    expect(masked).not.toContain(secret)
  }
  // The names stay, so the copy still says what was there.
  expect(masked).toContain('AWS_SECRET_ACCESS_KEY=[redacted:assignment]')
  expect(masked).toContain('postgres://app:[redacted:url-password]@db.example.com:5432/app')
  // Code that only names a secret is left as it is.
  const code = 'const API_KEY = process.env.API_KEY\nmax_tokens: 4096\n"token_count": 12\nTOKEN=$(cat file)\nfetch("https://example.com/a:b")'
  expect(maskSecrets(code, { masked: 0 })).toBe(code)
})

test('a project is filed under its own name in any script, and never under a name of dots', () => {
  expect(projectFolder('/Users/t/Code/My App (v2)')).toBe('My-App-v2-')
  expect(projectFolder('/Users/t/Code/我的项目')).toBe('我的项目')
  expect(projectFolder('/Users/t/Code/项目二')).toBe('项目二')
  expect(projectFolder('/Users/t/..')).toBe('session')
  expect(projectFolder('/')).toBe('session')
})

test('a long text is split into parts that each fit one file, with nothing lost', () => {
  expect(utf8Bytes('aé好😀')).toBe(1 + 2 + 3 + 4)
  const lines = ['a'.repeat(40), '好'.repeat(20), 'b'.repeat(200), 'c']
  const parts = inParts(lines, 100)
  expect(parts.every(part => utf8Bytes(part) <= 100)).toBe(true)
  // Cut only where a line was longer than a part can be.
  expect(parts.join('\n').replace(/\n/g, '')).toBe(lines.join(''))
  expect(inParts(['one', 'two'], 100)).toEqual(['one\ntwo'])
  expect(partName('x', 1, 'md')).toBe('x.md')
  expect(partName('x', 3, 'jsonl')).toBe('x.part3.jsonl')
})

test('a conversation too large for one file is kept whole, as parts', async ($, on) => {
  mock.clock(on, { now: START })
  const files = keeping()
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY, tokensBefore: 900_000, tokensAfter: 30_000 }))
  // Four messages of 1.5 MB each: 6 MB, where one write holds 4 MiB.
  const long: SessionMessage[] = Array.from({ length: 4 }, (_, index) => ({
    role: index % 2 === 0 ? ('user' as const) : ('assistant' as const),
    text: `${index}:${'word '.repeat(300_000)}`,
    toolUses: [],
  }))
  await $.session.start(START_INPUT)
  const result = await $.session.compact({ trigger: 'auto', messages: long })

  const md = kept(files, '.md')
  const jsonl = kept(files, '.jsonl')
  expect(md.length).toBeGreaterThan(1)
  expect(jsonl.length).toBeGreaterThan(1)
  for (const path of [...md, ...jsonl]) {
    expect(utf8Bytes(files.get(path) ?? '')).toBeLessThanOrEqual(PART_MAX + 400)
  }
  // Every message is in the word-for-word copy, across its parts.
  const whole = jsonl.sort((a, b) => a.length - b.length || a.localeCompare(b)).map(path => files.get(path)).join('')
  for (let index = 0; index < 4; index += 1) {
    expect(whole).toContain(`"text":"${index}:word`)
  }
  expect(files.get(md.find(path => !path.includes('.part')) ?? '')).toContain('Part 1 of')
  expect(JSON.parse(files.get(`${KEPT}/index.json`) ?? '{}').compactions[0].parts).toBeGreaterThan(1)
  expect(result.messages.at(-1)?.text).toContain(POINTER_MARK)
})

test('with keeping off, a compaction the app asks for does not so much as read the conversation', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = new Map<string, string>()
  files.set(
    '/Users/t/Library/Caches/CacheCue/s1.request.json',
    JSON.stringify({ v: 1, session_id: 's1', action: 'compact', id: 'r1', at: START / 1000 }),
  )
  host(on, files)
  let reads = 0
  on('session.messages', () => {
    reads += 1

    return { value: TALK }
  })
  let compactions = 0
  on('session.compact', () => {
    compactions += 1

    return { messages: SUMMARY, tokensBefore: 310_000, tokensAfter: 24_000 }
  })
  await $.session.start(START_INPUT)
  await clock.advance(MINUTE)

  expect(compactions).toBe(1)
  expect(reads).toBe(0)
  expect(kept(files, '.md')).toHaveLength(0)
})

test('the conversation after a compaction carries one line, the newest', () => {
  const older: SessionMessage = { role: 'user', text: `${POINTER_MARK} somewhere else`, toolUses: [] }
  const result = withPointer([...SUMMARY, older], '/kept/new.md')

  expect(result).toHaveLength(2)
  expect(result[1]?.text).toContain('/kept/new.md')
})
