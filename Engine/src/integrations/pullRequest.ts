import { hash } from 'node:crypto'
import { isDeepStrictEqual } from 'node:util'

import { z } from 'zod'

import { change, gitSHA, type Change, type Plan } from '#src/types/review'
import { PreviewError } from '#src/utils/errors'

import { withWorkspace, type Workspace } from './container.ts'
import { checkOwner, githubJSON, mainBranch, snapshot } from './github.ts'

const objectID = z.object({ sha: gitSHA })

export const changedFiles = ({ git }: Workspace): Change[] => {
  const raw = git('diff', '--cached', '--raw', '--no-renames', '--no-abbrev', '-z', 'HEAD', '--')
  const fields = raw.split('\0')
  const changes: Change[] = []
  const paths = new Set<string>()

  for (let index = 0; index < fields.length - 1; index += 2) {
    const [oldMode, newMode, before, after, kind] = fields[index]!.slice(1).split(' ')
    const mode = kind === 'D' ? oldMode : newMode
    const file = change.safeParse({ path: fields[index + 1], kind, before, after, mode })

    if (!file.success || (kind === 'M' && newMode !== oldMode)) {
      throw new PreviewError(
        'Review this patch manually. It contains an unsupported path, link or mode change.'
      )
    }

    const key = file.data.path.normalize().toLowerCase()

    if (paths.has(key) || changes.length >= 100) {
      throw new PreviewError(
        'Review this patch manually. Check for duplicate paths or more than 100 files.'
      )
    }

    paths.add(key)
    changes.push(file.data)
  }

  if (!changes.length) {
    throw new PreviewError('This patch has no changes to apply.')
  }

  return changes
}

export const checkMain = (plan: Plan, branch = mainBranch(plan.owner, plan.repo)) => {
  if (
    branch.sha !== plan.baseSHA ||
    branch.user.id !== plan.ownerID ||
    branch.repositoryID !== plan.repositoryID
  ) {
    throw new PreviewError(
      'The repository, GitHub account or main commit changed. Start a new run.'
    )
  }

  checkOwner(branch.user)
}

const fileTree = z.object({
  truncated: z.literal(false),
  tree: z.array(z.object({ path: z.string(), mode: z.string(), sha: gitSHA })),
})

export const pullRequestFiles = (plan: Plan, patch: string, scratch: string) => {
  const branch = snapshot(plan.owner, plan.repo)
  checkMain(plan, branch)
  const path = `${branch.path}/git`
  const commit = z.object({ tree: objectID }).parse(githubJSON(`${path}/commits/${plan.baseSHA}`))
  const base = commit.tree.sha
  const listing = fileTree.parse(githubJSON(`${path}/trees/${base}?recursive=1`))
  const files = new Map(listing.tree.map((file) => [file.path, file]))

  for (const file of plan.changes) {
    const original = files.get(file.path)
    const parts = file.path.split('/')
    parts.pop()

    while (parts.length > 0) {
      const parent = files.get(parts.join('/'))

      if (parent && parent.mode !== '040000') {
        throw new PreviewError('A changed path conflicts with an existing file on GitHub.')
      }

      parts.pop()
    }

    if (
      file.kind === 'A' ? original : original?.sha !== file.before || original.mode !== file.mode
    ) {
      throw new PreviewError('The GitHub files differ from the reviewed base. Start a new run.')
    }
  }

  // Export only the reviewed blobs, before any project tools can run in this workspace.
  const tree = withWorkspace(scratch, branch.archive, (workspace) => {
    workspace.apply(patch)

    if (workspace.diff() !== patch || !isDeepStrictEqual(changedFiles(workspace), plan.changes)) {
      throw new PreviewError('The patch changed. Start a new run.')
    }

    let size = 0

    return plan.changes.map(({ path, mode, kind, after }) => {
      const file = { path, mode, type: 'blob' }

      if (kind === 'D') {
        return { ...file, sha: null }
      }

      const content = workspace.git('cat-file', 'blob', after)
      const bytes = Buffer.byteLength(content)
      size += bytes

      if (
        size > 8_388_608 ||
        content.includes('\0') ||
        hash('sha1', `blob ${bytes}\0${content}`) !== after
      ) {
        throw new PreviewError('Use text files up to 8 MiB in total for a pull request.')
      }

      return { ...file, content }
    })
  })

  return { base_tree: base, tree }
}

export const createCommit = (plan: Plan, files: ReturnType<typeof pullRequestFiles>) => {
  const path = `repos/${plan.owner}/${plan.repo}`
  const tree = objectID.parse(githubJSON(`${path}/git/trees`, files))
  checkOwner({ login: plan.owner, id: plan.ownerID })

  const commit = objectID.parse(
    githubJSON(`${path}/git/commits`, {
      message: 'chore: update project dependencies',
      tree: tree.sha,
      parents: [plan.baseSHA],
    })
  )

  return commit.sha
}

export const openPullRequest = (plan: Plan, sha: string) => {
  const path = `repos/${plan.owner}/${plan.repo}`
  checkMain(plan)
  const ref = `refs/heads/${plan.branch}`
  const expected = z.object({
    ref: z.literal(ref),
    object: z.object({ sha: z.literal(sha) }),
  })
  expected.parse(githubJSON(`${path}/git/refs`, { ref, sha }))

  checkMain(plan)
  expected.parse(githubJSON(`${path}/git/ref/heads/${plan.branch}`))

  const checks = plan.validation.checks.map(({ name }) => `\`${name}\``).join(', ')
  const body = `Update dependencies for ${plan.repo}.\n\nUpkeep verified the patch against ${plan.baseSHA}. The locked install and these checks passed: ${checks}.`
  const pull = githubJSON(`${path}/pulls`, {
    title: plan.title,
    body,
    base: 'main',
    head: plan.branch,
    draft: false,
  })

  return z
    .object({
      number: z.int().positive(),
      head: z.object({ sha: z.literal(sha) }),
      base: z.object({ ref: z.literal('main') }),
    })
    .parse(pull).number
}
