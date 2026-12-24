import { execFileSync } from 'node:child_process'
import { lstatSync, realpathSync } from 'node:fs'
import { dirname, isAbsolute, join, resolve } from 'node:path'

import type { Change } from '#src/types/review'
import { PreviewError } from '#src/utils/errors'

const gitIn = (cwd: string, args: string[], input?: string) => {
  try {
    return execFileSync(
      '/usr/bin/git',
      [
        '--no-optional-locks',
        '-c',
        'core.hooksPath=/dev/null',
        '-c',
        'core.fsmonitor=false',
        '-c',
        'core.untrackedCache=false',
        '-c',
        'apply.ignoreWhitespace=no',
        ...args,
      ],
      {
        cwd,
        input,
        env: {
          PATH: '/usr/bin:/bin',
          HOME: '/var/empty',
          GIT_CONFIG_NOSYSTEM: '1',
          GIT_CONFIG_GLOBAL: '/dev/null',
          GIT_NO_REPLACE_OBJECTS: '1',
          GIT_NO_LAZY_FETCH: '1',
          GIT_ALLOW_PROTOCOL: '',
          GIT_TERMINAL_PROMPT: '0',
        },
        timeout: 30_000,
        maxBuffer: 4_194_304,
        encoding: 'utf8',
        stdio: ['pipe', 'pipe', 'pipe'],
      }
    ).trimEnd()
  } catch {
    throw new PreviewError(
      'Git could not check or apply this patch. Check the checkout and its permissions.'
    )
  }
}

const checkPaths = (root: string, changes: Change[]) => {
  for (const change of changes) {
    const file = join(root, change.path)
    let parent = dirname(file)

    while (parent !== root) {
      const stat = lstatSync(parent, { throwIfNoEntry: false })

      if (stat && !stat.isDirectory()) {
        throw new PreviewError('A changed path crosses a link or file. Check the local folder.')
      }

      parent = dirname(parent)
    }

    const stat = lstatSync(file, { throwIfNoEntry: false })

    if (change.kind === 'A' ? stat : !stat?.isFile() || stat.nlink !== 1) {
      throw new PreviewError(`Check the local path before applying: ${change.path}`)
    }
  }
}

export const checkCheckout = (
  root: string,
  repository: string,
  baseSHA: string,
  changes: Change[],
  patch: string
) => {
  const git = (...args: string[]) => gitIn(root, args)
  const dotGit = join(root, '.git')

  if (
    !isAbsolute(root) ||
    root === '/' ||
    root !== resolve(root) ||
    realpathSync(root) !== root ||
    !lstatSync(dotGit).isDirectory() ||
    !lstatSync(join(dotGit, 'config')).isFile() ||
    git('rev-parse', '--show-toplevel') !== root
  ) {
    throw new PreviewError(
      'Link the root of a standard local Git checkout, not a link or subfolder.'
    )
  }

  const keys = git('config', '--local', '--includes', '--name-only', '--list').split('\n')

  if (
    keys.some((key) =>
      /^(filter\.|core\.worktree|core\.sparsecheckout|extensions\.worktreeconfig)/i.test(key)
    )
  ) {
    throw new PreviewError('Use a full checkout without custom Git filters or worktree settings.')
  }

  const origin = git('config', '--local', '--get-all', 'remote.origin.url')
  const allowed = [
    `https://github.com/${repository}`,
    `git@github.com:${repository}`,
    `ssh://git@github.com/${repository}`,
  ]

  if (!allowed.some((url) => origin === url || origin === `${url}.git`)) {
    throw new PreviewError('The linked folder’s origin does not match this GitHub repository.')
  }

  if (
    git('symbolic-ref', '-q', 'HEAD') !== 'refs/heads/main' ||
    git('rev-parse', 'HEAD') !== baseSHA
  ) {
    throw new PreviewError('The linked checkout must be on main at the reviewed commit.')
  }

  const operations = [
    'index.lock',
    'MERGE_HEAD',
    'CHERRY_PICK_HEAD',
    'REVERT_HEAD',
    'rebase-apply',
    'rebase-merge',
    'sequencer',
  ]

  if (
    operations.some((name) => lstatSync(join(dotGit, name), { throwIfNoEntry: false })) ||
    git('ls-files', '-v', '-z')
      .split('\0')
      .some((entry) => entry && !entry.startsWith('H ')) ||
    git('status', '--porcelain=v1', '-z', '--untracked-files=all', '--ignore-submodules=none')
  ) {
    throw new PreviewError(
      'Finish any Git operation and use a clean checkout with no untracked files.'
    )
  }

  checkPaths(root, changes)
  const existing = changes.filter((file) => file.kind !== 'A')

  if (existing.length) {
    const paths = existing.map((file) => file.path)
    const hashes = git('hash-object', '--no-filters', '--', ...paths).split('\n')

    if (existing.some((file, index) => hashes[index] !== file.before)) {
      throw new PreviewError('The local files differ from the reviewed base. Check your checkout.')
    }
  }

  gitIn(root, ['apply', '--check', '--index', '--whitespace=nowarn', '-'], patch)
}

export const applyToCheckout = (root: string, patch: string) => {
  gitIn(root, ['apply', '--whitespace=nowarn', '-'], patch)
}
