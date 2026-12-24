import assert from 'node:assert/strict'
import test from 'node:test'

import type { Workspace } from '#src/integrations/container'
import { validateProposal } from '#src/validation'

const sha = 'a'.repeat(40)
const scripts = { test: 'node --test', 'format:check': 'prettier --check .' }
const patch = 'diff --git a/file b/file\n'

const fixture = (
  locks = ['package-lock.json'],
  packageManager?: string,
  original: Record<string, unknown> = scripts
) => {
  const commands: string[][] = []
  const proposed = { ...original }
  let applied = false
  const workspace: Workspace = {
    name: 'fixture',
    apply: (input) => {
      applied = input === patch
    },
    diff: () => (applied ? patch : ''),
    git: (action) => {
      if (action === 'ls-files') {
        return ['package.json', ...locks].map((name) => `100644 ${name}`).join('\n')
      }

      if (action === 'show') {
        return JSON.stringify({ scripts: applied ? proposed : original, packageManager })
      }

      return ''
    },
    execute: (...args) => {
      commands.push(args)

      return 0
    },
  }

  const validate = () => validateProposal(sha, patch, (task) => task(workspace))

  return { workspace, commands, proposed, validate }
}

test('only the six exact original script names run in a fixed order', () => {
  const { validate, commands } = fixture(['package-lock.json'], undefined, {
    check: 'verify',
    build: 'compile',
    ...scripts,
    lint: 'eslint .',
    typecheck: 'tsc',
    deploy: 'publish',
    'test:unit': 'run',
    'lint:fix': 'fix',
  })

  assert.equal(validate().status, 'passed')
  assert.deepEqual(commands, [
    ['npm', 'ci'],
    ['npm', 'run', 'typecheck'],
    ['npm', 'run', 'lint'],
    ['npm', 'run', 'format:check'],
    ['npm', 'run', 'test'],
    ['npm', 'run', 'build'],
    ['npm', 'run', 'check'],
  ])
})

test('no root manifest or no matching scripts needs manual review even without a lockfile', () => {
  const missing = fixture([])
  missing.workspace.git = () => ''
  const unsupported = fixture([], undefined, {
    'type-check': 'tsc',
    Lint: 'eslint',
    format: 'prettier',
    test: '  ',
    build: '',
    check: false,
  })
  unsupported.proposed.test = 'true'

  for (const { validate, commands } of [missing, unsupported]) {
    const result = validate()

    assert.equal(result.status, 'notValidated')
    assert(result.reason)
    assert.equal(result.install, 'skipped')
    assert.deepEqual(result.checks, [])
    assert.deepEqual(commands, [])
  }
})

test('only a locked install and each original check in the patched workspace can pass', () => {
  for (const [lock, version, command, install] of [
    ['package-lock.json', undefined, ['npm'], ['ci']],
    ['yarn.lock', 'yarn@4.19.0', ['corepack', 'yarn'], ['install', '--immutable']],
    ['pnpm-lock.yaml', 'pnpm@10.1.0', ['corepack', 'pnpm'], ['install', '--frozen-lockfile']],
  ] as const) {
    const { validate, commands, proposed } = fixture([lock], version)
    proposed.build = 'new command'

    const result = validate()

    assert.equal(result.status, 'passed')
    assert.equal(result.baseSHA, sha)
    assert.deepEqual(commands, [
      [...command, ...install],
      [...command, 'run', 'format:check'],
      [...command, 'run', 'test'],
    ])
  }
})

test('ambiguous locks, a different patch or a weakened script stop validation before install', () => {
  const changed = fixture()
  changed.proposed.test = 'true'
  const removed = fixture()
  delete removed.proposed.test
  const badPatch = fixture()
  badPatch.workspace.diff = () => 'different'

  for (const scenario of [
    changed,
    removed,
    badPatch,
    fixture([]),
    fixture(['yarn.lock', 'package-lock.json']),
    fixture(['yarn.lock'], 'pnpm@10.0.0'),
  ]) {
    assert.equal(scenario.validate().status, 'failed')
    assert.deepEqual(scenario.commands, [])
  }
})

test('validation stops if install edits tracked files, even when the command succeeds', () => {
  const { workspace, commands, validate } = fixture()
  const git = workspace.git
  workspace.git = (...args) => {
    if (args[0] === 'diff') {
      throw new Error('dirty')
    }

    return git(...args)
  }

  const result = validate()

  assert.equal(result.status, 'failed')
  assert.equal(result.install, 'failed')
  assert.deepEqual(commands, [['npm', 'ci']])
})

test('a normal check failure keeps the first reason and runs the remaining checks', () => {
  for (const lastStatus of [0, 1]) {
    const { workspace, validate } = fixture()
    workspace.execute = (_, action, name) => {
      if (action === 'ci') {
        return 0
      }

      return name === 'format:check' ? 2 : lastStatus
    }

    const result = validate()

    assert.equal(result.status, 'failed')
    assert.match(result.reason ?? '', /Check failed: format:check\..*code 2/)
    assert.deepEqual(result.checks, [
      { name: 'format:check', status: 'failed' },
      { name: 'test', status: lastStatus === 0 ? 'passed' : 'failed' },
    ])
  }
})

test('a nonzero install or a failed check that edits tracked files stops validation', () => {
  const install = fixture()
  install.workspace.execute = () => 1
  const failed = install.validate()

  assert.equal(failed.status, 'failed')
  assert.equal(failed.install, 'failed')
  assert(failed.checks.every((check) => check.status === 'skipped'))

  const { workspace, validate } = fixture()
  let dirty = false
  const git = workspace.git
  workspace.execute = (_, action) => {
    dirty = action === 'run'

    return dirty ? 1 : 0
  }

  workspace.git = (...args) => {
    if (dirty && args[0] === 'diff') {
      throw new Error('dirty')
    }

    return git(...args)
  }

  const result = validate()

  assert.equal(result.status, 'failed')
  assert.match(result.reason ?? '', /Tracked files changed/)
  assert.equal(result.checks[1]?.status, 'skipped')
})

test('a command infrastructure error skips later checks and does not leak command output', () => {
  const { workspace, validate } = fixture()
  workspace.execute = (_, action) => {
    if (action === 'run') {
      throw new Error('private output')
    }

    return 0
  }

  const result = validate()

  assert.equal(result.status, 'failed')
  assert.equal(result.install, 'passed')
  assert.deepEqual(result.checks, [
    { name: 'format:check', status: 'failed' },
    { name: 'test', status: 'skipped' },
  ])
  assert(!JSON.stringify(result).includes('private output'))
})

test('a container failure during discovery is not a missing check', () => {
  const result = validateProposal(sha, patch, () => {
    throw new Error('offline')
  })

  assert.equal(result.status, 'failed')
  assert.equal(result.install, 'skipped')
})
