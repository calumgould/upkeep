import { resolve } from 'node:path'

import { repository } from '../../maintenance/policy.ts'
import { check } from '../../utils/core.ts'

export const hash = (value: unknown) => {
  check(typeof value === 'string' && /^[a-f0-9]{64}$/.test(value), 'Invalid digest')

  return value
}

export const id = (value: unknown) => {
  check(
    typeof value === 'string' &&
      /^[a-z0-9][a-z0-9._-]{0,99}$/i.test(value) &&
      !value.includes('..') &&
      !/^(personal|credentials|auth|secrets|enabled)$/i.test(value),
    'Invalid project'
  )

  return value
}

export const pathName = (value: unknown) => {
  check(
    typeof value === 'string' &&
      value.startsWith('/') &&
      value !== '/' &&
      resolve(value) === value &&
      value.isWellFormed() &&
      !/[\x00-\x1f\x7f]/.test(value) &&
      Buffer.byteLength(value) < 1024,
    'Invalid profile path'
  )

  return value
}

export const repositoryName = (value: unknown) => {
  return repository(id(value))
}
