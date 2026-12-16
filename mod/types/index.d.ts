export type Option = { label: string; description?: string }
export type Question = { question: string; header: string; options: Option[]; multiSelect: boolean }
export type Status = 'working' | 'idle' | 'waiting'
export type Card = {
  sessionId: string
  title: string
  task: string
  status: Status
  lastActive: number
  toolUseId?: string
  questions?: Question[]
  lastReply?: string
  summary?: string
  // progress, from the task list: done of total, and the step in progress
  done?: number
  total?: number
  step?: string
  // what the main loop is doing right now (its latest tool call)
  activity?: string
  // the tab's terminal device, e.g. /dev/ttys003, for the board's jump-to-tab button
  tty?: string
  // when it last went idle (ms); absent while it works
  idleSince?: number
  // the folder it runs in
  cwd?: string
  // a permission the agent asks for while the board is open; answered with Allow / Deny / In terminal
  permission?: { id: string; tool: string; detail: string }
  // the main loop's subagents this turn
  subagents?: { id: string; title: string; status: string; activity: string }[]
  terminal?: string
}
