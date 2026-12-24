import { mkdtempDisposableSync } from 'node:fs'

import runPi from '#src/agents/pi'
import previewInContainer, { withWorkspace } from '#src/integrations/container'
import { snapshot } from '#src/integrations/github'
import { checkProject, saveReport } from '#src/storage/reports'
import type { Preview } from '#src/types/preview'
import { messageFor } from '#src/utils/errors'

import { validateProposal, validationMarkdown } from './validation.ts'

const run = (request: Preview) => {
  using scratch = mkdtempDisposableSync('/private/tmp/upkeep-')

  const { sha, archive } = snapshot(request.owner, request.repo)

  const { response, diff } = previewInContainer(scratch.path, archive, (name) =>
    runPi(request, scratch.path, name)
  )

  const validation = diff
    ? validateProposal(sha, diff, (task) => withWorkspace(scratch.path, archive, task))
    : undefined

  return { sha, diff, validation, ...response }
}

const preview = (request: Preview) => {
  const start = performance.now()

  checkProject(request)

  const heading = `# ${request.owner}/${request.repo} · main`

  const metadata = (actual?: Preview['thinking']) => {
    const elapsed = Math.round(performance.now() - start)
    const duration = elapsed < 1000 ? `${elapsed} ms` : `${(elapsed / 1000).toFixed(1)} s`

    return [
      `Run mode: ${request.runMode === 'reportOnly' ? 'Report only' : 'Manual review'}`,
      `Pi provider: ${request.provider}`,
      `Pi model: ${request.model}`,
      actual ? `Thinking: ${actual}` : `Requested thinking: ${request.thinking}`,
      `Duration: ${duration}`,
    ].join('\n')
  }

  try {
    const { sha, diff, summary, thinkingLevel, validation } = run(request)
    const title = diff ? 'Changes proposed' : 'No changes made'
    const checks = validation ? `${validationMarkdown(validation)}\n\n` : ''
    const markdown = `${heading}\n\nCommit: ${sha}\n${metadata(thinkingLevel)}\n\n${checks}## Pi summary\n\n${summary}\n`

    return saveReport(request, 'preview', title, markdown, diff, validation)
  } catch (error) {
    const markdown = `${heading}\n\n${metadata()}\n\n## Run failed\n\n${messageFor(error)}\n`

    return saveReport(request, 'blocked', 'Run failed', markdown)
  }
}

export default preview
