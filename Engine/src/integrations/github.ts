import { mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'

import { discover } from '../maintenance/dependencies.ts'
import type { Update } from '../maintenance/types/inspection.ts'
import type { Project } from '../maintenance/types/project.ts'
import { repositoryName } from '../storage/utils/validation.ts'
import type { Run } from '../types/run.ts'
import { check, digest, json, object, recordArray, uniqueRecord } from '../utils/core.ts'
import { requireSafe } from '../utils/errors.ts'

import { binaryPreflight } from './tools.ts'

const env = {
  GH_HOST: 'github.com',
  GH_PROMPT_DISABLED: '1',
  GH_NO_UPDATE_NOTIFIER: '1',
  GIT_CONFIG_GLOBAL: '/dev/null',
  GIT_CONFIG_NOSYSTEM: '1',
  GIT_TERMINAL_PROMPT: '0',
  GIT_ALLOW_PROTOCOL: 'https',
  GIT_ATTR_NOSYSTEM: '1',
  GIT_LFS_SKIP_SMUDGE: '1',
}

export const repositoryPage = (owner: string, page: number, command: Run, gh: string) => {
  const get = (endpoint: string) =>
    command(
      'Read GitHub repositories',
      gh,
      ['api', '--hostname', 'github.com', '--method', 'GET', endpoint],
      {
        env,
        seconds: 15,
      }
    ).stdout
  const user = uniqueRecord(get('user'))
  const mismatch = 'Check the active GitHub account in GitHub CLI.'
  requireSafe(
    user.type === 'User' &&
      user.login === owner &&
      typeof user.id === 'number' &&
      Number.isSafeInteger(user.id) &&
      user.id > 0,
    mismatch
  )

  const rows = recordArray(
    get(`user/repos?affiliation=owner&visibility=all&per_page=100&page=${page}`)
  )
  check(rows.length <= 100, 'Invalid GitHub response')
  const repositories: string[] = []

  for (const row of rows) {
    const account = object(row.owner)

    if (account.type !== 'User') {
      continue
    }

    requireSafe(
      account.login === owner &&
        account.id === user.id &&
        typeof row.name === 'string' &&
        row.full_name === `${owner}/${row.name}`,
      mismatch
    )

    if (
      row.fork !== false ||
      row.archived !== false ||
      row.disabled !== false ||
      row.default_branch !== 'main' ||
      typeof row.private !== 'boolean' ||
      (row.visibility !== undefined && row.visibility !== (row.private ? 'private' : 'public'))
    ) {
      continue
    }

    try {
      repositories.push(repositoryName(row.name))
    } catch {
      // GitHub permits names that Upkeep profiles cannot store.
      continue
    }
  }

  return { owner, repositories, more: rows.length === 100 }
}

/** Git uses this same advertised old object ID in its conditional ref update. */
export const pushHook = (base: string, sha: string) => {
  check(/^[a-f0-9]{40}$/.test(base) && /^[a-f0-9]{40}$/.test(sha), 'Invalid push IDs')

  return `#!/bin/sh
read -r local_ref local_sha remote_ref remote_sha || exit 1
[ "$local_sha" = '${sha}' ] || exit 1
[ "$remote_ref" = 'refs/heads/main' ] || exit 1
[ "$remote_sha" = '${base}' ] || exit 1
if read -r extra; then exit 1; fi
exit 0
`
}

export const verifyPayload = (
  project: Project,
  before: Record<string, string>,
  files: Record<string, string>,
  changes: Update[]
) => {
  const allowed = new Set([
    'package.json',
    ...(project.pins?.workspaces?.members ?? []).map(({ dir }) => `${dir}/package.json`),
  ])
  const comments = (text: string) =>
    text.split('\n').flatMap((line, index) => (/(?:^|\s)#/.test(line) ? [[index, line]] : []))
  check(
    Object.hasOwn(files, 'yarn.lock') &&
      files['yarn.lock'] !== before['yarn.lock'] &&
      JSON.stringify(comments(files['yarn.lock'])) ===
        JSON.stringify(comments(before['yarn.lock'])),
    'Check the Yarn lockfile comments'
  )
  check(
    changes.every(({ path }) => allowed.has(path) && Object.hasOwn(files, path)),
    'Missing dependency change'
  )

  for (const [path, text] of Object.entries(files)) {
    if (path === 'yarn.lock') {
      continue
    }

    check(allowed.has(path) && before[path] !== text, 'Unexpected manifest path')
    const manifest = uniqueRecord(before[path])
    check(before[path] === JSON.stringify(manifest, null, 2) + '\n', 'Unexpected manifest format')

    for (const item of changes.filter((change) => change.path === path)) {
      const { name, section, spec, latest } = item
      check(
        (section === 'dependencies' || section === 'devDependencies') &&
          /^[~^]?\d+(?:\.\d+\.\d+)?$/.test(spec) &&
          item.lookup === name,
        'Unexpected dependency edit'
      )
      const deps = object(manifest[section])
      const [approved] = discover(project, [item], new Map([[name, latest]]))
      check(
        Object.hasOwn(deps, name) &&
          deps[name] === spec &&
          approved &&
          approved.group !== 'pinned' &&
          approved.group === item.group,
        'Unexpected package change'
      )
      deps[name] = spec.replace(/\d.*$/, latest)
    }

    check(
      text === JSON.stringify(manifest, null, 2) + '\n',
      'Expected only approved dependency versions'
    )
  }
}

export const fingerprint = (base: string, files: Record<string, string>) => {
  const paths = Object.keys(files).sort()
  check(
    /^[a-f0-9]{40}$/.test(base) &&
      paths.includes('yarn.lock') &&
      paths.every((path) =>
        /^(?:yarn\.lock|(?:[a-z0-9][a-z0-9_-]*\/[a-z0-9][a-z0-9_-]*\/)?package\.json)$/.test(path)
      ),
    'Unexpected candidate paths'
  )

  return digest(JSON.stringify([base, ...paths.map((path) => [path, digest(files[path])])]))
}

const github = (owner: string, project: Project, scratch: string, command: Run, gh: string) => {
  const { id: repo, pins } = project
  const url = `https://github.com/${owner}/${repo}.git`
  const cwd = join(scratch, 'publisher')
  const hooks = join(scratch, 'hooks')
  const api = (path: string) =>
    command('GitHub API', gh, ['api', '--hostname', 'github.com', path], { env }).stdout
  const git = (args: string[], input?: string, directory = cwd) =>
    command(
      `Git ${args[0]}`,
      '/usr/bin/git',
      [
        '-c',
        'credential.helper=',
        '-c',
        `credential.helper=!toolPath="$UPKEEP_GH" && expected="$UPKEEP_GH_HASH" && ${binaryPreflight} && "$UPKEEP_GH" auth git-credential`,
        '-c',
        `core.hooksPath=${hooks}`,
        '-c',
        'http.followRedirects=false',
        '-c',
        'protocol.file.allow=never',
        '-c',
        `user.name=${owner}`,
        '-c',
        `user.email=${owner}@users.noreply.github.com`,
        ...args,
      ],
      { env: { ...env, UPKEEP_GH: gh }, cwd: directory, input, seconds: 180 }
    ).stdout
  const identity = () => {
    const user = json(api('user'))
    check(user.login === owner && user.type === 'User', 'Wrong GitHub user')
  }

  const endpoint = `repos/${owner}/${repo}`
  const remote = (branch: string) =>
    git(['ls-remote', '--heads', url, `refs/heads/${branch}`])
      .trim()
      .split('\t')[0]

  const ready = () => {
    identity()
    // Reject moved repositories before using any repository-specific GitHub API endpoint.
    const ref = git(['ls-remote', '--heads', url, 'refs/heads/main'], undefined, scratch)
    check(
      /^[a-f0-9]{40}\trefs\/heads\/main$/.test(ref.trim()),
      'Expected a personal main branch without redirects'
    )
    const info = json(api(endpoint))
    const account = object(info.owner)
    check(
      info.full_name === `${owner}/${repo}` &&
        account.type === 'User' &&
        account.login === owner &&
        info.default_branch === 'main',
      'Expected the exact personal repository with main as its default branch'
    )

    return { info, base: ref.slice(0, 40) }
  }

  const successfulPush = (name: string, sha: string) => {
    check(/^[\w-]+\.ya?ml$/.test(name) && /^[a-f0-9]{40}$/.test(sha), 'Invalid workflow target')
    const workflow = `${endpoint}/actions/workflows/${name}`
    const info = json(api(workflow))
    const path = `.github/workflows/${name}`
    check(
      info.path === path && info.state === 'active' && Number.isSafeInteger(info.id),
      'Check the active workflow'
    )
    const runs = json(api(`${workflow}/runs?branch=main&event=push&head_sha=${sha}`))
    const rows = runs.workflow_runs
    check(
      Array.isArray(rows) && rows.length === runs.total_count && rows.length <= 1,
      'Ambiguous workflow evidence'
    )

    if (!rows.length) {
      return false
    }

    const row = object(rows[0])
    check(
      row.workflow_id === info.id &&
        row.path === path &&
        row.event === 'push' &&
        row.head_branch === 'main' &&
        row.head_sha === sha,
      'Wrong workflow run'
    )

    if (row.status !== 'completed') {
      return false
    }

    check(row.conclusion === 'success', 'Production workflow failed')

    return true
  }

  const repository = (base: string, publishing: boolean, workflow?: string) => {
    const { info, base: head } = ready()
    const permissions = object(info.permissions)
    check(
      head === base &&
        Number.isSafeInteger(info.id) &&
        Number.isSafeInteger(object(info.owner).id) &&
        info.archived === false &&
        info.disabled === false &&
        info.fork === false &&
        permissions.admin === true &&
        (!publishing || permissions.push === true),
      'Repository identity or permissions changed'
    )
    const status = json(api(`${endpoint}/commits/${base}/status?per_page=100`))
    check(
      Array.isArray(status.statuses) &&
        status.total_count === status.statuses.length &&
        status.sha === base &&
        (!publishing ||
          status.state === 'success' ||
          (!status.statuses.length && status.state === 'pending')),
      'Incomplete deployment status'
    )
    const vercel: string[] = []

    for (const item of status.statuses.map(object)) {
      check(
        typeof item.context === 'string' && (!publishing || item.state === 'success'),
        'Check the latest main statuses'
      )

      if (/^Vercel\b/i.test(item.context)) {
        const name = item.context.match(/^Vercel – ([\w.-]+)$/)?.[1]
        check(name && item.state === 'success', 'Check the Vercel deployment')
        vercel.push(name)
      }
    }

    if (publishing && workflow) {
      check(successfulPush(workflow, base), 'Missing successful main push workflow')
    }

    return { id: info.id, user: object(info.owner).id, vercel: vercel.sort() }
  }

  const checkout = () => {
    identity()
    mkdirSync(cwd)
    git([
      'clone',
      '--no-checkout',
      '--no-tags',
      '--single-branch',
      '--depth=1',
      '--branch=main',
      '--template=',
      url,
      '.',
    ])
    const base = git(['rev-parse', 'HEAD']).trim()
    check(
      /^[a-f0-9]{40}$/.test(base) &&
        git(['remote', 'get-url', 'origin']).trim() === url &&
        git(['symbolic-ref', 'HEAD']).trim() === 'refs/heads/main' &&
        remote('main') === base,
      'Unexpected Git source'
    )
    const paths = git(['ls-tree', '-rz', 'HEAD'])
      .split('\0')
      .filter(Boolean)
      .map((item) => {
        check(
          /^100(?:644|755) blob [a-f0-9]{40}\t[^\x00-\x1f]+$/.test(item),
          'Symlink, submodule or unusual Git entry'
        )
        const path = item.split('\t')[1]
        check(
          !/(^|\/)(?:\.git(?:modules|attributes)?|\.maintenance\.yml|\.env(?:\..*)?|\.npmrc|node_modules|\.ssh|\.aws|.*\.(?:pem|key|sqlite|db))($|\/)/i.test(
            path
          ),
          'Review unexpected project input'
        )

        return path
      })

    const source = join(scratch, 'source')
    mkdirSync(source)
    git(['read-tree', 'HEAD'])
    const exported = paths.filter((path) => !path.startsWith('.pi/'))
    git(['checkout-index', `--prefix=${source}/`, '-z', '--stdin'], exported.join('\0') + '\0')

    const tests = exported.filter((path) => /\.(test|spec)\.[tj]sx?$/.test(path)).sort()

    return { base, source, tests, paths: exported }
  }

  const validate = (base: string, files: Record<string, string>, changes: Update[]) => {
    fingerprint(base, files)
    const before: Record<string, string> = {}

    for (const path of Object.keys(files)) {
      check(
        git(['ls-tree', '-z', base, '--', path]).startsWith('100644 blob '),
        'Expected a regular tracked file'
      )
      before[path] = git(['cat-file', 'blob', `${base}:${path}`])
    }

    verifyPayload(project, before, files, changes)

    for (const [path, contents] of Object.entries(files)) {
      const blob = git(['hash-object', '-w', '--stdin'], contents).trim()
      git(['update-index', '--cacheinfo', `100644,${blob},${path}`])
    }

    const staged = git(['diff', '--cached', '--name-only', '-z', base]).split('\0').filter(Boolean)
    check(staged.sort().join() === Object.keys(files).sort().join(), 'Unexpected staged files')
    git(['diff', '--cached', '--check', base])
    const tree = git(['write-tree']).trim()
    check(/^[a-f0-9]{40}$/.test(tree), 'Invalid staged tree')

    for (const [path, contents] of Object.entries(files)) {
      check(git(['cat-file', 'blob', `${tree}:${path}`]) === contents, 'Staged bytes changed')
    }

    return tree
  }

  const commit = (base: string, tree: string) => {
    const sha = git([
      'commit-tree',
      tree,
      '-p',
      base,
      '-m',
      'chore: update project dependencies',
    ]).trim()
    check(
      /^[a-f0-9]{40}$/.test(sha) && git(['rev-parse', `${sha}^`]).trim() === base,
      'Wrong commit parent'
    )

    check(git(['rev-parse', `${sha}^{tree}`]).trim() === tree, 'Commit tree changed')

    return sha
  }

  const push = (base: string, sha: string, guard: () => void) => {
    identity()
    check(remote('main') === base, 'Remote changed before push')
    mkdirSync(hooks)
    writeFileSync(join(hooks, 'pre-push'), pushHook(base, sha), { flag: 'wx', mode: 0o700 })
    guard()
    const output = git(['push', '--porcelain', '--no-follow-tags', url, `${sha}:refs/heads/main`])
    const updated = output
      .split('\n')
      .some((line) => line.startsWith(' \t') && line.includes(':refs/heads/main\t'))
    check(updated, 'Unexpected push result')
    check(remote('main') === sha, 'Push outcome uncertain')
  }

  const monitor = async (sha: string) => {
    if (!pins?.workflow && !pins?.vercel) {
      return 'No release expected'
    }

    for (let attempt = 0; attempt < 30; attempt++) {
      if (pins.workflow) {
        if (successfulPush(pins.workflow.name, sha)) {
          return 'Production workflow succeeded'
        }
      } else {
        const combined = json(api(`${endpoint}/commits/${sha}/status?per_page=100`))
        const statuses = combined.statuses
        check(Array.isArray(statuses), 'Missing deployment status')

        check(
          combined.sha === sha &&
            combined.total_count === statuses.length &&
            !statuses.map(object).some((row) => row.state === 'error' || row.state === 'failure'),
          'Check the current deployment statuses'
        )

        const vercel = statuses
          .map(object)
          .filter(
            (row) => typeof row.context === 'string' && /^Vercel(?:$| [–-] )/.test(row.context)
          )
        const expected = pins.vercel
        check(expected?.length, 'Missing Vercel deployment policy')
        check(
          !vercel.some((row) => row.state === 'error' || row.state === 'failure'),
          'Vercel reported failure'
        )

        if (
          expected.every((name) => vercel.some((row) => row.context === `Vercel – ${name}`)) &&
          vercel.every((row) => row.state === 'success')
        ) {
          return 'All Vercel checks succeeded'
        }
      }

      await sleep(20_000)
    }

    return 'Release not confirmed within 10 minutes'
  }

  const diff = (base: string) => {
    const text = git([
      'diff',
      '--cached',
      '--no-ext-diff',
      '--no-textconv',
      '--no-color',
      '--unified=0',
      base,
    ])
    check(
      text.startsWith('diff --git ') &&
        text.includes('\n@@ ') &&
        !/^Binary files /m.test(text) &&
        Buffer.byteLength(text) <= 3_000_000 &&
        !/[\u0000-\u0008\u000b-\u001f\u007f\u202a-\u202e\u2066-\u2069\ufffd]/.test(text),
      'Cannot display a complete text diff'
    )

    return text
  }

  return { ready, checkout, repository, validate, diff, commit, push, monitor }
}

export default github
