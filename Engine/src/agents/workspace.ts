import { spawnSync } from 'node:child_process'

import { containerCLI } from '#src/integrations/container'

const parameters = {
  type: 'object',
  properties: { command: { type: 'string', minLength: 1 } },
  required: ['command'],
  additionalProperties: false,
}

const workspace = {
  name: 'workspace',
  label: 'Project workspace',
  description:
    'Run a Bash command in the disposable project. Read or edit files, install packages and run checks. Output is limited to the last 16,000 characters.',
  executionMode: 'sequential',
  parameters,
  execute: async (_id: string, { command }: { command: string }) => {
    const container = process.env.UPKEEP_CONTAINER

    if (!container || !/^upkeep-[0-9a-f-]{36}$/.test(container)) {
      throw new Error('No project workspace is available.')
    }

    // The model controls stdin only. The host never interprets the command.
    const result = spawnSync(
      containerCLI,
      [
        'exec',
        '-i',
        '-w',
        '/tmp/work',
        container,
        'setpriv',
        '--no-new-privs',
        '/bin/bash',
        '-c',
        '/usr/bin/timeout -k 5s 300s /bin/bash -s 2>&1 | /usr/bin/tail -c 64004; exit "${PIPESTATUS[0]}"',
      ],
      {
        env: { HOME: process.cwd(), PATH: '/usr/bin:/bin' },
        input: command,
        timeout: 315_000,
        encoding: 'utf8',
      }
    )

    if (result.error || result.status === null) {
      throw new Error('The workspace command exceeded a limit or Apple Container stopped.')
    }

    const output = Array.from(result.stdout + result.stderr)

    const text = `Exit ${result.status}\n${output.length > 16000 ? '[output truncated]\n' : ''}${output.slice(-16000).join('')}`

    return {
      content: [{ type: 'text', text }],
      details: { exitCode: result.status },
      isError: result.status !== 0,
    }
  },
}

const register = (pi: { registerTool: (tool: typeof workspace) => void }) => {
  pi.registerTool(workspace)
}

export default register
