<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { RouterLink } from 'vue-router'
import TodayRow from '../components/TodayRow.vue'
import TrackingRow from '../components/TrackingRow.vue'
import TrackingRowCompact from '../components/TrackingRowCompact.vue'
import { api } from '../api'
import { fromLocalIsoDate, toLocalIsoDate } from '../dates'
import * as today from '../today'
import type { LogStatus, Streak, TodayEntry, TodayResponse, TrackingEntry } from '../types'

const data = ref<TodayResponse | null>(null)
const loading = ref(true)
const error = ref<string | null>(null)
const busyRoutine = ref<number | null>(null)

/** Both fetched lazily, and only in the states that need them, so the common
 *  path (open, tick, close) stays a single request. */
const streak = ref<Streak | null>(null)
const hasAnyRoutine = ref<boolean | null>(null)

const entries = computed(() => data.value?.entries ?? [])
const tracking = computed(() => data.value?.tracking ?? [])

// Grouped by urgency rather than by category (G51). The rules live in
// src/today.ts so they can be tested without mounting this view.
const urgent = computed(() => today.urgent(tracking.value))
const morning = computed(() => today.pending(entries.value, 'morning'))
const night = computed(() => today.pending(entries.value, 'night'))
const doneToday = computed(() => today.actioned(entries.value))
const comingUp = computed(() => today.waiting(tracking.value))

const doneSummary = computed(() => today.doneSummary(entries.value))
const finished = computed(() => today.isFinished(entries.value, tracking.value))
const allCompleted = computed(
  () => entries.value.length > 0 && entries.value.every((e) => e.log?.status === 'completed')
)

/** Nothing scheduled and nothing tracked. Distinct from "finished". */
const nothingToShow = computed(() => entries.value.length === 0 && tracking.value.length === 0)

/** Nothing was due today and nothing is pressing, but things are being tracked.
 *  Without this the screen would show only "Coming up" and never actually say
 *  today is clear, which is the one thing the reader opened it to find out. */
const nothingDueToday = computed(
  () => !nothingToShow.value && entries.value.length === 0 && urgent.value.length === 0
)

const heading = computed(() => {
  // Falls back to the device's date so the one always-true piece of context
  // survives the loading and error states, where it is most reassuring.
  const iso = data.value?.date ?? toLocalIsoDate(new Date())
  return fromLocalIsoDate(iso).toLocaleDateString(undefined, {
    weekday: 'long',
    day: 'numeric',
    month: 'long'
  })
})

const slotCount = (period: 'morning' | 'night') => today.slotCount(entries.value, period)

async function load(): Promise<void> {
  loading.value = true
  error.value = null
  try {
    data.value = await api.today()

    // Only worth a round trip once the day is finished.
    if (finished.value && allCompleted.value && streak.value === null) {
      streak.value = await api.streak().catch(() => null)
    }
    // Only worth asking when there is nothing at all to show: it is the one
    // case where "you have no routines" and "today is a rest day" look
    // identical but need opposite copy.
    if (nothingToShow.value && hasAnyRoutine.value === null) {
      hasAnyRoutine.value = await api
        .listRoutines()
        .then((r) => r.length > 0)
        .catch(() => null)
    }
  } catch (err) {
    error.value = err instanceof Error ? err.message : String(err)
  } finally {
    loading.value = false
  }
}

async function act(routineId: number, run: () => Promise<unknown>): Promise<void> {
  busyRoutine.value = routineId
  try {
    await run()
    await load()
  } catch (err) {
    error.value = err instanceof Error ? err.message : String(err)
  } finally {
    busyRoutine.value = null
  }
}

const log = (entry: TodayEntry, status: LogStatus) =>
  act(entry.routine.id, () => api.logRoutine(entry.routine.id, status, data.value?.date))

/** Tracked routines are marked done for today; the counter resets to 0 (D11). */
const markTracked = (entry: TrackingEntry) =>
  act(entry.routine.id, () => api.logRoutine(entry.routine.id, 'completed', data.value?.date))

const undo = (entry: TodayEntry) =>
  entry.log ? act(entry.routine.id, () => api.deleteLog(entry.log!.id)) : Promise.resolve()

onMounted(load)
</script>

<template>
  <header class="app-header">
    <h1>Today</h1>
    <span class="subtitle">{{ heading }}</span>
  </header>

  <!-- role=alert so a screen reader announces the failure instead of waiting
       for focus to happen to land on it. -->
  <div v-if="error" class="banner banner-error" role="alert">
    <p class="banner-text">Could not reach the server.</p>
    <p class="banner-detail">{{ error }}</p>
    <button class="btn" :disabled="loading" @click="load">
      {{ loading ? 'Retrying…' : 'Try again' }}
    </button>
  </div>

  <p v-if="loading && !data" class="muted">Loading…</p>

  <template v-else-if="data">
    <!-- First run and a rest day look identical in the payload and need
         opposite copy, so they are told apart before either is shown. -->
    <div v-if="nothingToShow" class="empty">
      <template v-if="hasAnyRoutine === false">
        <p>No routines yet.</p>
        <p class="muted">Add your first one and it will show up here on the days it is due.</p>
        <RouterLink class="btn btn-primary" to="/routines/new">Add a routine</RouterLink>
      </template>
      <template v-else>
        <p>Nothing due today.</p>
        <p class="muted">A rest day. Your streak is safe.</p>
      </template>
    </div>

    <p v-else-if="nothingDueToday" class="clear">
      Nothing due today.
    </p>

    <!-- The end of the daily path, and the only place the streak is visible
         without opening another tab. Requires the trackers to be clear too, or
         it would announce "All done" above an overdue one. -->
    <div v-else-if="finished" class="finished" role="status">
      <p class="finished-line">
        {{ allCompleted ? 'All done for today.' : 'Nothing left for today.' }}
      </p>
      <p v-if="allCompleted && streak" class="muted">
        {{ streak.current }} {{ streak.current === 1 ? 'day' : 'days' }} in a row.
      </p>
      <!-- No counts here: the "Done today" line immediately below states them,
           and saying it twice in adjacent rows reads as a stutter. The streak
           above is different information, so it stays. -->
    </div>

    <!-- Needs doing now. No heading: the OVERDUE and DUE badges say it, and at
         the top of the screen there is nothing it could be confused with. -->
    <TrackingRow
      v-for="entry in urgent"
      :key="entry.routine.id"
      :entry="entry"
      :busy="busyRoutine === entry.routine.id"
      @done="markTracked(entry)"
    />

    <template v-if="morning.length">
      <h2 class="section-morning">
        Morning <span class="count">{{ slotCount('morning') }}</span>
      </h2>
      <TodayRow
        v-for="entry in morning"
        :key="entry.routine.id"
        :entry="entry"
        :busy="busyRoutine === entry.routine.id"
        @log="log(entry, $event)"
        @undo="undo(entry)"
      />
    </template>

    <template v-if="night.length">
      <h2 class="section-night">
        Night <span class="count">{{ slotCount('night') }}</span>
      </h2>
      <TodayRow
        v-for="entry in night"
        :key="entry.routine.id"
        :entry="entry"
        :busy="busyRoutine === entry.routine.id"
        @log="log(entry, $event)"
        @undo="undo(entry)"
      />
    </template>

    <!-- Finished items fold away rather than padding the list, but stay one tap
         from their Undo. <details> so it is keyboard and screen-reader native. -->
    <details v-if="doneToday.length" class="done-today">
      <summary>{{ doneSummary }}</summary>
      <TodayRow
        v-for="entry in doneToday"
        :key="entry.routine.id"
        :entry="entry"
        :busy="busyRoutine === entry.routine.id"
        @log="log(entry, $event)"
        @undo="undo(entry)"
      />
    </details>

    <!-- Not due for a while. Present so you know it is being counted, quiet
         because it wants nothing from you today. -->
    <template v-if="comingUp.length">
      <h2 class="section-later">Coming up</h2>
      <div class="later">
        <TrackingRowCompact
          v-for="entry in comingUp"
          :key="entry.routine.id"
          :entry="entry"
          :busy="busyRoutine === entry.routine.id"
          @done="markTracked(entry)"
        />
      </div>
    </template>
  </template>
</template>

<style scoped>
.banner-error {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 0.5rem;
}
.banner-text { margin: 0; font-weight: 650; }
.banner-detail { margin: 0; font-size: 0.8125rem; opacity: 0.85; }

.empty { display: flex; flex-direction: column; align-items: center; gap: 0.5rem; }
.empty p { margin: 0; }
.empty .btn { margin-top: 0.75rem; text-decoration: none; }

/* Sits above the completed rows rather than replacing them: the list is still
   the record of what was done, this is the acknowledgement it was missing. */
.finished {
  padding: 1.25rem 1rem;
  margin-bottom: 0.25rem;
  text-align: center;
  background: var(--accent-surface);
  border: 1px solid var(--accent-border);
  border-radius: var(--radius);
}
.finished-line {
  margin: 0 0 0.2rem;
  font-size: 1.125rem;
  font-weight: 650;
  letter-spacing: -0.01em;
}
.finished .muted { margin: 0; }

/* A day with nothing due but trackers still counting. Says so plainly rather
   than leaving the reader to infer it from an absence. */
.clear {
  margin: 0.5rem 0 0.25rem;
  font-size: 1.0625rem;
  color: var(--text-muted);
}

/* Finished items: one quiet line that opens. Styled as a row rather than a
   card so it reads as a footnote to the list above, not another item in it. */
.done-today {
  margin: 0.25rem 0 0.5rem;
}
.done-today > summary {
  display: flex;
  align-items: center;
  gap: 0.5rem;
  min-block-size: var(--tap);
  padding: 0 0.5rem;
  border-radius: var(--radius);
  color: var(--text-muted);
  font-size: 0.875rem;
  cursor: pointer;
  list-style: none;
}
.done-today > summary::-webkit-details-marker { display: none; }
.done-today > summary::before {
  content: '✓';
  font-weight: 700;
  color: var(--success);
}
.done-today > summary::after {
  content: '⌄';
  margin-inline-start: auto;
  transition: transform var(--fast) var(--ease);
}
.done-today[open] > summary::after { transform: rotate(180deg); }
.done-today > summary:hover { background: var(--surface-alt); }
.done-today[open] > summary { margin-bottom: 0.5rem; }

/* The bottom block is one bordered list, not a stack of cards: cards here would
   give the least urgent things the same weight as the most. */
.later {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: var(--radius);
  overflow: hidden;
}

/* Progress at a glance, without turning the heading into a metric. */
.count {
  margin-inline-start: auto;
  font-size: 0.8125rem;
  font-weight: 550;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}
</style>
