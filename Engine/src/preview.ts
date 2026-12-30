import { mkdtempDisposableSync } from 'node:fs'

import runPi from '#src/agents/pi'
import previewInContainer, { withWorkspace } from '#src/integrations/container'
import { snapshot } from '#src/integrations/github'
import { changedFiles } from '#src/integrations/pullRequest'
import { checkApproval, checkProject, saveReport } from '#src/storage/reports'
import { runModeTitle, type Preview } from '#src/types/preview'
import type { Change } from '#src/types/review'
import { messageFor, PreviewError } from '#src/utils/errors'

import { checkScheduledPublishing, publishValidated, ScheduledSkip } from './review.ts'
import { validateProposal, validationMarkdown } from './validation.ts'

const run = (request: Preview) => {
  using scratch = mkdtempDisposableSync('/private/tmp/upkeep-')

  const { approval } = request

  if (approval) {
    checkApproval(request.profile, approval, request.runMode)
  }

  const { sha, archive, user, repositoryID } = snapshot(request.owner, request.repo)

  const expected = request.scheduledTarget ?? approval

  if (expected && (expected.ownerID !== user.id || expected.repositoryID !== repositoryID)) {
    throw new PreviewError('The GitHub account or repository changed. Start a new run.')
  }

  checkScheduledPublishing(request)

  const { response, diff } = previewInContainer(scratch.path, archive, (name) =>
    runPi(request, scratch.path, name)
  )

  let changes: Change[] = []
  const validation = diff
    ? validateProposal(
        sha,
        diff,
        (task) => withWorkspace(scratch.path, archive, task),
        (workspace) => {
          if (approval) {
            changes = changedFiles(workspace)
          }
        }
      )
    : undefined

  return { sha, diff, validation, changes, ...response }
}

const preview = (request: Preview) => {
  const start = performance.now()

  checkProject(request)

  const heading = `# ${request.owner}/${request.repo} · main`

  const metadata = (actual?: Preview['thinking']) => {
    const elapsed = Math.round(performance.now() - start)
    const duration = elapsed < 1000 ? `${elapsed} ms` : `${(elapsed / 1000).toFixed(1)} s`

    return [
      `Run mode: ${runModeTitle[request.runMode]}`,
      `Pi provider: ${request.provider}`,
      `Pi model: ${request.model}`,
      actual ? `Thinking: ${actual}` : `Requested thinking: ${request.thinking}`,
      `Duration: ${duration}`,
    ].join('\n')
  }

  let result
  let report

  try {
    result = run(request)
    const { sha, diff, summary, thinkingLevel, validation } = result
    const title = diff ? 'Changes proposed' : 'No changes made'
    const checks = validation ? `${validationMarkdown(validation)}\n\n` : ''
    const markdown = `${heading}\n\nCommit: ${sha}\n${metadata(thinkingLevel)}\n\n${checks}## Pi summary\n\n${summary}\n`

    report = saveReport(request, 'preview', title, markdown, diff, validation)
  } catch (error) {
    const title = error instanceof ScheduledSkip ? 'Run skipped' : 'Run failed'
    const markdown = `${heading}\n\n${metadata()}\n\n## ${title}\n\n${messageFor(error)}\n`

    return saveReport(request, 'blocked', title, markdown)
  }

  return publishValidated(request, report, result)
}

export default preview
