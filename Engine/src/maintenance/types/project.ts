import type { prompts } from '../policy.ts'

export type Preset = keyof typeof prompts

export type Workspaces = {
  patterns: string[]
  members: { dir: string; name: string }[]
  build: string
}

export type Project = {
  id: string
  preset: Preset
  pins?: {
    name: string
    fullSuite: boolean
    node: string
    yarn: string
    minimumFiles: number
    scriptsHash: string
    configHash: string
    workspaces?: Workspaces
    databaseCheck?: boolean
    workflow?: { name: string; hash: string }
    vercel?: string[]
    patch?: { name: string; path: string; spec: string; resolution: string; hash: string }
  }
}

export type Guidance = { prompt: string; notes?: string }
