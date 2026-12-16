import { expect, test } from 'claude-code/testing'

// Seeds the engine calls the mod makes; `branch` and `reply` are read live so a test can change them.
function harness(on: any, env: { branch: string; reply: string; asked: string[]; saved?: string }) {
  const writes: any[] = []
  on('fs.write', (_: any, e: any) => {
    if (e.path.includes('/sessions/')) writes.push(JSON.parse(e.text))
    return { value: undefined }
  })
  on('fs.exists', (_: any, e: any) => ({ value: !!env.saved && e.path.endsWith('/sessions/sess-1.json') }))
  on('fs.read', () => ({ value: env.saved ?? '' }))
  on('fs.list', () => ({ value: [] }))
  on('process.run', () => ({ value: { exitCode: 0, stdout: `${env.branch}\n`, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }))
  on('env.get', () => ({ value: '/Users/test' }))
  on('clock.now', () => ({ value: 1000 }))
  on('clock.every', () => ({ value: undefined }))
  on('session.id', () => ({ value: 'sess-1' }))
  on('ui.close', () => ({ value: undefined }))
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('prompt.submit', (_: any, e: any) => ({ text: e.text }))
  on('turn.complete', () => ({ text: '' }))
  on('model.complete', (_: any, e: any) => {
    env.asked.push(e.prompt)
    return { value: { isAnswered: true, text: env.reply, usage: {} } }
  })
  return writes
}

async function settle() {
  for (let i = 0; i < 500; i++) await Promise.resolve()
}

test('title is the task alone: no ticket, no branch; the branch line follows a checkout', async ($, on) => {
  const env = { branch: 'feature/SW-10400', reply: 'SW-10448 Preferred User Suggestion', asked: [] as string[] }
  const writes = harness(on, env)
  await $.session.start({ cwd: '/x/xtobox', surface: 'terminal', isInteractive: true })

  await $.prompt.submit({ text: 'React Rental - preferred user suggestion, ticket 10448' } as any)
  await settle()
  expect(writes.at(-1).summary).toBe('Preferred User Suggestion')

  env.branch = 'feature/SW-10500'
  env.reply = 'Locker Import Fix'
  await $.prompt.submit({ text: 'now the import bug' } as any)
  await settle()
  expect(writes.at(-1).title).toBe('xtobox · feature/SW-10500')
  expect(writes.at(-1).summary).toBe('Locker Import Fix')
})

test('the latest request is what gets titled, with the current title passed for follow-ups', async ($, on) => {
  const env = { branch: 'main', reply: 'Agent Board Titles', asked: [] as string[] }
  harness(on, env)
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  await $.prompt.submit({ text: 'first task' } as any)
  await settle()
  await $.prompt.submit({ text: 'board titles are wrong' } as any)
  await settle()
  const ask = env.asked.at(-1)!
  expect(ask).toContain('Current title: Agent Board Titles')
  expect(ask).toContain('Latest request: board titles are wrong')
})

test('sending a prompt hides the previous reply until the next one lands', async ($, on) => {
  const env = { branch: 'main', reply: 'Some Task', asked: [] as string[] }
  const writes = harness(on, env)
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  await $.turn.complete({ answer: 'old answer' } as any)
  expect(writes.at(-1).lastReply).toBe('old answer')
  await $.prompt.submit({ text: 'next question' } as any)
  await settle()
  expect(writes.find(w => w.status === 'working').lastReply).toBeUndefined()
  expect(writes.at(-1).lastReply).toBeUndefined()
})

test('an engine-injected prompt (agent hand-back, task notice) keeps the last reply', async ($, on) => {
  const env = { branch: 'main', reply: 'Some Task', asked: [] as string[] }
  const writes = harness(on, env)
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  await $.turn.complete({ answer: 'old answer' } as any)
  await $.prompt.submit({ text: '[SYSTEM NOTIFICATION] task finished', isMeta: true } as any)
  await settle()
  expect(writes.at(-1).lastReply).toBe('old answer')
  expect(writes.at(-1).task).not.toContain('SYSTEM')
})

test('a restart or reload of the same session keeps its last reply', async ($, on) => {
  const saved = JSON.stringify({ sessionId: 'sess-1', title: 'repo', task: 'x', status: 'idle', lastActive: 1, lastReply: 'kept answer' })
  const env = { branch: 'main', reply: 'Some Task', asked: [] as string[], saved }
  const writes = harness(on, env)
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  expect(writes.at(-1).lastReply).toBe('kept answer')
  await settle()
})

test('a mod reload keeps the title, task and progress it already showed', async ($, on) => {
  const saved = JSON.stringify({ sessionId: 'sess-1', title: 'repo', task: 'fix the board', status: 'idle', lastActive: 1,
    summary: 'Agent Board Fix', done: 2, total: 5, step: 'Building' })
  const env = { branch: 'main', reply: 'Some Task', asked: [] as string[], saved }
  const writes = harness(on, env)
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  const card = writes.at(-1)
  expect(card.summary).toBe('Agent Board Fix')
  expect(card.task).toBe('fix the board')
  expect(card.done).toBe(2)
  expect(card.total).toBe(5)
  expect(card.step).toBe('Building')
  await settle()
})

test('a resumed conversation is titled from its earlier prompts at start, before any new prompt', async ($, on) => {
  const env = { branch: 'main', reply: 'Zeiss Parcel Lookup', asked: [] as string[] }
  const writes = harness(on, env)
  on('session.messages', () => ({ value: [
    { role: 'user', text: 'remember our zeis lookup? for parcel tool?', toolUses: [] },
    { role: 'assistant', text: 'Yes, the ESB employee-data search.', toolUses: [] },
    { role: 'user', text: '<system-reminder>noise</system-reminder>', toolUses: [] },
  ] }))
  await $.session.start({ cwd: '/x/xtobox', surface: 'terminal', isInteractive: true })
  await settle()
  expect(env.asked.at(-1)).toContain('Latest request: remember our zeis lookup? for parcel tool?')
  expect(writes.at(-1).summary).toBe('Zeiss Parcel Lookup')
  expect(writes.at(-1).task).toBe('remember our zeis lookup? for parcel tool?')
})

test('a queued message that starts its own turn after the last one ended shows as working', async ($, on) => {
  const env = { branch: 'main', reply: 'Some Task', asked: [] as string[] }
  const writes = harness(on, env)
  on('turn.start', () => ({ turnId: 't-1' }))
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  await $.prompt.submit({ text: 'first task' } as any)
  await settle()
  await $.prompt.submit({ text: 'sent while busy' } as any)
  await $.turn.complete({ answer: 'first done' } as any)
  await settle()
  expect(writes.at(-1).status).toBe('idle')
  await $.turn.start({ text: 'sent while busy' } as any)
  await settle()
  expect(writes.at(-1).status).toBe('working')
})

test('a message sent from the board shows its own text, not the plugin wrapper line', async ($, on) => {
  const env = { branch: 'main', reply: 'Some Task', asked: [] as string[] }
  const writes = harness(on, env)
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  await $.prompt.submit({ text: 'The agent-board plugin sent a message:\nmaybe i need to restart this claude tab?' } as any)
  await settle()
  expect(writes.at(-1).task).toBe('maybe i need to restart this claude tab?')
})

test('the card records when the agent went idle, and clears it when it works again', async ($, on) => {
  const env = { branch: 'main', reply: 'Some Task', asked: [] as string[] }
  const writes = harness(on, env)
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  expect(writes.at(-1).idleSince).toBe(1000)
  await $.prompt.submit({ text: 'do the thing' } as any)
  await settle()
  expect(writes.at(-1).idleSince).toBeUndefined()
  await $.turn.complete({ answer: 'done' } as any)
  await settle()
  expect(writes.at(-1).idleSince).toBe(1000)
})

test('the card carries the folder the agent runs in, for the board to start new agents there', async ($, on) => {
  const env = { branch: 'main', reply: 'Some Task', asked: [] as string[] }
  const writes = harness(on, env)
  await $.session.start({ cwd: '/x/xtobox', surface: 'terminal', isInteractive: true })
  expect(writes.at(-1).cwd).toBe('/x/xtobox')
  await settle()
})

test('after a turn the title follows the recent messages: changed when the work moved on, kept when it did not', async ($, on) => {
  const env = { branch: 'main', reply: 'Delay Investigation', asked: [] as string[] }
  const writes = harness(on, env)
  const messages = [
    { role: 'user', text: 'close tabs older than an hour' },
    { role: 'assistant', text: 'Added the tab reaper to the board app.' },
  ]
  on('session.messages', () => ({ value: messages }))
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  await $.prompt.submit({ text: 'why is the board slow' } as any)
  await settle()
  expect(writes.at(-1).summary).toBe('Delay Investigation')

  env.reply = 'Tab Auto Close'
  await $.turn.complete({ answer: 'done' } as any)
  await settle()
  const ask = env.asked.at(-1)!
  expect(ask).toContain('Current title: Delay Investigation')
  expect(ask).toContain('User: close tabs older than an hour')
  expect(ask).toContain('Agent: Added the tab reaper')
  expect(writes.at(-1).summary).toBe('Tab Auto Close')

  const saves = writes.length
  await $.turn.complete({ answer: 'done again' } as any)
  await settle()
  expect(writes.slice(saves).every(w => w.summary === 'Tab Auto Close')).toBe(true)
})
