import { stripVTControlCharacters } from 'node:util'

import { z } from 'zod'

import type { Workspace } from '#src/integrations/container'
import { validation, type Validation } from '#src/types/preview'
import { PreviewError } from '#src/utils/errors'

const checkNames = ['typecheck', 'lint', 'format:check', 'test', 'build', 'check']

const lockfiles = new Map([
  ['package-lock.json', 'npm'],
  ['npm-shrinkwrap.json', 'npm'],
  ['yarn.lock', 'yarn'],
  ['pnpm-lock.yaml', 'pnpm'],
  ['bun.lock', 'bun'],
  ['bun.lockb', 'bun'],
] as const)

const project = ({ git }: Workspace) => {
  const files = git(
    'ls-files',
    '--format=%(objectmode) %(path)',
    '--',
    'package.json',
    ...lockfiles.keys()
  )
    .trim()
    .split('\n')
  const present = (name: string) => files.some((file) => file.endsWith(` ${name}`))
  const regular = (name: string) =>
    files.some((file) => file === `100644 ${name}` || file === `100755 ${name}`)

  if (!present('package.json')) {
    return undefined
  }

  if (!regular('package.json')) {
    throw new PreviewError('Check that the project has a regular root package.json file.')
  }

  const { scripts, packageManager } = z
    .object({
      scripts: z.record(z.string(), z.unknown()).default({}),
      packageManager: z.string().optional(),
    })
    .parse(JSON.parse(git('show', ':package.json')))

  const locked = () => {
    const locks = [...lockfiles].filter(([name]) => present(name))
    const [lock, manager] = locks[0] ?? []

    if (locks.length !== 1 || !lock || !regular(lock) || !manager || manager === 'bun') {
      throw new PreviewError('Keep one root lockfile for npm, Yarn 4 or pnpm.')
    }

    if (
      packageManager !== undefined &&
      (!/^(npm|yarn|pnpm)@\d+\.\d+\.\d+(?:\+[a-zA-Z0-9.-]+)?$/.test(packageManager) ||
        !packageManager.startsWith(`${manager}@`) ||
        (manager === 'yarn' && !packageManager.startsWith('yarn@4.')))
    ) {
      throw new PreviewError('Match packageManager to the root lockfile. Use npm, Yarn 4 or pnpm.')
    }

    return { lock, manager, packageManager } as const
  }

  return { scripts, locked }
}

const installs = {
  npm: ['ci'],
  yarn: ['install', '--immutable'],
  pnpm: ['install', '--frozen-lockfile'],
}

const failureOutput = (output: string) => {
  const lines = stripVTControlCharacters(output)
    .replace(/\r\n?/g, '\n')
    .replace(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f\p{Bidi_Control}]/gu, '')
    .trim()
    .split('\n')

  const sensitive =
    /password|passwd|secret|token|authorization|cookie|api[_-]?key|private key|bearer\s|_auth|credentials|\b[A-Z_]+_URL\s*=|\b(?:gh[pousr]_|github_pat_|sk-|npm_|AKIA)[\w-]{10,}|[\w+-]{40,}/i

  return lines
    .slice(-50)
    .map((line) => {
      if (sensitive.test(line)) {
        return '[redacted]'
      }

      return line.replace(/\b[a-z][a-z0-9+.-]*:\/\/\S+/gi, '[URL]')
    })
    .join('\n')
    .slice(-3072)
    .trim()
}

export const validateProposal = (
  baseSHA: string,
  patch: string,
  inWorkspace: (task: (workspace: Workspace) => void) => void,
  inspectPatch?: (workspace: Workspace) => void
): Validation => {
  const result: Validation = {
    baseSHA,
    status: 'failed',
    install: 'skipped',
    checks: [],
  }

  let failure = 'Check Apple Container and try again.'

  try {
    inWorkspace((workspace) => {
      const { apply, diff, git, execute } = workspace
      failure = 'Check the original root package.json and lockfile.'
      const original = project(workspace)

      for (const name of checkNames) {
        const script = original?.scripts[name]

        if (typeof script === 'string' && script.trim()) {
          result.checks.push({ name, status: 'skipped' })
        }
      }

      if (!original || !result.checks.length) {
        result.status = 'notValidated'
        result.reason = original
          ? 'No supported checks in the original root package.json. Review the diff manually.'
          : 'No package.json at the project root. Review the diff manually.'

        return
      }

      const originalLock = original.locked().lock

      failure = 'Git could not reproduce the exact patch. Review the diff for unsupported changes.'
      apply(patch)

      if (patch.includes('\uFFFD') || diff() !== patch) {
        throw new PreviewError(failure)
      }

      failure = 'Check the proposed root package.json and lockfile.'
      const proposed = project(workspace)

      if (!proposed) {
        throw new PreviewError('The proposal removes the root package.json.')
      }

      for (const check of result.checks) {
        const { name } = check

        if (original.scripts[name] !== proposed.scripts[name]) {
          check.status = 'failed'
          throw new PreviewError(
            `The script ${name} is missing or changed. Check package.json and the diff.`
          )
        }
      }

      const { lock, manager, packageManager } = proposed.locked()

      if (originalLock !== lock) {
        throw new PreviewError('The proposal switches lockfiles. Keep the original lockfile type.')
      }

      inspectPatch?.(workspace)
      result.manager = manager
      const tree = git('write-tree').trim()
      const command =
        manager === 'npm'
          ? ['npm']
          : ['corepack', manager === 'yarn' && !packageManager ? 'yarn@4' : manager]
      const run = (args: string[]) => {
        const { status, output } = execute(...command, ...args)

        if (status !== 0 && output) {
          const excerpt = failureOutput(output)

          if (excerpt) {
            const step = args[0] === 'run' ? args[1] : 'install'
            result.diagnostics = `${result.diagnostics ?? ''}${step} (exit ${status})\n${excerpt}\n\n`
          }
        }

        try {
          git('diff', '--quiet', '--no-ext-diff', '--no-textconv', tree, '--')
          git('diff', '--cached', '--quiet', tree, '--')
        } catch {
          throw new PreviewError(
            'Tracked files changed or Git could not verify them. Review the command for automatic edits.'
          )
        }

        return status
      }

      failure = `Locked ${manager} install failed. Check the lockfile, dependencies and network.`
      result.install = 'failed'
      const install = run(installs[manager])

      if (install !== 0) {
        throw new PreviewError(`The command exited with code ${install}.`)
      }

      result.install = 'passed'

      for (const check of result.checks) {
        failure = `Check failed: ${check.name}. Review the script and the diff.`
        check.status = 'failed'
        const status = run(['run', check.name])

        if (status === 0) {
          check.status = 'passed'
        } else {
          result.reason ??= `${failure} The command exited with code ${status}.`
        }
      }

      failure = 'Could not finish validation. Check Apple Container.'
    })

    if (!result.reason) {
      return validation.parse({ ...result, status: 'passed' })
    }
  } catch (error) {
    result.status = 'failed'
    const reason =
      error instanceof PreviewError && error.message !== failure
        ? `${failure} ${error.message}`
        : failure
    result.reason = result.reason ? `${result.reason} ${reason}` : reason
  }

  return result
}

export const validationMarkdown = ({
  status,
  install,
  manager,
  checks,
  reason,
  diagnostics,
}: Validation) => {
  const title = { passed: 'Passed', failed: 'Failed', notValidated: 'Not validated' }[status]

  return [
    `## Independent validation: ${title}`,
    '',
    `- Locked install${manager ? ` (${manager})` : ''}: ${install}`,
    ...checks.map((check) => `- \`${check.name}\`: ${check.status}`),
    ...(reason ? ['', reason] : []),
    ...(diagnostics
      ? ['', '### Failed command output (excerpt)', '', diagnostics.trim().replace(/^/gm, '    ')]
      : []),
  ].join('\n')
}
