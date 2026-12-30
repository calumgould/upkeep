import { execFileSync } from 'node:child_process'

import { z } from 'zod'

import { ownerName, repositoryName } from '#src/types/preview'
import { PreviewError } from '#src/utils/errors'
import { findTool, home } from '#src/utils/tools'

const account = z.object({ id: z.int().positive(), login: ownerName, type: z.literal('User') })

const repository = z.object({
  name: z.string(),
  full_name: z.string(),
  owner: z.object({ id: z.int(), type: z.string(), login: z.string() }),
  default_branch: z.string().nullable(),
  fork: z.boolean(),
  archived: z.boolean(),
  disabled: z.boolean(),
})

const api = (
  endpoint: string,
  timeout = 120_000,
  body?: object,
  method: 'GET' | 'POST' | 'PUT' = body ? 'POST' : 'GET'
) => {
  const gh = findTool('gh').path
  const args = ['api', '--hostname', 'github.com', '--method', method, endpoint]

  if (body) {
    args.push('--input', '-')
  }

  try {
    return execFileSync(gh, args, {
      cwd: '/',
      env: {
        HOME: home,
        PATH: '/usr/bin:/bin',
        GH_PROMPT_DISABLED: '1',
        GH_NO_UPDATE_NOTIFIER: '1',
      },
      input: body ? JSON.stringify(body) : undefined,
      stdio: [body ? 'pipe' : 'ignore', 'pipe', 'pipe'],
      timeout,
      killSignal: 'SIGKILL',
      maxBuffer: endpoint === 'user' ? 1024 * 1024 : 100 * 1024 * 1024,
    })
  } catch {
    if (endpoint === 'graphql') {
      throw new PreviewError('Couldn’t verify GitHub checks and reviews. Check the pull request.')
    }

    if (body) {
      throw new PreviewError(
        'GitHub did not confirm the write. Check your network and repository permissions.'
      )
    }

    throw new PreviewError(
      'Couldn’t read GitHub. Check your GitHub CLI sign-in, repository and connection.'
    )
  }
}

export const githubJSON = (endpoint: string, body?: object, method?: 'PUT'): unknown =>
  JSON.parse(api(endpoint, undefined, body, method).toString('utf8'))

const json = (endpoint: string, timeout?: number): unknown =>
  JSON.parse(api(endpoint, timeout).toString('utf8'))

const currentUser = (read = json) => account.parse(read('user'))

export const githubOwner = (timeout?: number) => currentUser((path) => json(path, timeout)).login

export const checkOwner = (expected: { login: string; id?: number }, read = json) => {
  const user = currentUser(read)

  if (user.login !== expected.login || (expected.id !== undefined && user.id !== expected.id)) {
    throw new PreviewError('The GitHub account changed. Try again.')
  }

  return user
}

export const eligible = (user: z.infer<typeof account>, repo: z.infer<typeof repository>) =>
  repo.owner.id === user.id &&
  repo.owner.type === 'User' &&
  repo.owner.login === user.login &&
  repo.full_name === `${user.login}/${repo.name}` &&
  repositoryName.safeParse(repo.name).success &&
  repo.default_branch === 'main' &&
  !repo.fork &&
  !repo.archived &&
  !repo.disabled

export const repositories = (read = json) => {
  const user = currentUser(read)

  const names: string[] = []
  const seen = new Set<string>()
  let total = 0

  for (let page = 1; ; page++) {
    const rows = z
      .array(repository)
      .max(100)
      .parse(read(`user/repos?affiliation=owner&visibility=all&per_page=100&page=${page}`))

    total += rows.length

    if (total > 2000) {
      throw new PreviewError('Too many repositories to browse. Enter the name instead.')
    }

    for (const row of rows) {
      if (!eligible(user, row)) {
        continue
      }

      const key = row.name.toLowerCase()

      if (seen.has(key)) {
        throw new PreviewError('GitHub returned duplicate repositories. Try again.')
      }

      seen.add(key)
      names.push(row.name)
    }

    if (rows.length < 100) {
      checkOwner(user, read)

      return { owner: user.login, repositories: names }
    }
  }
}

export const openUpkeepPR = (owner: string, repo: string, repositoryID: number, read = json) => {
  const pull = z.object({
    number: z.int().positive(),
    head: z.object({ ref: z.string(), repo: z.object({ id: z.int() }).nullable() }),
  })

  for (let page = 1; page <= 20; page++) {
    const pulls = z
      .array(pull)
      .max(100)
      .parse(read(`repos/${owner}/${repo}/pulls?state=open&per_page=100&page=${page}`))
    const existing = pulls.find(
      ({ head }) => head.repo?.id === repositoryID && head.ref.startsWith('upkeep/dependencies-')
    )

    if (existing || pulls.length < 100) {
      return existing?.number
    }
  }

  throw new PreviewError('Could not check all open pull requests.')
}

export const mainBranch = (owner: string, repo: string) => {
  const user = checkOwner({ login: owner })

  const path = `repos/${owner}/${repo}`
  const info = repository.extend({ id: z.int().positive() }).parse(json(path))

  if (!eligible(user, info) || info.name !== repo) {
    throw new PreviewError('Choose an active repository you own with main as its default branch.')
  }

  const { sha } = z
    .object({ sha: z.string().regex(/^[a-f0-9]{40}$/) })
    .parse(json(`${path}/commits/main`))

  return { sha, user, path, repositoryID: info.id }
}

export const snapshot = (owner: string, repo: string) => {
  const branch = mainBranch(owner, repo)
  const archive = api(`${branch.path}/tarball/${branch.sha}`)

  checkOwner(branch.user)

  return { ...branch, archive }
}
