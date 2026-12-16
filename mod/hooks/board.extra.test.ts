import { expect, test } from 'claude-code/testing'
import { parseSlash, staleSessionIds, transcriptRows } from './register'

test('a board message starting with / is a slash command with its arguments', async () => {
  expect(parseSlash('/compact keep the diff')).toEqual({ command: 'compact', args: 'keep the diff' })
  expect(parseSlash('  /clear')).toEqual({ command: 'clear', args: '' })
  expect(parseSlash('fix /tmp paths')).toBeUndefined()
  expect(parseSlash('/')).toBeUndefined()
})

test('the transcript shows what the person and Claude said, tools as one line each, no tool results or reminders', async () => {
  const rows = transcriptRows([
    { role: 'user', text: 'fix the board <system-reminder>noise</system-reminder>', toolUses: [] },
    { role: 'assistant', text: 'Looking.', toolUses: [{ name: 'Bash', input: { description: 'Run tests' } }] },
    { role: 'user', text: '', toolUses: [], toolResults: [{ tool_use_id: 'x', text: 'ok', isError: false }] },
    { role: 'assistant', text: 'Done.', toolUses: [] },
  ] as any)
  expect(rows).toEqual([
    { role: 'user', text: 'fix the board' },
    { role: 'assistant', text: 'Looking.', tools: ['Run tests'] },
    { role: 'assistant', text: 'Done.' },
  ])
})

test('a starting tab sweeps the files of tabs that went quiet more than 10 minutes ago', async () => {
  const now = 1_000_000_000
  const cards = [
    { sessionId: 'live', lastActive: now - 30_000 },
    { sessionId: 'quiet', lastActive: now - 5 * 60_000 },
    { sessionId: 'dead', lastActive: now - 11 * 60_000 },
  ]
  expect(staleSessionIds(cards, now, 'live')).toEqual(['dead'])
  expect(staleSessionIds(cards, now, 'dead')).toEqual([])
})

test('a plan Claude proposes shows in the transcript as its own text, not just a tool line', async () => {
  const rows = transcriptRows([
    { role: 'assistant', text: '', toolUses: [{ name: 'ExitPlanMode', input: { plan: '# Rentals v3\n\n## Steps\n1. Book' } }] },
    { role: 'assistant', text: 'Plan below.', toolUses: [{ name: 'ExitPlanMode', input: { plan: '# Second' } }] },
    { role: 'assistant', text: '', toolUses: [{ name: 'ExitPlanMode', input: {} }] },
  ] as any)
  expect(rows).toEqual([
    { role: 'assistant', text: '# Rentals v3\n\n## Steps\n1. Book', tools: ['Proposing a plan'] },
    { role: 'assistant', text: 'Plan below.\n\n# Second', tools: ['Proposing a plan'] },
    { role: 'assistant', text: '', tools: ['Proposing a plan'] },
  ])
})
