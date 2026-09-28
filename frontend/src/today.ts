import type { TodayEntry, TrackingEntry } from './types'

/**
 * How the Today screen is divided (G51).
 *
 * The screen used to group by category — Morning, Night, Tracking — and give
 * every item the same weight. Category is not what the reader needs at 7am;
 * urgency is. A haircut twenty days off and a routine due right now were
 * rendering as identical cards.
 *
 * These are pure functions rather than computed properties inside the view so
 * the rules can be tested without mounting anything.
 */

/** Needs doing now: overdue first, longest elapsed first, then due today. */
export function urgent(tracking: TrackingEntry[]): TrackingEntry[] {
  return tracking
    .filter((t) => t.status === 'overdue' || t.status === 'due')
    .sort((a, b) => {
      if (a.status !== b.status) return a.status === 'overdue' ? -1 : 1
      return (b.days_since ?? 0) - (a.days_since ?? 0)
    })
}

/** Still counting down. Shown quietly at the bottom. */
export function waiting(tracking: TrackingEntry[]): TrackingEntry[] {
  return tracking.filter((t) => t.status === 'waiting')
}

/** Scheduled routines in one slot that have not been actioned yet. */
export function pending(entries: TodayEntry[], period: 'morning' | 'night'): TodayEntry[] {
  return entries.filter((e) => e.routine.time_period === period && e.log === null)
}

/** Everything actioned today, completed or skipped. */
export function actioned(entries: TodayEntry[]): TodayEntry[] {
  return entries.filter((e) => e.log !== null)
}

/**
 * "1/2" for a slot. Counts against everything due today, not just what is
 * still visible, so moving finished items out of the list does not make
 * progress look like it went backwards.
 */
export function slotCount(entries: TodayEntry[], period: 'morning' | 'night'): string {
  const all = entries.filter((e) => e.routine.time_period === period)
  const done = all.filter((e) => e.log?.status === 'completed').length
  return `${done}/${all.length}`
}

/**
 * The collapsed line. Honest about skips: calling a skipped routine "done"
 * would overstate the day.
 */
export function doneSummary(entries: TodayEntry[]): string {
  const done = entries.filter((e) => e.log?.status === 'completed').length
  const skipped = entries.filter((e) => e.log?.status === 'skipped').length
  if (skipped === 0) return `${done} done today`
  if (done === 0) return `${skipped} skipped today`
  return `${done} done, ${skipped} skipped`
}

/**
 * Days until a waiting tracker falls due. Null when there is no baseline or no
 * target, which the caller renders as "not recorded yet" rather than a number.
 *
 * A waiting tracker is more usefully described by what is left than by what has
 * elapsed: "20 days to go" answers the question the bottom block exists for.
 */
export function daysToGo(entry: TrackingEntry): number | null {
  const target = entry.routine.target_interval_days
  if (target === null || entry.days_since === null) return null
  return Math.max(0, target - entry.days_since)
}

/**
 * Whether the day is finished.
 *
 * Both halves are required. Checking only the scheduled entries, as an earlier
 * version did, would announce "All done for today" directly above an overdue
 * tracker sitting in the same screen.
 */
export function isFinished(entries: TodayEntry[], tracking: TrackingEntry[]): boolean {
  const nothingPending = entries.length > 0 && entries.every((e) => e.log !== null)
  return nothingPending && urgent(tracking).length === 0
}
