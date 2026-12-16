import { expect, test } from 'claude-code/testing'

test('a question marks the tab waiting with its options; the local answer still wins when given', async ($, on) => {
  const writes: { path: string; text: string }[] = []
  on('fs.write', (_, e: any) => {
    writes.push({ path: e.path, text: e.text })
    return { value: undefined }
  })
  on('fs.exists', () => ({ value: false }))
  on('process.run', () => ({ value: { exitCode: 0, stdout: 'main\n', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }))
  on('env.get', () => ({ value: '/Users/test' }))
  on('clock.now', () => ({ value: 1000 }))
  on('clock.every', () => ({ value: undefined }))
  on('session.id', () => ({ value: 'sess-1' }))
  on('ui.close', () => ({ value: undefined }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('tool.call', () => ({ result: { questions: [], answers: { 'Which db?': 'Mongo' } } }))

  await $.session.start({ cwd: '/x/repo', surface: 'terminal', isInteractive: true })
  const questions = [{ question: 'Which db?', header: 'DB', multiSelect: false, options: [{ label: 'Mongo' }, { label: 'Postgres' }] }]
  const ran: any = await $.tool.call({ tool: 'AskUserQuestion', questions } as any)

  const states = writes.filter(w => w.path.includes('/sessions/')).map(w => JSON.parse(w.text))
  const waiting = states.find(s => s.status === 'waiting')
  expect(waiting.title).toBe('repo · main')
  expect(waiting.questions[0].options.map((o: any) => o.label)).toEqual(['Mongo', 'Postgres'])
  expect(states.at(-1).status).toBe('working')
  expect(ran.result.answers).toEqual({ 'Which db?': 'Mongo' })
})
