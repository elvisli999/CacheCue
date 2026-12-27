import { expect, mock, test } from 'claude-code/testing'
import type { On, SessionMessage } from 'claude-code'

import { PART_MAX, POINTER_MARK, inParts, maskSecrets, partName, projectFolder, utf8Bytes, withPointer } from '../hooks/archive'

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
  on('fs.exists', (_, e) => ({ value: files.has(e.path) }))
  on('fs.read', (_, e) => ({ value: files.get(e.path) ?? '' }))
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

test('a copy made ahead of time gives way to the fuller one that follows it, and only to that', async ($, on) => {
  const clock = mock.clock(on, { now: START })
  const files = keeping()
  host(on, files)
  on('session.compact', () => ({ messages: SUMMARY, tokensBefore: 310_000, tokensAfter: 24_000 }))
  await $.session.start(START_INPUT)
  await $.session.compact({ trigger: 'precompute', messages: TALK })
  expect(kept(files, '.md')).toHaveLength(1)

  // The compaction that uses it comes a minute later, with one more message said.
  await clock.advance(MINUTE)
  await $.session.compact({ trigger: 'auto', messages: [...TALK, { role: 'user', text: 'And the tests?', toolUses: [] }] })
  const md = kept(files, '.md')
  expect(md).toHaveLength(1)
  expect(kept(files, '.jsonl')).toHaveLength(1)
  // The same file, so the line the summary carries still leads to it, now with the newer words.
  expect(md[0]).toContain('-precompute.md')
  expect(files.get(md[0] ?? '')).toContain('And the tests?')
  expect(files.get(kept(files, '.jsonl')[0] ?? '')).toContain('And the tests?')
  const listed = JSON.parse(files.get(`${KEPT}/index.json`) ?? '{}').compactions
  expect(listed).toHaveLength(1)
  expect(listed[0]).toMatchObject({ trigger: 'precompute', then: 'auto', messages: 3 })

  // An earlier copy that is a different conversation stays beside the new one.
  await $.session.compact({ trigger: 'precompute', messages: [{ role: 'user', text: 'Something else.', toolUses: [] }] })
  await clock.advance(MINUTE)
  await $.session.compact({ trigger: 'manual', messages: TALK })
  expect(kept(files, '.md')).toHaveLength(3)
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
  // Six messages of 1.5 MB each: 9 MB, where one write holds 4 MiB.
  const long: SessionMessage[] = Array.from({ length: 6 }, (_, index) => ({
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
  for (let index = 0; index < 6; index += 1) {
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
