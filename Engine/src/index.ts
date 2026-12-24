import { readFileSync } from 'node:fs'

import type { z } from 'zod'

import { piModels } from '#src/agents/piModels'
import { githubOwner, repositories } from '#src/integrations/github'
import { details, history } from '#src/storage/reports'
import { request } from '#src/types/preview'
import { messageFor, PreviewError } from '#src/utils/errors'

import preview from './preview.ts'
import checkSetup from './setup.ts'

const handle = (command: z.infer<typeof request>) => {
  switch (command.action) {
    case 'piModels':
      return piModels()
    case 'checkSetup':
      return checkSetup()
    case 'githubOwner':
      return { owner: githubOwner() }
    case 'repositories':
      return repositories()
    case 'status':
      return { reports: history(command.profile, command.project) }
    case 'details':
      return details(command.profile, command.id)
    case 'preview':
      return { report: preview(command) }
  }
}

try {
  process.umask(0o077)

  if (process.argv.length !== 3 || process.argv[2] !== '--app') {
    throw new PreviewError('Start a run from Upkeep.')
  }

  const command = request.parse(JSON.parse(readFileSync(0, 'utf8')))

  process.stdout.write(JSON.stringify(handle(command)))
} catch (error) {
  process.stdout.write(JSON.stringify({ error: messageFor(error) }))
  process.exitCode = 1
}
