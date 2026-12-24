import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join } from 'node:path'

import { piInstallation } from '../integrations/tools.ts'
import { reviewInstructions } from '../maintenance/policy.ts'
import { check, json, object } from '../utils/core.ts'

import { answer, model, personalBearer, provider } from './review.ts'

const { pin, input, expected } = json(readFileSync(0, 'utf8'))
const pi = piInstallation()
check(expected === pi.hash, 'Pi changed before review')
const load = createRequire(join(pi.dist, 'index.js'))
const { stream } = object(load('./api/openai-codex-responses.js'))
const { getBuiltinModel } = object(load('./providers/all.js'))
const { normalizeContext } = object(load('./utils/transcript.js'))

try {
  check(
    typeof stream === 'function' &&
      typeof getBuiltinModel === 'function' &&
      typeof normalizeContext === 'function',
    'Check the Pi installation'
  )
  check(typeof pin === 'string' && typeof input === 'string', 'Invalid review input')
  const codex = object(getBuiltinModel(provider, model))
  check(
    codex.provider === provider &&
      codex.id === model &&
      codex.api === 'openai-codex-responses' &&
      codex.baseUrl === 'https://chatgpt.com/backend-api' &&
      !codex.headers,
    'Unexpected Codex model'
  )
  const { evidence, guidance } = json(input)
  const context = normalizeContext({
    systemPrompt: reviewInstructions(evidence, guidance !== undefined),
    messages: [{ role: 'user', content: input, timestamp: Date.now() }],
  })
  const response = await stream(codex, context, {
    apiKey: personalBearer(pin),
    reasoningEffort: 'high',
    transport: 'sse',
    maxRetries: 0,
    toolChoice: 'none',
    fetch: (url: string | URL | Request, init?: RequestInit) =>
      fetch(url, { ...init, redirect: 'error' }),
  }).result()
  process.stdout.write(answer(response))
} catch {
  process.exitCode = 1
}
