import type { EngineInterface as Engine, Register } from 'claude-code'

import type { Card, Question } from '../types'

// Reporter only: each tab writes its status to ~/.claude/agent-board/sessions/<id>.json for the
// macOS Agent Board widget, and takes answers the widget writes to answers/<id>-<toolUseId>.json.

const S = {
  root: '',
  me: null as Card | null,
  pending: new Map<string, (answers: Record<string, string>) => void>(),
  prompts: [] as string[],
  cwd: '',
  topic: '',
  tasks: [] as { id: string; subject: string; status: string; activeForm?: string }[],
  turnStartedAt: 0,
  // the main loop's running turn, so the board's stop button can end it
  turnId: '',
}

const base = (p: unknown) => String(p ?? '').split('/').pop() ?? ''

// The card's activity line: what the tool the main loop just called is doing.
function describe(tool: string, input: Record<string, any>): string {
  switch (tool) {
    case 'Bash': return String(input.description ?? 'Running a command')
    case 'Read': return `Reading ${base(input.file_path)}`
    case 'Edit': case 'Write': return `Editing ${base(input.file_path)}`
    case 'Grep': case 'Glob': return 'Searching the code'
    case 'Agent': return `Briefing ${String(input.description ?? 'an agent')}`
    case 'WebSearch': case 'WebFetch': return 'Reading the web'
    case 'Skill': return `Loading ${String(input.skill ?? 'a skill')}`
    case 'AskUserQuestion': return 'Asking you'
    case 'ExitPlanMode': return 'Proposing a plan'
    default: return tool.startsWith('mcp__') ? `Calling ${tool.split('__')[1] ?? 'a server'}` : `Using ${tool}`
  }
}

// done/total and the step in progress, from the TodoWrite or Task* list
function progress(): { done?: number; total?: number; step?: string } {
  const live = S.tasks.filter(t => t.status !== 'deleted')
  if (live.length === 0) return { done: undefined, total: undefined, step: undefined }
  const cur = live.find(t => t.status === 'in_progress')
  const done = live.filter(t => t.status === 'completed').length
  return { done, total: live.length, step: cur ? (cur.activeForm || cur.subject) : done === live.length ? 'All done' : 'Planned' }
}

// stripped from the model's title: the card title is the task alone, no ticket number
const TICKET = /\b[A-Z]{2,}-\d+\b/g

// The terminal tab this session runs in: the first ancestor process that has a tty (the board's ↗ focuses it).
async function terminalTty($: Engine): Promise<string | undefined> {
  try {
    const script = 'p=$PPID; for i in 1 2 3 4 5 6; do t=$(ps -o tty= -p "$p" | tr -d " "); ' +
      'if [ -n "$t" ] && [ "$t" != "??" ]; then echo "/dev/$t"; exit 0; fi; p=$(ps -o ppid= -p "$p" | tr -d " "); done'
    const run = await $.process.run(['sh', '-c', script])
    const tty = String(run.stdout).trim()
    return run.exitCode === 0 && tty.startsWith('/dev/tty') ? tty : undefined
  } catch {
    return undefined
  }
}

async function currentBranch($: Engine): Promise<string> {
  try {
    const git = await $.process.run(['git', 'branch', '--show-current'], { cwd: S.cwd } as any)
    return git.exitCode === 0 ? String(git.stdout).trim() : ''
  } catch {
    return ''
  }
}

// the subtitle line (folder · branch) follows a checkout
async function refreshBranch($: Engine): Promise<void> {
  const branch = await currentBranch($)
  const folder = S.cwd.split('/').filter(Boolean).pop() ?? S.cwd
  await save($, { title: branch ? `${folder} · ${branch}` : folder })
}

function sessionFile(id: string): string {
  return `${S.root}/sessions/${id}.json`
}

function answerFile(id: string, toolUseId: string): string {
  return `${S.root}/answers/${id}-${toolUseId}.json`
}

function firstLine(text: string): string {
  const line = text.replace(/\[(Image|Pasted text) #\d+[^\]]*\]/g, '').trim().split('\n')[0]?.trim() ?? ''
  if (line === '') return '(sent an image)'
  return line.length > 80 ? line.slice(0, 79) + '…' : line
}

// A 2-5 word title for the task in the LATEST prompt (Haiku, a few tokens); a follow-up keeps the current one.
async function summarize($: Engine): Promise<void> {
  const latest = S.prompts.at(-1)
  if (!latest) return
  const earlier = S.prompts.slice(0, -1).map(p => `- ${p}`).join('\n') || '(none)'
  const done = await $.model.complete(
    {
      model: 'haiku',
      system:
        'You name coding sessions. Reply with a 2-5 word title in Title Case for the task in the LATEST request. ' +
        'If the latest request only continues the current task (an answer, approval, or follow-up like "yes" or "go"), reply with the current title unchanged. ' +
        'Never include ticket numbers or branch names. No quotes, no punctuation at the end, nothing else.',
      prompt: `Current title: ${S.topic || '(none)'}\nEarlier requests:\n${earlier}\nLatest request: ${latest}\n\nTitle:`,
      maxTokens: 20,
    } as any,
    { timeoutMs: 20_000 } as any,
  )
  if (!done.isAnswered) return
  const topic = done.text.trim().split('\n')[0]?.replace(TICKET, '').replace(/\s{2,}/g, ' ').replace(/^["'\s·:-]+|["'.\s]+$/g, '').slice(0, 48) ?? ''
  if (!topic) return
  S.topic = topic
  await save($, { summary: S.topic })
}

// After a turn: re-read the last few exchanges and retitle the card if the work moved on (Haiku; same title if not).
async function retitle($: Engine): Promise<void> {
  if (!S.me || !S.topic) return
  try {
    const history = await $.session.messages({ last: 40 } as any)
    if (!Array.isArray(history)) return
    const recent = transcriptRows(history as any)
      .slice(-6)
      .map(r => `${r.role === 'user' ? 'User' : 'Agent'}: ${r.text.slice(0, 400)}`)
      .join('\n')
    if (!recent) return
    const done = await $.model.complete(
      {
        model: 'haiku',
        system:
          'You name coding sessions. Reply with a 2-5 word title in Title Case for what the session is working on RIGHT NOW, judged from the recent messages. ' +
          'If the current title still fits, reply with it unchanged. ' +
          'Never include ticket numbers or branch names. No quotes, no punctuation at the end, nothing else.',
        prompt: `Current title: ${S.topic}\nRecent messages:\n${recent}\n\nTitle:`,
        maxTokens: 20,
      } as any,
      { timeoutMs: 20_000 } as any,
    )
    if (!done.isAnswered) return
    const topic = done.text.trim().split('\n')[0]?.replace(TICKET, '').replace(/\s{2,}/g, ' ').replace(/^["'\s·:-]+|["'.\s]+$/g, '').slice(0, 48) ?? ''
    if (!topic || topic === S.topic) return
    S.topic = topic
    await save($, { summary: S.topic })
  } catch {
    // keep the current title
  }
}

// The user's own earlier prompts in this transcript: not tool results, reminders or engine notices.
async function titleFromHistory($: Engine): Promise<void> {
  try {
    const history = await $.session.messages({ last: 200 } as any)
    if (!Array.isArray(history)) return
    const asked = history
      .filter((m: any) => m.role === 'user' && typeof m.text === 'string' && !m.toolResults?.length)
      .map((m: any) => m.text.trim())
      .filter((t: string) => t !== '' && !/^\s*[/<\[]/.test(t))
    if (asked.length === 0) return
    S.prompts = asked.map((t: string) => t.slice(0, 400)).slice(-4)
    await save($, { task: firstLine(asked.at(-1)!) })
    await summarize($)
  } catch {
    // no transcript to read: the first prompt names it
  }
}

// "/compact keep the diff" -> { command: 'compact', args: 'keep the diff' }; anything else is a plain message
export function parseSlash(text: string): { command: string; args: string } | undefined {
  const m = /^\s*\/([\w:.-]+)(?:\s+([\s\S]*))?$/.exec(text)
  return m ? { command: m[1]!, args: (m[2] ?? '').trim() } : undefined
}

type Row = { role: 'user' | 'assistant'; text: string; tools?: string[] }

// The conversation as the terminal shows it: the person's words, Claude's replies, one line per tool call.
export function transcriptRows(messages: { role: string; text?: string; toolUses?: any[]; toolResults?: any[] }[]): Row[] {
  const rows: Row[] = []
  for (const m of messages) {
    const text = String(m.text ?? '').replace(/<system-reminder>[\s\S]*?<\/system-reminder>/g, '').trim()
    const tools = (m.toolUses ?? []).map((t: any) => describe(String(t.name ?? t.tool ?? ''), t.input ?? t))
    // a proposed plan lives only in the tool's input: show it as Claude's words
    const plans = (m.toolUses ?? [])
      .filter((t: any) => String(t.name ?? t.tool ?? '') === 'ExitPlanMode')
      .map((t: any) => String((t.input ?? t).plan ?? '').trim())
      .filter((p: string) => p !== '')
    if (m.role === 'user') {
      if (m.toolResults?.length || text === '' || /^\s*[<\[]/.test(text)) continue
      rows.push({ role: 'user', text: text.replace(/^\s*The [\w-]+ plugin sent a message:\s*/, '').slice(0, 8000) })
    } else if (m.role === 'assistant') {
      if (text === '' && tools.length === 0) continue
      rows.push({ role: 'assistant', text: [text, ...plans].filter(Boolean).join('\n\n').slice(0, 12000), ...(tools.length ? { tools } : {}) })
    }
  }
  return rows
}

// The main loop's own subagents this turn: still running, or finished since the prompt.
export function subagentRows(
  list: { id: string; description: string; taskStatus: string; label: string; startTime: number; parentId?: string }[],
  since: number,
): { id: string; title: string; status: string; activity: string }[] {
  return list
    .filter(a => !a.parentId && (a.taskStatus === 'running' || a.taskStatus === 'pending' || a.startTime >= since))
    .map(a => ({ id: a.id, title: a.description, status: a.taskStatus, activity: firstLine(a.label ?? '') }))
}

async function writeSubagents($: Engine): Promise<void> {
  try {
    const rows = subagentRows((await $.agent.list()) as any, S.turnStartedAt)
    const before = JSON.stringify(S.me?.subagents ?? [])
    if (JSON.stringify(rows) !== before) await save($, { subagents: rows.length ? rows : undefined })
  } catch {
    // no agents to list
  }
}

// What a permission request is about, in one line: the command, the file, the address.
function permissionDetail(tool: string, input: Record<string, any>): string {
  const one = (v: unknown) => String(v ?? '').trim().split('\n')[0]!.slice(0, 160)
  if (tool === 'Bash') return one(input.command)
  if (tool === 'ExitPlanMode') return one(String(input.plan ?? '').replace(/^\s*#+\s*/, '')) || 'Approve the plan'
  if (input.file_path) return one(input.file_path)
  if (input.url) return one(input.url)
  if (input.path) return one(input.path)
  return tool.startsWith('mcp__') ? tool.split('__').slice(1).join(' · ') : tool
}

// The board writes board-open every few seconds while its sidebar is open.
async function boardIsOpen($: Engine): Promise<boolean> {
  try {
    const stat = await $.fs.stat(`${S.root}/board-open`)
    return (await $.clock.now()) - stat.mtimeMs < 15_000
  } catch {
    return false
  }
}

// transcripts/<id>.json for the board's open card; commands/<id>.json for its / autocomplete
async function writeTranscript($: Engine): Promise<void> {
  if (!S.me) return
  try {
    const history = await $.session.messages({ last: 120 } as any)
    if (!Array.isArray(history)) return
    const rows = transcriptRows(history as any).slice(-60)
    await $.fs.write(`${S.root}/transcripts/${S.me.sessionId}.json`, JSON.stringify(rows))
  } catch {
    // transcript unreadable right now; next tick
  }
}

async function writeCommands($: Engine): Promise<void> {
  if (!S.me) return
  try {
    const list = await $.command.list()
    const rows = list.map(c => ({ name: c.name, description: (c.description ?? '').slice(0, 140) }))
    await $.fs.write(`${S.root}/commands/${S.me.sessionId}.json`, JSON.stringify(rows))
  } catch {
    // no list now; the board falls back to typing the command out
  }
}

// Tabs that closed or reloaded under a new id leave their files behind; past 10 quiet minutes they are gone for good.
export function staleSessionIds(cards: { sessionId: string; lastActive: number }[], now: number, me: string): string[] {
  return cards.filter(c => c.sessionId !== me && now - c.lastActive > 10 * 60_000).map(c => c.sessionId)
}

async function sweepStale($: Engine): Promise<void> {
  if (!S.me) return
  try {
    const files = (await $.fs.list(`${S.root}/sessions`)).filter(f => f.kind === 'file' && f.name.endsWith('.json'))
    const cards: { sessionId: string; lastActive: number }[] = []
    for (const f of files) {
      try {
        const c = JSON.parse(String(await $.fs.read(`${S.root}/sessions/${f.name}`)))
        cards.push({ sessionId: String(c.sessionId), lastActive: Number(c.lastActive) || 0 })
      } catch {
        // half-written by its tab; next start
      }
    }
    const dead = staleSessionIds(cards, await $.clock.now(), S.me.sessionId)
    if (dead.length === 0) return
    await $.process.run(['rm', '-f', ...dead.flatMap(id => [sessionFile(id),
      `${S.root}/transcripts/${id}.json`, `${S.root}/commands/${id}.json`])])
  } catch {
    // nothing to sweep
  }
}

async function save($: Engine, patch: Partial<Card>): Promise<void> {
  if (!S.me) return
  // read the clock first: a copy of S.me taken before an await would undo a save that lands meanwhile
  const now = await $.clock.now()
  if (!S.me) return
  S.me = { ...S.me, ...patch, lastActive: now }
  await $.fs.write(sessionFile(S.me.sessionId), JSON.stringify(S.me))
}

// Messages typed in the widget's popup: inbox/<sessionId>-<ts>.json { text } becomes a prompt here.
async function pollInbox($: Engine): Promise<void> {
  const me = S.me
  if (!me) return
  let entries: { name: string; kind: string }[] = []
  try {
    entries = await $.fs.list(`${S.root}/inbox`)
  } catch {
    return
  }
  const mine = entries.filter(f => f.kind === 'file' && f.name.startsWith(`${me.sessionId}-`)).sort((a, b) => a.name.localeCompare(b.name))
  for (const entry of mine) {
    const path = `${S.root}/inbox/${entry.name}`
    try {
      const { text, stop } = JSON.parse(String(await $.fs.read(path)))
      await $.process.run(['rm', '-f', path])
      // the board's stop button: end the running turn, like Esc in the terminal
      if (stop === true) {
        if (S.turnId) await $.turn.abort({ turnId: S.turnId }).catch(() => undefined)
        S.turnId = ''
        await save($, { status: 'idle', idleSince: await $.clock.now(), activity: undefined, toolUseId: undefined, questions: undefined })
        continue
      }
      if (typeof text !== 'string' || text.trim() === '') continue
      // hand it off, never wait: a submit resolves only when its turn is done, and a command that opens a
      // picker in the terminal never does, which stalled every later message and answer behind it
      const slash = parseSlash(text)
      if (slash) void $.command.run(slash).catch(() => $.prompt.submit({ text, asUser: true }))
      else void $.prompt.submit({ text, asUser: true }).catch(() => undefined)
    } catch {
      // half-written, next tick
    }
  }
}

async function pollAnswers($: Engine): Promise<void> {
  await pollInbox($)
  if (!S.me) return
  for (const [toolUseId, resolve] of S.pending) {
    const path = answerFile(S.me.sessionId, toolUseId)
    if (!(await $.fs.exists(path))) continue
    try {
      const { answers } = JSON.parse(String(await $.fs.read(path)))
      await $.process.run(['rm', '-f', path])
      resolve(answers)
    } catch {
      // half-written, next tick
    }
  }
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    // The earlier version opened a pane in the chat; close it if it is still up.
    await $.ui.close({ id: 'agent-board' }).catch(() => undefined)

    const home = (await $.env.get('HOME')) ?? '/tmp'
    S.root = `${home}/.claude/agent-board`
    const sessionId = await $.session.id()
    const folder = e.cwd.split('/').filter(Boolean).pop() ?? e.cwd
    S.cwd = e.cwd
    const branch = await currentBranch($)
    // a restart (--continue) or mod reload keeps what the card already showed: reply, title, task, progress
    let kept: Partial<Card> = {}
    try {
      if (await $.fs.exists(sessionFile(sessionId))) kept = JSON.parse(String(await $.fs.read(sessionFile(sessionId))))
    } catch {
      kept = {}
    }
    S.topic = kept.summary ?? ''
    S.me = {
      lastReply: kept.lastReply,
      summary: kept.summary,
      done: kept.done,
      total: kept.total,
      step: kept.step,
      sessionId,
      cwd: e.cwd,
      title: branch ? `${folder} · ${branch}` : folder,
      task: kept.task ?? 'just opened',
      status: 'idle',
      idleSince: kept.idleSince ?? (await $.clock.now()),
      lastActive: 0,
    }
    await save($, {})
    void terminalTty($).then(tty => (tty ? save($, { tty, terminal: 'Apple_Terminal' }) : undefined))

    // A resumed conversation (new session id, old transcript) gets its title from what was already asked.
    if (!S.topic) void titleFromHistory($)

    $.clock.every(1000, () => void pollAnswers($))
    $.clock.every(30_000, () => void save($, {}))
    void writeCommands($)
    void writeTranscript($)
    void sweepStale($)
    // while it works, the board's open card follows along
    $.clock.every(4000, () => void (S.me && S.me.status !== 'idle' ? writeTranscript($).then(() => writeSubagents($)) : undefined))
    $.clock.every(120_000, () => void writeCommands($))

    return next(e)
  })

  on('prompt.submit', async ($, e, next) => {
    const result = await next(e)
    // isMeta = engine-injected (agent hand-backs, task notices), not something the user sent
    if (!e.isMeta && !/^\s*[/<]/.test(e.text)) {
      // the previous reply is stale while this prompt runs
      // a message typed on the board arrives as "The agent-board plugin sent a message:\n<text>"
      const text = e.text.replace(/^\s*The [\w-]+ plugin sent a message:\s*/, '')
      S.turnStartedAt = await $.clock.now()
      await save($, { task: firstLine(text), status: 'working', idleSince: undefined, lastReply: undefined, activity: 'Thinking', subagents: undefined })
      S.prompts = [...S.prompts, text.slice(0, 400)].slice(-4)
      void writeTranscript($)
      void refreshBranch($)
        .then(() => summarize($))
        .catch(() => undefined)
    }
    return result
  })

  // A message queued while busy starts its own turn after the last one ended: that turn is work too.
  on('turn.start', async ($, e, next) => {
    if (!(e as any).agentId) S.turnId = e.turnId
    if (!(e as any).agentId && S.me?.status === 'idle') await save($, { status: 'working', idleSince: undefined, activity: 'Thinking' })
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    if (e.agentId) return next(e)
    S.turnId = ''
    // a finished turn is a full bar: tasks the agent left open are closed with it
    const open = S.tasks.some(t => t.status === 'in_progress' || t.status === 'pending')
    if (open) S.tasks = S.tasks.map(t => (t.status === 'in_progress' || t.status === 'pending' ? { ...t, status: 'completed' } : t))
    const reply = e.answer.length > 4000 ? e.answer.slice(0, 3999) + '…' : e.answer
    await save($, { status: 'idle', idleSince: await $.clock.now(), toolUseId: undefined, questions: undefined, activity: undefined, ...(open ? progress() : {}), ...(reply ? { lastReply: reply } : {}) })
    const done = await next(e)
    void writeTranscript($).then(() => writeSubagents($)).then(() => retitle($))
    return done
  })

  on('session.end', async ($, e, next) => {
    if (S.me) await $.process.run(['rm', '-f', sessionFile(S.me.sessionId),
      `${S.root}/transcripts/${S.me.sessionId}.json`, `${S.root}/commands/${S.me.sessionId}.json`])
    return next(e)
  })

  on('tool.call', async ($, e, next) => {
    if (e.agentId) return next(e)
    const input = e as unknown as Record<string, any>
    void save($, { activity: describe(e.tool, input), ...(S.me?.status === 'idle' ? { status: 'working' as const, idleSince: undefined } : {}) })
    const ran: any = await next(e)
    if (ran?.deny) return ran
    const out = (ran?.result ?? {}) as Record<string, any>
    let changed = true
    if (e.tool === 'TodoWrite' && Array.isArray(input.todos)) {
      S.tasks = input.todos.map((t: any, i: number) => ({ id: String(i), subject: t.content, status: t.status, activeForm: t.activeForm }))
    } else if (e.tool === 'TaskCreate' && out.task) {
      S.tasks = [...S.tasks, { id: String(out.task.id), subject: out.task.subject, status: 'pending', activeForm: input.activeForm }]
    } else if (e.tool === 'TaskUpdate') {
      S.tasks = S.tasks.map(t => t.id !== String(input.taskId) ? t : {
        ...t, status: input.status ?? t.status, subject: input.subject ?? t.subject, activeForm: input.activeForm ?? t.activeForm,
      })
    } else changed = false
    if (changed) await save($, progress())
    return ran
  })

  // While the board is open a permission request goes there first (Allow / Deny / In terminal). The terminal's
  // own prompt only appears once this hook answers nothing, so: board closed, or no answer within 60s -> terminal.
  on('classic.PermissionRequest', async ($, e, next) => {
    const base: any = await next(e)
    if (base?.decision || !S.me || !(await boardIsOpen($))) return base
    const id = `perm-${await $.clock.now()}`
    const asking = { id, tool: e.tool_name, detail: permissionDetail(e.tool_name, (e.tool_input ?? {}) as Record<string, any>) }
    const before = S.me.status
    await save($, { status: 'waiting', permission: asking })
    // the open card shows what is asked for in full (a plan) while it waits
    void writeTranscript($)
    const file = answerFile(S.me.sessionId, id)
    let decision: string | undefined
    const until = (await $.clock.now()) + 60_000
    while (!decision && (await $.clock.now()) < until && (await boardIsOpen($))) {
      if (await $.fs.exists(file)) {
        try {
          decision = JSON.parse(String(await $.fs.read(file))).decision
          await $.process.run(['rm', '-f', file])
        } catch {
          // half-written, next look
        }
      }
      if (!decision) await $.clock.sleep(500)
    }
    await save($, { status: before === 'waiting' ? 'working' : before, permission: undefined })
    if (decision === 'allow') return { ...base, decision: { behavior: 'allow' } }
    if (decision === 'deny') return { ...base, decision: { behavior: 'deny', message: 'Denied from the Agent Board' } }
    return base
  })

  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const questions = (e as any).questions as Question[]
    const toolUseId = e.tool_use_id
    await save($, { status: 'waiting', toolUseId, questions })

    const remote = new Promise<Record<string, string>>(resolve => S.pending.set(toolUseId, resolve))
    const winner = await Promise.race([
      next(e).then(local => ({ local })),
      remote.then(answers => ({ answers })),
    ])
    S.pending.delete(toolUseId)
    await save($, { status: 'working', toolUseId: undefined, questions: undefined })

    if ('local' in winner) return winner.local
    $.ui.toast('Answered from the Agent Board widget')
    return { result: { questions, answers: winner.answers } } as any
  })
}
