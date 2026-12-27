import { execFileSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'

import { z } from 'zod'

import { messageFor, PreviewError } from '#src/utils/errors'

export const containerCLI = '/usr/local/bin/container'
export const image = 'upkeep:node26-pg15'

export interface Workspace {
  name: string
  git: (...args: string[]) => string
  diff: () => string
  apply: (patch: string) => void
  execute: (...args: string[]) => { status: number; output: string }
}

// The archive goes over stdin. The container has no host mounts or credentials.
export const withWorkspace = <T>(
  scratch: string,
  archive: Buffer,
  task: (workspace: Workspace) => T,
  mode: 'validation' | 'preview' = 'validation'
) => {
  const name = `upkeep-${randomUUID()}`

  const run = (args: string[], input?: Buffer, command = false) => {
    try {
      return execFileSync(containerCLI, args, {
        env: { HOME: scratch, PATH: '/usr/bin:/bin' },
        cwd: scratch,
        input,
        stdio: 'pipe',
        encoding: 'utf8',
        timeout: command ? 315_000 : 90_000,
        killSignal: 'SIGKILL',
        maxBuffer: 4 * 1024 * 1024,
      })
    } catch (error) {
      if (
        command &&
        error instanceof Error &&
        (('status' in error && error.status === 124) ||
          ('code' in error && error.code === 'ETIMEDOUT'))
      ) {
        throw new PreviewError('The command exceeded five minutes.')
      }

      if (args[0] === 'image') {
        throw new PreviewError(
          `Start Apple Container and build ${image} using the setup steps in Upkeep’s README.`
        )
      }

      throw new PreviewError(
        'Apple Container could not complete the run. Check the service and project size.'
      )
    }
  }

  const exec = ['exec', '-w', '/tmp/work', name]

  const gitCommand = ['git', '-c', 'core.hooksPath=/dev/null']
  const git = (...args: string[]) => run([...exec, ...gitCommand, ...args])

  run(['image', 'inspect', image])

  let started = false
  let result

  const remove = (failure?: string) => {
    try {
      run(['delete', '--force', name])
    } catch {
      if (started) {
        const warning = `Upkeep couldn’t remove ${name}. Check Apple Container.`

        throw new PreviewError(failure ? `${failure} ${warning}` : warning)
      }
    }
  }

  try {
    run([
      'run',
      '--progress',
      'none',
      '--rm',
      '--detach',
      '--name',
      name,
      '--user',
      'node',
      '--cap-drop',
      'ALL',
      '--init',
      '--cpus',
      '6',
      '--memory',
      '6G',
      '--ulimit',
      'nproc=512',
      '-e',
      'CI=1',
      '-e',
      'PATH=/home/node/.local/bin:/usr/lib/postgresql/15/bin:/usr/local/bin:/usr/bin:/bin',
      '-e',
      'COREPACK_ENABLE_AUTO_PIN=0',
      '-e',
      'COREPACK_ENABLE_DOWNLOAD_PROMPT=0',
      '-e',
      'EXPO_NO_TELEMETRY=1',
      image,
      'sleep',
      '1800',
    ])

    started = true

    let corepackAttempted = false
    const prepareCorepack = () => {
      run([
        'exec',
        '-w',
        '/home/node',
        name,
        'sh',
        '-c',
        'timeout 60s npm install --global --prefix /home/node/.local --ignore-scripts --no-fund --no-audit --fetch-retries 1 corepack@0.37.0 && corepack enable || true',
      ])
      corepackAttempted = true
    }

    if (mode === 'preview') {
      prepareCorepack()
    }

    run(['exec', name, 'mkdir', '/tmp/work'])

    run(
      [
        'exec',
        '-i',
        '-w',
        '/tmp/work',
        name,
        'tar',
        '-xzf',
        '-',
        '--strip-components=1',
        '--no-same-owner',
        '--exclude=.git',
        '--exclude=node_modules',
        '--exclude=.env',
        '--exclude=.env.*',
        '--exclude=.npmrc',
        '--exclude=.netrc',
        '--exclude=.ssh',
        '--exclude=.aws',
        '--exclude=*.pem',
        '--exclude=*.key',
      ],
      archive
    )

    git('init', '--quiet', '--initial-branch=main')
    git('add', '--force', '--all')

    git(
      '-c',
      'user.name=Upkeep',
      '-c',
      'user.email=upkeep@example.invalid',
      'commit',
      '--quiet',
      '--allow-empty',
      '-m',
      'chore: record preview baseline'
    )

    const base = git('rev-parse', 'HEAD').trim()

    run([...exec, 'sh', '-c', 'echo node_modules/ >> .git/info/exclude'])

    result = task({
      name,
      git,
      diff: () =>
        git('diff', '--cached', '--no-ext-diff', '--no-textconv', '--no-color', base, '--'),
      apply: (patch) =>
        run(
          [
            'exec',
            '-i',
            '-w',
            '/tmp/work',
            name,
            ...gitCommand,
            'apply',
            '--index',
            '--whitespace=nowarn',
            '-',
          ],
          Buffer.from(patch)
        ),
      execute: (...args) => {
        if (args[0] === 'corepack' && !corepackAttempted) {
          prepareCorepack()
        }

        // Only the guest reports a script exit code. Container and timeout failures throw.
        const reply = run(
          [
            ...exec,
            'setpriv',
            '--no-new-privs',
            '/usr/bin/timeout',
            '-k',
            '5s',
            '300s',
            'node',
            '--input-type=module',
            '-e',
            `import { spawn } from 'node:child_process'
             import { once } from 'node:events'
             import { lstatSync } from 'node:fs'
             import { homedir } from 'node:os'

             const files = ['.npmrc', homedir() + '/.npmrc']

             if (files.some(file => lstatSync(file, { throwIfNoEntry: false }))) {
               console.log('npmrc')
             } else {
               const [command, ...args] = process.argv.slice(1)
               const child = spawn(command, args, { stdio: ['ignore', 'pipe', 'pipe'] })
               let tail = Buffer.alloc(0)
               let truncated = false
               const capture = chunk => {
                 const output = Buffer.concat([tail, chunk])
                 truncated ||= output.length > 16384
                 tail = output.subarray(-16384)
               }
               child.stdout.on('data', capture)
               child.stderr.on('data', capture)
               try {
                 const [status] = await once(child, 'close')
                 const start = truncated ? tail.indexOf(10) + 1 : 0
                 const output = status === 0 || (truncated && !start) ? '' : tail.toString('utf8', start)
                 console.log(JSON.stringify({ status, output }))
               } catch {
                 console.log(JSON.stringify({ status: null, output: '' }))
               }
             }`,
            '--',
            ...args,
          ],
          undefined,
          true
        ).trim()

        if (reply === 'npmrc') {
          throw new PreviewError('Remove .npmrc from the patch or the commands that create it.')
        }

        const result = z
          .object({ status: z.int().min(0).max(255), output: z.string() })
          .safeParse(JSON.parse(reply))

        if (!result.success) {
          throw new PreviewError('The command could not start or stopped unexpectedly.')
        }

        return result.data
      },
    })
  } catch (error) {
    remove(messageFor(error))
    throw error
  }

  remove()

  return result
}

const previewInContainer = <T>(scratch: string, archive: Buffer, task: (name: string) => T) =>
  withWorkspace(
    scratch,
    archive,
    ({ name, git, diff }) => {
      const response = task(name)

      git('add', '--all')

      return { response, diff: diff() }
    },
    'preview'
  )

export default previewInContainer
