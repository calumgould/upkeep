import type { z } from 'zod'

import type { requestSchema } from '../utils/parseRequest.ts'

type Request = z.infer<typeof requestSchema>

export type BrowserRequest = Extract<Request, { action: 'githubOwner' | 'repositories' }>
export type Command = Exclude<Request, BrowserRequest>
export type Schedule = Extract<Command, { action: 'setSchedule' }>['schedule']
export type Selection = Extract<Command, { action: 'preview' }>['selection']
export type Plan = Extract<Command, { action: 'trial' }>['plan']
