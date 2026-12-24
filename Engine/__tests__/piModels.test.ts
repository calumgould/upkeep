import assert from 'node:assert/strict'
import { chmodSync, mkdtempDisposableSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'

import { parseModels, signIns } from '#src/agents/piModels'
import { piPackage } from '#src/utils/tools'

test('only private OAuth and literal key records qualify, without refresh tokens or overrides', () => {
  using scratch = mkdtempDisposableSync(join(tmpdir(), 'upkeep-auth-'))
  const path = join(scratch.path, 'auth.json')

  const oauth = { type: 'oauth', access: 'fixture', refresh: 'private', expires: 1234 }
  const key = { type: 'api_key', key: 'fixture' }

  const saved = {
    example: oauth,
    other: key,
    command: { ...key, key: '!command' },
    variable: { ...key, key: '${HOME}' },
    custom: { ...key, env: { ENDPOINT: 'other' } },
    enterprise: { ...oauth, enterpriseUrl: 'custom' },
    'openai-codex': oauth,
  }

  writeFileSync(path, JSON.stringify(saved), { mode: 0o600 })

  assert.deepEqual(Object.fromEntries(signIns(path)), {
    example: { ...oauth, refresh: '' },
    other: key,
  })

  chmodSync(path, 0o644)
  assert.throws(() => signIns(path), /permissions/)
})

test('sign-ins exclude custom chat endpoints and recheck models.json on each read', () => {
  using scratch = mkdtempDisposableSync(join(tmpdir(), 'upkeep-auth-'))
  const path = join(scratch.path, 'auth.json')
  const models = join(scratch.path, 'models.json')

  const key = { type: 'api_key', key: 'fixture' }
  const baseUrl = 'https://example.invalid'

  const providers = {
    openai: { baseUrl },
    anthropic: { models: [{ id: 'example', baseUrl }] },
    google: { modelOverrides: { example: { baseUrl } } },
    groq: {
      models: [{ id: 'example', type: 'image', baseUrl }],
      modelOverrides: { example: { name: 'Display name' } },
    },
  }

  const saved = { openai: key, anthropic: key, google: key, groq: key, mistral: key }
  writeFileSync(path, JSON.stringify(saved), { mode: 0o600 })
  assert.deepEqual(Object.fromEntries(signIns(path)), saved)

  writeFileSync(models, JSON.stringify({ providers }))
  assert.deepEqual([...signIns(path).keys()], ['groq', 'mistral'])

  for (const invalid of ['not JSON', '{"providers":{"openai":{"models":{}}}}']) {
    writeFileSync(models, invalid)
    assert.throws(() => signIns(path), /Check ~\/\.pi\/agent\/models\.json/)
  }
})

test('Codex OAuth requires matching account claims and uses the earlier expiry', () => {
  using scratch = mkdtempDisposableSync(join(tmpdir(), 'upkeep-auth-'))
  const path = join(scratch.path, 'auth.json')

  const claims = { exp: 10, 'https://api.openai.com/auth': { chatgpt_account_id: 'fixture' } }
  const access = `header.${Buffer.from(JSON.stringify(claims)).toString('base64url')}.signature`
  const login = { type: 'oauth', access, refresh: 'private', expires: 15_000 }

  const read = (accountId: string) => {
    writeFileSync(path, JSON.stringify({ 'openai-codex': { ...login, accountId } }), {
      mode: 0o600,
    })

    return signIns(path).get('openai-codex')
  }

  assert.equal(read('other'), undefined)
  assert.deepEqual(read('fixture'), {
    ...login,
    accountId: 'fixture',
    refresh: '',
    expires: 10_000,
  })
})

const chat = { type: 'chat', provider: 'example', id: 'Group/chat-1.5', reasoning: true }

const response = (models: unknown[]) => ({
  type: 'response',
  command: 'get_available_models',
  success: true,
  data: { models },
})

const providers = new Set(['example'])

test('discovery exposes only exact signed-in chat IDs and supported thinking levels', () => {
  const models = [
    { ...chat, headers: { Authorization: 'private' } },
    { ...chat, id: 'simple', reasoning: false, thinkingLevelMap: { max: 'max' } },
    { ...chat, id: 'advanced', thinkingLevelMap: { off: null, minimal: null, xhigh: 'more' } },
    { ...chat, id: 'extra', thinkingLevelMap: { xhigh: null, max: 'maximum' } },
    { ...chat, id: '--option' },
    { ...chat, id: 'chat:high' },
    { ...chat, type: 'image' },
    { ...chat, provider: 'other' },
  ]

  const result = parseModels(JSON.stringify(response(models)), providers)

  const normal = ['off', 'minimal', 'low', 'medium', 'high']

  assert.deepEqual(result, [
    { provider: 'example', model: chat.id, thinkingLevels: normal },
    { provider: 'example', model: 'simple', thinkingLevels: ['off'] },
    { provider: 'example', model: 'advanced', thinkingLevels: ['low', 'medium', 'high', 'xhigh'] },
    { provider: 'example', model: 'extra', thinkingLevels: [...normal, 'max'] },
  ])
})

test('discovery rejects failed, ambiguous and incompatible RPC results', () => {
  const valid = response([chat])

  for (const reply of [
    { ...valid, success: false },
    { ...valid, command: 'get_state' },
    { ...valid, data: {} },
    response([chat, { ...chat, id: chat.id.toLowerCase() }]),
  ]) {
    assert.throws(() => parseModels(JSON.stringify(reply), providers))
  }

  const line = JSON.stringify(valid)
  assert.throws(() => parseModels(`${line}\n${line}`, providers))
})

test('Pi must declare its own CLI and a supported stable 1.x version', () => {
  const manifest = { name: '@earendil-works/pi-coding-agent', bin: { pi: 'dist/bundle/cli.js' } }

  for (const version of ['1.11.0', '1.12.3', '1.100.0']) {
    assert(piPackage.safeParse({ ...manifest, version }).success)
  }

  for (const version of ['1.10.9', '1.12.0-beta', '1.11.2\n', '2.0.0']) {
    assert(!piPackage.safeParse({ ...manifest, version }).success)
  }

  assert(!piPackage.safeParse({ ...manifest, version: '1.12.3', name: 'other' }).success)
  assert(!piPackage.safeParse({ ...manifest, version: '1.12.3', bin: { pi: '../cli.js' } }).success)
})
