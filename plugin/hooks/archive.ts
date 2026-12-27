import type { SessionMessage } from 'claude-code'

// What a compaction is about to replace with a summary, made ready to keep on this Mac: only
// where the person turned that on in the menu bar app, and never sent anywhere. Everything
// here works on values alone; the reading and writing of files is in `register.ts`.

// Under the home folder. The menu bar app makes it, readable by its owner alone, and says
// in `archive.json` whether anything may be kept: no such file, nothing kept.
export const ARCHIVE_DIR = 'Library/Application Support/CacheCue/archive'
export const SETTINGS_FILE = 'archive.json'
export const INDEX_FILE = 'index.json'
// What begins the one line left after the summary; an older one is taken out for the new.
export const POINTER_MARK = '[CacheCue archive]'
// The lists at the head of the readable copy stop here.
const LIST_MAX = 200
const COMMAND_MAX = 160
// Tools whose input names a file they change, and the one that reads.
const CHANGING_TOOLS = ['Edit', 'Write', 'MultiEdit', 'NotebookEdit']
const READING_TOOL = 'Read'
const SHELL_TOOL = 'Bash'

// The shapes of common credentials, most specific first. A rule of thumb: it masks what
// looks like a key, and misses a secret that looks like nothing in particular. A shape with
// a `pre` group keeps that part (a name, a scheme) and masks only what follows it.
const SECRETS: [kind: string, shape: RegExp][] = [
  // To its END line, or where a cut-off copy has none, as far as the key's own letters go.
  [
    'private-key',
    /-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----(?:[\s\S]*?-----END [A-Z ]*PRIVATE KEY(?: BLOCK)?-----|(?:[A-Za-z0-9+/=:,. -]|\\n|\s)*)/g,
  ],
  ['anthropic', /(?<![A-Za-z0-9])sk-ant-[A-Za-z0-9_-]{20,}/g],
  // OpenAI's, and the others that took its `sk-` (OpenRouter's `sk-or-v1-…`).
  ['api-key', /(?<![A-Za-z0-9])sk-(?:(?:[A-Za-z0-9]+-)+[A-Za-z0-9_-]{20,}|[A-Za-z0-9]{32,})/g],
  ['github', /(?<![A-Za-z0-9])(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})/g],
  ['gitlab', /(?<![A-Za-z0-9])glpat-[A-Za-z0-9_-]{20,}/g],
  ['npm', /(?<![A-Za-z0-9])npm_[A-Za-z0-9]{36,}/g],
  ['huggingface', /(?<![A-Za-z0-9])hf_[A-Za-z0-9]{30,}/g],
  ['aws', /(?<![A-Za-z0-9])(?:AKIA|ASIA)[0-9A-Z]{16}\b/g],
  ['slack', /(?<![A-Za-z0-9])(?:xox[abprs]|xapp)-[A-Za-z0-9-]{10,}/g],
  ['google', /(?<![A-Za-z0-9])AIza[0-9A-Za-z_-]{35}/g],
  ['stripe', /(?<![A-Za-z0-9])(?:[sr]k_(?:live|test)|whsec)_[0-9A-Za-z]{16,}/g],
  ['jwt', /(?<![A-Za-z0-9])eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g],
  // `Authorization: Bearer …` and `Basic …`, however the header is cased.
  ['authorization', /(?<pre>\b(?:Bearer|Basic)\s+)[A-Za-z0-9._~+/-]{20,}=*/gi],
  // `postgres://user:password@host`: the password alone.
  ['url-password', /(?<pre>\b[a-z][a-z0-9+.-]*:\/\/[^\s:/@]+:)[^\s@/]+(?=@)/gi],
  // `CLOUDFLARE_API_TOKEN=…`, `AWS_SECRET_ACCESS_KEY: …`, `"password": "…"`: a name that says
  // what it holds, then a value that is not itself code.
  [
    'assignment',
    /(?<pre>(?:\b[A-Z0-9_]*(?:SECRET|TOKEN|PASSWORD|PASSWD|API_?KEY|ACCESS_KEY|PRIVATE_KEY|CREDENTIALS?)[A-Z0-9_]*|"[A-Za-z0-9_-]*(?:secret|token|password|passwd|api_?key)"|\b(?:password|passwd|secret))\s*[=:]\s*["']?)(?!\[redacted:|(?:process|os|env|import|self|this|config|secrets|vars|github|steps)\.)[^\s"'`()[\]{}$<>,;]{8,}/g,
  ],
]

export type Tally = { masked: number }

// One call of a tool: what the model gave it, and what the model read back.
type ToolRecord = { tool: string; input: unknown; text?: string; isError?: true }
// One message as it is kept.
export type Row = { role: 'user' | 'assistant'; text: string; tools?: ToolRecord[]; results?: { text: string; isError?: true }[] }

// One compaction in a session's `index.json`.
export type Entry = {
  at: string
  trigger: string
  /** A copy made ahead of time, written over by the compaction that followed: that one's trigger. */
  then?: string
  messages: number
  masked: number
  md: string
  jsonl: string
  /** How many files each copy is in, where it is more than one: `x.md`, `x.part2.md`, … */
  parts?: number
  hash: string
  tokens_before?: number
  tokens_after?: number
}

export function maskSecrets(text: string, tally: Tally): string {
  let masked = text
  for (const [kind, shape] of SECRETS) {
    masked = masked.replace(shape, (...found: unknown[]) => {
      tally.masked += 1
      // With named groups the last argument holds them.
      const groups = found.at(-1)
      const pre = typeof groups === 'object' && groups !== null ? ((groups as { pre?: string }).pre ?? '') : ''

      return `${pre}[redacted:${kind}]`
    })
  }

  return masked
}

// Every string inside a tool's input, however deep.
function maskDeep(value: unknown, tally: Tally): unknown {
  if (typeof value === 'string') {
    return maskSecrets(value, tally)
  }
  if (Array.isArray(value)) {
    return value.map(item => maskDeep(item, tally))
  }
  if (typeof value === 'object' && value !== null) {
    return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, maskDeep(item, tally)]))
  }

  return value
}

// A tool's result sits on the assistant's call and again on the user message that carried
// it back: kept once, on the call. A user message that held nothing else is left out.
export function toRows(messages: readonly SessionMessage[], isMasking: boolean, tally: Tally): Row[] {
  const mask = (text: string): string => (isMasking ? maskSecrets(text, tally) : text)
  const answered = new Set<string>()
  for (const message of messages) {
    for (const use of message.toolUses ?? []) {
      if (use.text !== undefined) {
        answered.add(use.tool_use_id)
      }
    }
  }
  const rows: Row[] = []
  for (const message of messages) {
    const tools = (message.toolUses ?? []).map(use => ({
      tool: use.tool,
      input: isMasking ? maskDeep(use.input, tally) : use.input,
      ...(use.text === undefined ? {} : { text: mask(use.text) }),
      ...(use.isError === true ? { isError: true as const } : {}),
    }))
    const results = (message.toolResults ?? [])
      .filter(result => !answered.has(result.tool_use_id))
      .map(result => ({ text: mask(result.text), ...(result.isError ? { isError: true as const } : {}) }))
    if (message.text === '' && tools.length === 0 && results.length === 0) {
      continue
    }
    rows.push({
      role: message.role,
      text: mask(message.text),
      ...(tools.length === 0 ? {} : { tools }),
      ...(results.length === 0 ? {} : { results }),
    })
  }

  return rows
}

// A fence longer than any run of backticks inside, so the text cannot close it early.
function fenced(text: string, language = ''): string {
  const longest = (text.match(/`+/g) ?? []).reduce((most, run) => Math.max(most, run.length), 0)
  const fence = '`'.repeat(Math.max(3, longest + 1))

  return `${fence}${language}\n${text}\n${fence}`
}

function inputLines(input: unknown): string[] {
  if (typeof input !== 'object' || input === null) {
    return [fenced(JSON.stringify(input) ?? '', 'json')]
  }
  const lines: string[] = []
  for (const [key, value] of Object.entries(input)) {
    if (typeof value === 'string' && value.includes('\n')) {
      lines.push(`- ${key}:`, fenced(value))
    } else {
      lines.push(`- ${key}: ${typeof value === 'string' ? value : JSON.stringify(value)}`)
    }
  }

  return lines
}

// What the conversation touched, to find a place in it by: files changed, files read,
// commands run, each once with how many times.
function inventory(rows: Row[]): string[] {
  const changed = new Map<string, number>()
  const read = new Map<string, number>()
  const commands = new Map<string, number>()
  const count = (list: Map<string, number>, name: unknown): void => {
    if (typeof name === 'string' && name !== '') {
      list.set(name, (list.get(name) ?? 0) + 1)
    }
  }
  for (const row of rows) {
    for (const call of row.tools ?? []) {
      const input = (typeof call.input === 'object' && call.input !== null ? call.input : {}) as Record<string, unknown>
      if (CHANGING_TOOLS.includes(call.tool)) {
        count(changed, input.file_path ?? input.notebook_path)
      } else if (call.tool === READING_TOOL) {
        count(read, input.file_path)
      } else if (call.tool === SHELL_TOOL && typeof input.command === 'string') {
        count(commands, (input.command.split('\n')[0] ?? '').slice(0, COMMAND_MAX))
      }
    }
  }
  const section = (title: string, list: Map<string, number>): string[] =>
    list.size === 0
      ? []
      : [
          `## ${title}`,
          '',
          ...[...list].slice(0, LIST_MAX).map(([name, times]) => `- \`${name}\`${times > 1 ? ` ×${times}` : ''}`),
          ...(list.size > LIST_MAX ? [`- … and ${list.size - LIST_MAX} more`] : []),
          '',
        ]

  return [...section('Files changed', changed), ...section('Files read', read), ...section('Commands run', commands)]
}

export type Heading = {
  id: string
  cwd: string
  at: string
  trigger: string
  version: string
  masked: number
  /** The engine handed over only the newest messages: the oldest are not in the copy. */
  isCut?: boolean
}

export function toMarkdown(rows: Row[], heading: Heading): string {
  return markdownLines(rows, heading).join('\n')
}

/** The readable copy, line by line: what `toMarkdown` joins, and what a long one is split by. */
export function markdownLines(rows: Row[], heading: Heading): string[] {
  const lines = [
    `# Before compaction · ${heading.at} · ${heading.trigger}`,
    '',
    `- Session: \`${heading.id}\``,
    `- Project: \`${heading.cwd}\``,
    `- Messages: ${rows.length}`,
    ...(heading.masked > 0 ? [`- Secrets masked: ${heading.masked}`] : []),
    ...(heading.isCut === true ? ['- Only the newest messages could be read: the oldest part of the conversation is not in this copy.'] : []),
    '- Saved on this Mac by CacheCue, as the model read it. Not sent anywhere.',
    '',
    ...inventory(rows),
    '## Conversation',
    '',
  ]
  for (const [index, row] of rows.entries()) {
    lines.push(`### ${index + 1} · ${row.role}`, '')
    if (row.text !== '') {
      lines.push(row.text, '')
    }
    for (const call of row.tools ?? []) {
      lines.push(`**${call.tool}**${call.isError === true ? ' (error)' : ''}`, '', ...inputLines(call.input), '')
      if (call.text !== undefined) {
        lines.push('Result:', fenced(call.text), '')
      }
    }
    for (const result of row.results ?? []) {
      lines.push(`Tool result${result.isError === true ? ' (error)' : ''}:`, fenced(result.text), '')
    }
  }

  return lines
}

// One file the engine writes may hold 4 MiB; a part stops well short of it.
export const PART_MAX = 3_500_000

/** How many bytes a text takes as UTF-8. Example: `é` is 2, `好` is 3, `😀` is 4. */
export function utf8Bytes(text: string): number {
  let bytes = 0
  for (let index = 0; index < text.length; index += 1) {
    const unit = text.charCodeAt(index)
    // A pair of surrogates is one character of 4 bytes: 2 for each half.
    bytes += unit < 0x80 ? 1 : unit < 0x800 || (unit >= 0xd800 && unit <= 0xdfff) ? 2 : 3
  }

  return bytes
}

/**
 * Lines joined into texts of at most `most` bytes each, in order, so that a conversation
 * too large for one file is kept as several. A single line longer than that is cut where
 * it must be. Example: three lines of 2 MB with a limit of 3.5 MB make three parts.
 */
export function inParts(lines: readonly string[], most = PART_MAX): string[] {
  const parts: string[] = []
  let held: string[] = []
  let size = 0
  const close = (): void => {
    if (held.length > 0) {
      parts.push(held.join('\n'))
      held = []
      size = 0
    }
  }
  for (const line of lines) {
    // A character takes at most 3 bytes for each unit of its text.
    const pieces = utf8Bytes(line) <= most ? [line] : (line.match(new RegExp(`[\\s\\S]{1,${Math.floor(most / 3)}}`, 'g')) ?? [])
    for (const piece of pieces) {
      const bytes = utf8Bytes(piece) + 1
      if (size + bytes > most) {
        close()
      }
      held.push(piece)
      size += bytes
    }
  }
  close()

  return parts.length === 0 ? [''] : parts
}

/** A part's file name. Example: part 1 of `x`, `md` → `x.md`; part 3 → `x.part3.md`. */
export function partName(stem: string, part: number, ending: string): string {
  return part === 1 ? `${stem}.${ending}` : `${stem}.part${part}.${ending}`
}

// Tells one conversation from another, to keep the same one from being written twice
// (FNV-1a over its text, with its length).
export function fingerprint(text: string): string {
  let hash = 0x811c9dc5
  for (let index = 0; index < text.length; index += 1) {
    hash = Math.imul(hash ^ text.charCodeAt(index), 0x01000193)
  }

  return `${(hash >>> 0).toString(16).padStart(8, '0')}-${text.length}`
}

/** What `archive.json` says: nothing is kept unless it says so in so many words. */
export function readSettings(text: string): { isOn: boolean; isMasking: boolean } {
  const told = JSON.parse(text) as { on?: unknown; redact?: unknown } | null

  return { isOn: told?.on === true, isMasking: told?.redact !== false }
}

/** The compactions a session's `index.json` lists. */
export function readEntries(text: string): Entry[] {
  const kept = JSON.parse(text) as { compactions?: Entry[] } | null

  return Array.isArray(kept?.compactions) ? kept.compactions : []
}

export function indexText(id: string, cwd: string, entries: Entry[]): string {
  return JSON.stringify({ v: 1, session_id: id, cwd, compactions: entries }, null, 1)
}

/**
 * The project's folder name, made safe for a path: letters and digits of any script stay.
 * Example: `My App (v2)` → `My-App-v2-`, `我的项目` → `我的项目`; a name of dots alone is not one.
 */
export function projectFolder(cwd: string): string {
  const name = (cwd.split('/').filter(part => part !== '').pop() ?? '').replace(/[^\p{L}\p{N}._-]+/gu, '-')

  return /^[.-]*$/.test(name) ? 'session' : name
}

/** The first line of the word-for-word copy: what the lines after it are. */
export function firstLine(heading: Heading, messages: number): string {
  return JSON.stringify({
    v: 1,
    kind: 'cachecue-archive',
    session_id: heading.id,
    cwd: heading.cwd,
    at: heading.at,
    trigger: heading.trigger,
    claude_code: heading.version,
    messages,
    masked: heading.masked,
  })
}

/** The one line that tells the model where the conversation from before the summary is. */
export function pointerText(md: string): string {
  return `${POINTER_MARK} Everything said and done before this compaction is saved on this Mac, as you read it then, at: ${md} (earlier compactions of this session are beside it). When a detail is missing from the summary, search or read that file instead of guessing.`
}

/** The compacted conversation with that line last, and no older one left in it. */
export function withPointer(messages: readonly SessionMessage[], md: string): SessionMessage[] {
  const others = messages.filter(message => !(message.text.startsWith(POINTER_MARK) && (message.toolUses ?? []).length === 0))

  return [...others, { role: 'user', text: pointerText(md), toolUses: [] }]
}
