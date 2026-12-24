import { lstatSync, mkdirSync, symlinkSync } from 'node:fs'
import { join } from 'node:path'

import type { LocalTools } from '../integrations/types/tools.ts'
import type { Guidance } from '../maintenance/types/project.ts'
import { check, digest, home, json, object, read } from '../utils/core.ts'

export const provider = 'openai-codex'
export const model = 'gpt-6.3-astra'
const auth = join(home, '.pi/agent/auth.json')

const credential = () => {
  const stat = lstatSync(auth)
  check(
    stat.isFile() && (stat.mode & 0o077) === 0 && stat.uid === process.getuid?.(),
    'Check Pi credential permissions'
  )

  return json(read(auth))[provider]
}

const oauth = (record: unknown) => {
  const { type, accountId, access } = object(record)
  check(
    type === 'oauth' && typeof accountId === 'string' && accountId.length > 0,
    'Expected Codex OAuth'
  )
  check(typeof access === 'string' && access.split('.').length === 3, 'Missing Codex token')
  const claims = json(Buffer.from(access.split('.')[1], 'base64url').toString('utf8'))
  check(
    object(claims['https://api.openai.com/auth']).chatgpt_account_id === accountId,
    'Codex identity mismatch'
  )

  return { pin: digest(accountId), access, exp: claims.exp }
}

export const account = () => {
  return oauth(credential()).pin
}

export const personalBearer = (pin: string, record: unknown = credential()) => {
  const token = oauth(record)
  check(token.pin === pin, 'Personal Codex account changed')
  check(
    typeof token.exp === 'number' &&
      Number.isSafeInteger(token.exp) &&
      token.exp * 1000 > Date.now(),
    'Expired Codex OAuth token'
  )

  return token.access
}

export const answer = (message: unknown) => {
  const result = object(message)
  check(
    result.role === 'assistant' &&
      result.api === 'openai-codex-responses' &&
      result.provider === provider &&
      result.model === model &&
      (result.responseModel === undefined || result.responseModel === model) &&
      result.stopReason === 'stop' &&
      !result.errorMessage &&
      Array.isArray(result.content),
    'Wrong provider, model or stop reason'
  )
  const blocks = result.content.map(object).filter((block) => block.type !== 'thinking')
  check(
    blocks.length === 1 && blocks[0].type === 'text' && typeof blocks[0].text === 'string',
    'Unexpected review content'
  )

  return blocks[0].text
}

export const parseReview = (text: string, hash: string) => {
  const response = json(text)
  const { digest: echoed, verdict, reason } = response
  check(
    Object.keys(response).length === 3 &&
      !text.includes('\\') &&
      text.split(':').length === 4 &&
      echoed === hash &&
      (verdict === 'approve' || verdict === 'review' || verdict === 'block'),
    'Invalid review verdict'
  )
  check(
    typeof reason === 'string' &&
      ((verdict === 'approve' && reason === 'clear') ||
        (verdict === 'review' &&
          /^(coverage|compatibility|security|validation|uncertain)$/.test(reason)) ||
        (verdict === 'block' && reason === 'unsafe')),
    'Invalid review reason'
  )

  return { verdict, reason }
}

const reviewer = (scratch: string, pin: string, { pi, runPi }: LocalTools) => {
  check(account() === pin, 'Personal Codex account changed')

  return (hash: string, evidence: unknown, guidance?: Guidance) => {
    const input = JSON.stringify({ digest: hash, evidence, guidance })
    check(Buffer.byteLength(input) <= (guidance ? 96000 : 64000), 'Review evidence too large')
    check(account() === pin, 'Personal account changed before review')
    const cwd = join(scratch, guidance ? 'additional-review' : 'review')
    const agent = join(scratch, guidance ? 'additional-refresh' : 'refresh')
    mkdirSync(cwd)
    mkdirSync(agent)
    symlinkSync(auth, join(agent, 'auth.json'))
    const ready = json(
      runPi('Pi OAuth check', 'cli', ['auth', 'check', '--provider', provider, '--json'], {
        cwd,
        env: { HOME: cwd, PI_CODING_AGENT_DIR: agent, PI_OFFLINE: '1' },
      }).stdout
    )
    check(
      ready.status === 'ready' && ready.provider === provider && ready.authType === 'oauth',
      'Personal OAuth not ready'
    )

    const result = runPi('Independent review', 'review', [], {
      cwd,
      env: { HOME: cwd },
      input: JSON.stringify({ pin, input, expected: pi.hash }),
      seconds: 600,
    })
    check(account() === pin, 'Personal account changed during review')

    return parseReview(result.stdout, hash)
  }
}

export default reviewer
