import type { State } from '../../storage/types/records.ts'
import type { Schedule } from '../../storage/types/requests.ts'

export const periodFor = (time: number) => {
  const date = new Date(time)

  return date.getFullYear() * 10000 + (date.getMonth() + 1) * 100 + date.getDate()
}

export const windowFor = (schedule: Schedule, time: number, lastPeriod = 0) => {
  const now = new Date(time)
  const { frequency, hour, minute } = schedule
  const weekly = frequency === 'weekly'
  const step = frequency === 'quarterly' ? 3 : 1
  const day = now.getDate() - ((now.getDay() + 6) % 7)
  const start = Math.floor(now.getMonth() / step) * step
  const occurrence = (offset: number) =>
    new Date(
      now.getFullYear(),
      weekly ? now.getMonth() : start + offset * step,
      weekly ? day + offset * 7 : 1,
      hour,
      minute
    ).getTime()
  const offset = occurrence(0) > time ? -1 : 0
  const next = occurrence(offset + 1)

  return {
    due: occurrence(offset),
    next: periodFor(next) <= lastPeriod ? occurrence(offset + 2) : next,
  }
}

export const scheduleBaseline = (schedule: Schedule, last: number) => {
  return { last, period: periodFor(windowFor(schedule, last).due) }
}

export const resetSchedule = (state: State, schedule: Schedule, now: number) => {
  state.schedule = schedule
  state.trials = []
  const baseline = scheduleBaseline(schedule, now)

  for (const grant of state.grants) {
    Object.assign(grant, baseline)
  }
}
