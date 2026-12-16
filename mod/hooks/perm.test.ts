import { expect, test } from 'claude-code/testing'
import { subagentRows } from './register'

// A board that is open or not, and an answer that may be waiting in answers/.
function harness(on: any, env: { boardOpen: boolean; answer?: string; agents?: any[] }) {
  const writes: any[] = []
  let now = 100_000
  on('fs.write', (_: any, e: any) => {
    if (e.path.includes('/sessions/')) writes.push(JSON.parse(e.text))
    return { value: undefined }
  })
  on('fs.stat', (_: any, e: any) => {
    if (e.path.endsWith('/board-open') && env.boardOpen) return { value: { kind: 'file', size: 0, mtimeMs: now - 1000, isLink: false } }
    return { deny: 'no such file' }
  })
  on('fs.exists', (_: any, e: any) => ({ value: !!env.answer && e.path.includes('/answers/') && e.path.includes('perm-') }))
  on('fs.read', (_: any, e: any) => ({ value: e.path.includes('/answers/') ? env.answer ?? '' : '' }))
  on('fs.list', () => ({ value: [] }))
  on('process.run', () => ({ value: { exitCode: 0, stdout: 'main\n', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }))
  on('env.get', () => ({ value: '/Users/test' }))
  on('clock.now', () => ({ value: now }))
  on('clock.sleep', (_: any, e: any) => { now += e.ms ?? 500; return { value: undefined } })
  on('clock.every', () => ({ value: undefined }))
  on('session.id', () => ({ value: 'sess-1' }))
  on('session.messages', () => ({ value: [] }))
  on('command.list', () => ({ value: [] }))
  on('agent.list', () => ({ value: env.agents ?? [] }))
  on('ui.close', () => ({ value: undefined }))
  on('session.start', (_: any, e: any) => ({ cwd: e.cwd }))
  on('classic.PermissionRequest', () => ({}))
  on('turn.complete', () => ({ text: '' }))
  on('model.complete', () => ({ value: { isAnswered: true, text: 'Some Task', usage: {} } }))
  return writes
}

const ask = { hook_event_name: 'PermissionRequest', tool_name: 'Bash', tool_input: { command: 'npm test' }, session_id: 's', transcript_path: '/t', cwd: '/x' }

async function settle() {
  for (let i = 0; i < 500; i++) await Promise.resolve()
}

test('with the board closed a permission request goes straight to the terminal', async ($, on) => {
  const writes = harness(on, { boardOpen: false })
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  const result: any = await ($ as any).classic.PermissionRequest(ask)
  expect(result.decision).toBeUndefined()
  expect(writes.some(w => w.permission)).toBe(false)
  await settle()
})

test('with the board open the card asks, and Allow on the board allows the call', async ($, on) => {
  const writes = harness(on, { boardOpen: true, answer: JSON.stringify({ decision: 'allow' }) })
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  const result: any = await ($ as any).classic.PermissionRequest(ask)
  expect(result.decision).toEqual({ behavior: 'allow' })
  const asked = writes.find(w => w.permission)
  expect(asked.status).toBe('waiting')
  expect(asked.permission.detail).toBe('npm test')
  expect(writes.at(-1).permission).toBeUndefined()
  await settle()
})

test('Deny on the board denies, and "In terminal" hands it to the terminal prompt', async ($, on) => {
  const env = { boardOpen: true, answer: JSON.stringify({ decision: 'deny' }) }
  harness(on, env)
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  const denied: any = await ($ as any).classic.PermissionRequest(ask)
  expect(denied.decision.behavior).toBe('deny')
  env.answer = JSON.stringify({ decision: 'terminal' })
  const handed: any = await ($ as any).classic.PermissionRequest(ask)
  expect(handed.decision).toBeUndefined()
  await settle()
})

test("the card lists the main loop's subagents of this turn: running ones, and finished ones since the prompt", async () => {
  const rows = subagentRows([
    { id: 'a', description: 'Find callers', taskStatus: 'running', label: 'Reading Foo.java', startTime: 500, kind: 'local_agent' },
    { id: 'b', description: 'Review diff', taskStatus: 'completed', label: 'done', startTime: 600, kind: 'local_agent' },
    { id: 'c', description: 'Old task', taskStatus: 'completed', label: 'x', startTime: 100, kind: 'local_agent' },
    { id: 'd', description: 'Nested', taskStatus: 'running', label: 'y', startTime: 700, kind: 'local_agent', parentId: 'a' },
  ] as any, 400)
  expect(rows).toEqual([
    { id: 'a', title: 'Find callers', status: 'running', activity: 'Reading Foo.java' },
    { id: 'b', title: 'Review diff', status: 'completed', activity: 'done' },
  ])
})

test('a finished turn fills the progress bar: tasks left open are closed', async ($, on) => {
  const writes = harness(on, { boardOpen: false })
  on('tool.call', () => ({ result: {} }))
  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  await $.tool.call({ tool: 'TodoWrite', todos: [
    { content: 'a', status: 'completed', activeForm: 'A' },
    { content: 'b', status: 'in_progress', activeForm: 'B' },
    { content: 'c', status: 'pending', activeForm: 'C' },
  ] } as any)
  expect(writes.at(-1)).toMatchObject({ done: 1, total: 3 })
  await ($ as any).turn.complete({ answer: 'done' })
  await settle()
  expect(writes.at(-1)).toMatchObject({ status: 'idle', done: 3, total: 3 })
})
