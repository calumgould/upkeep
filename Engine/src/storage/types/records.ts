import type { Plan, Schedule, Selection } from './requests.ts'

export type Verification = {
  code: string
  folder: string
  pin: string
  checks: string
  minimumTests: number
  minimumFiles: number
}

export type Trial = Verification & {
  plan: Plan
  trial: string
  base: string
  remote: string
  workflow?: string
  saved: string
  expires: number
}

export type Grant = Verification & {
  plan: Plan
  grant: string
  last: number
  period?: number
  running?: true
  problem?: string
  blocked?: string
  interrupted?: boolean
  recovery?: string
}

export type Summary = Pick<Selection, 'project' | 'repo' | 'owner'> & {
  id: string
  date: number
  outcome: 'updated' | 'review' | 'blocked' | 'current' | 'skipped' | 'preview' | 'reported'
  summary: string
  grant?: string
  hash?: string
}

export type Pending = { base: string; guidance: string; family?: string }

export type Entry = {
  profile: string
  report: Summary
  files: string
  hasDiff: boolean
  pending?: Pending
}

export type JobReceipt = { app: string; scripts: string; node: string; nodeHash: string }

export type State = {
  schedule: Schedule
  trials: Trial[]
  grants: Grant[]
  reports: Entry[]
  job?: JobReceipt
}

export type Evidence = {
  base?: string
  checks: string[]
  changes: string[]
  reasons: string[]
  next: string
  diff?: string
  sha?: string
}
