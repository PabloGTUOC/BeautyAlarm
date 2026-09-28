import { describe, expect, it } from 'vitest'
import {
  actioned, daysToGo, doneSummary, isFinished, pending, slotCount, urgent, waiting
} from '../today'
import type { LogStatus, Routine, TodayEntry, TrackingEntry, TrackerStatus } from '../types'

const routine = (id: number, over: Partial<Routine> = {}): Routine => ({
  id,
  name: `Routine ${id}`,
  kind: 'scheduled',
  days_of_week: [1, 2, 3, 4, 5, 6, 7],
  time_period: 'morning',
  target_interval_days: null,
  start_date: null,
  notification_time: null,
  is_active: true,
  end_date: null,
  products: [],
  ...over
})

const entry = (id: number, period: 'morning' | 'night', status: LogStatus | null): TodayEntry => ({
  routine: routine(id, { time_period: period }),
  log: status ? { id, routine_id: id, log_date: '2026-09-25', timestamp: '', status } : null
})

const track = (id: number, status: TrackerStatus, days: number | null, target = 30): TrackingEntry => ({
  routine: routine(id, {
    kind: 'tracked', days_of_week: null, time_period: null, target_interval_days: target
  }),
  last_completed: null,
  days_since: days,
  status
})

describe('the top block', () => {
  it('holds only what needs doing now', () => {
    const t = [track(1, 'waiting', 5), track(2, 'due', 30), track(3, 'overdue', 40)]
    expect(urgent(t).map((x) => x.routine.id)).toEqual([3, 2])
  })

  it('puts overdue above due, and the longest overdue first', () => {
    const t = [track(1, 'due', 30), track(2, 'overdue', 35), track(3, 'overdue', 60)]
    expect(urgent(t).map((x) => x.routine.id)).toEqual([3, 2, 1])
  })

  it('is empty when nothing is due', () => {
    expect(urgent([track(1, 'waiting', 5), track(2, 'waiting', 1)])).toEqual([])
  })
})

describe('the bottom block', () => {
  it('holds only what is still counting down', () => {
    const t = [track(1, 'waiting', 5), track(2, 'due', 30), track(3, 'overdue', 40)]
    expect(waiting(t).map((x) => x.routine.id)).toEqual([1])
  })

  it('counts down rather than up, because that is the useful number there', () => {
    expect(daysToGo(track(1, 'waiting', 10, 30))).toBe(20)
  })

  it('never goes negative', () => {
    expect(daysToGo(track(1, 'overdue', 40, 30))).toBe(0)
  })

  it('has no number without a baseline', () => {
    expect(daysToGo(track(1, 'waiting', null, 30))).toBeNull()
  })
})

describe('the slots', () => {
  it('shows only what is still pending', () => {
    const e = [entry(1, 'morning', 'completed'), entry(2, 'morning', null), entry(3, 'night', null)]
    expect(pending(e, 'morning').map((x) => x.routine.id)).toEqual([2])
    expect(pending(e, 'night').map((x) => x.routine.id)).toEqual([3])
  })

  it('counts against everything due, not just what is still on screen', () => {
    // Otherwise finishing something would make progress appear to go backwards.
    const e = [entry(1, 'morning', 'completed'), entry(2, 'morning', null)]
    expect(slotCount(e, 'morning')).toBe('1/2')
  })

  it('does not count a skip as done', () => {
    const e = [entry(1, 'morning', 'skipped'), entry(2, 'morning', null)]
    expect(slotCount(e, 'morning')).toBe('0/2')
  })
})

describe('the done summary', () => {
  it('counts a clean day plainly', () => {
    expect(doneSummary([entry(1, 'morning', 'completed'), entry(2, 'night', 'completed')]))
      .toBe('2 done today')
  })

  it('does not call a skipped routine done', () => {
    expect(doneSummary([entry(1, 'morning', 'completed'), entry(2, 'night', 'skipped')]))
      .toBe('1 done, 1 skipped')
  })

  it('says so when everything was skipped', () => {
    expect(doneSummary([entry(1, 'morning', 'skipped')])).toBe('1 skipped today')
  })

  it('collects both statuses', () => {
    const e = [entry(1, 'morning', 'completed'), entry(2, 'night', 'skipped'), entry(3, 'night', null)]
    expect(actioned(e).map((x) => x.routine.id)).toEqual([1, 2])
  })
})

describe('whether the day is finished', () => {
  it('is finished when every routine is actioned and nothing is due', () => {
    expect(isFinished([entry(1, 'morning', 'completed')], [track(2, 'waiting', 5)])).toBe(true)
  })

  it('is not finished while something is pending', () => {
    expect(isFinished([entry(1, 'morning', null)], [])).toBe(false)
  })

  it('is NOT finished while a tracker is overdue', () => {
    // The regression this guards: "All done for today" announced directly above
    // an overdue tracker in the same screen.
    expect(isFinished([entry(1, 'morning', 'completed')], [track(2, 'overdue', 40)])).toBe(false)
  })

  it('is NOT finished while a tracker is due today', () => {
    expect(isFinished([entry(1, 'morning', 'completed')], [track(2, 'due', 30)])).toBe(false)
  })

  it('is not finished on a day with nothing scheduled at all', () => {
    // That is a rest day, which has its own wording, not a completed day.
    expect(isFinished([], [track(1, 'waiting', 5)])).toBe(false)
  })
})
